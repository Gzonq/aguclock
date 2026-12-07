import AguCore
import AVFoundation
import SwiftData
import SwiftUI

/// 最简声音页（9.9，系统样式）：四个端侧预设 +「我的声音」+ 折叠的系统声音；行内试听；选中 = 设为全局默认。
struct VoicesView: View {
    let alarms: AlarmService
    @Query(sort: \Voice.createdAt) private var voices: [Voice]
    @Query private var profiles: [UserProfile]
    @State private var player = PreviewPlayer()
    @State private var loadingID: UUID?
    @State private var note: String?
    @State private var errorText: String?
    @State private var showSystem = false
    @State private var visible = false
    @State private var recording = false
    @State private var confirmDelete = false

    private var defaultID: UUID? { profiles.first?.defaultVoiceID }
    private var presets: [Voice] { VoiceList.ordered(voices).filter { $0.engineKindRaw == PresetVoiceEngine.kind } }
    private var systemVoices: [Voice] { VoiceList.ordered(voices).filter { $0.engineKindRaw == SystemVoiceEngine.kind && $0.isReady } }
    private var presetsAvailable: Bool { presets.contains(where: \.isReady) }
    private var myVoice: Voice? { voices.first { $0.engineKindRaw == ZipVoiceEngine.kind } }

    /// 试听句：「7点了，{称呼}该起床了」，朗读文本用汉字数字（6.2）
    private var phrase: Phrase {
        SentenceTemplate.alarm(hour: 7, minute: 0, nickname: profiles.first?.nickname ?? "", task: "起床")
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("默认声音：\(voices.first { $0.id == defaultID }?.name ?? "未选")").font(.headline)
                    Spacer()
                    if let v = voices.first(where: { $0.id == defaultID }) { playButton(v) }
                }
                if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                ForEach(PresetVoices.all, id: \.name) { slot in
                    if let v = presets.first(where: { $0.name == slot.name }) {
                        row(v)
                    } else {
                        Text(slot.name).foregroundStyle(.secondary)   // 从没登记过（包里没有模型或这个参考音）
                    }
                }
                myVoiceRow
            } header: {
                Text("预设声音")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !presetsAvailable { Text("这个版本没带预设声音的模型或参考音") }
                    if let note = myVoiceNote { Text(note) }
                }
            }
            Section {
                DisclosureGroup("系统声音（备用）", isExpanded: $showSystem) {
                    ForEach(systemVoices) { row($0) }
                    Text("听到的是粤语？到 设置 → 辅助功能 → 朗读内容 → 声音 → 中文，把口音改成普通话")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("系统设置里可以免费下载更自然的「高质量」中文声音，下载后回到 App 就能选")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("试听句子：「\(phrase.display)」").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("声音")
        .navigationDestination(isPresented: $recording) { MyVoiceRecordView(alarms: alarms) }
        .confirmationDialog("删除「我的声音」？用它的闹钟会改回跟随默认声音。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteMyVoice() }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            player.stop()
        }
        .alert("没做成", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("好") {}
        } message: { Text(errorText ?? "") }
    }

    /// 「我的声音」一行：没录过时是「＋ 录一段」；录过就和预设一样能选、能听，多一个「⋯」（重录、删除）
    @ViewBuilder private var myVoiceRow: some View {
        if let v = myVoice {
            HStack {
                row(v)
                Menu {
                    if alarms.myVoiceModelPresent { Button("重录") { recording = true } }
                    Button("删除", role: .destructive) {
                        if v.id == defaultID {
                            errorText = AlarmServiceError.voiceIsDefault.message
                        } else {
                            confirmDelete = true
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .buttonStyle(.borderless)
            }
        } else if alarms.myVoiceModelPresent {
            Button { recording = true } label: { Label("录一段，用你自己的声音", systemImage: "plus") }
        } else {
            Text("我的声音：这个版本没带模型").foregroundStyle(.secondary)
        }
    }

    /// 「我的声音」用不了时的说明
    private var myVoiceNote: String? {
        guard let v = myVoice, !v.isReady else { return nil }
        switch alarms.myVoiceProblem(v) {
        case .modelMissing: return "这个版本没带「我的声音」的模型"
        case .needsRerecord, nil: return "「我的声音」用不了了，请重新录一次"
        }
    }

    private func deleteMyVoice() {
        Task {
            do {
                try await withBackgroundTask("删除我的声音") { try await alarms.deleteMyVoice() }
            } catch {
                errorText = (error as? AlarmServiceError)?.message ?? "没删掉，请再试一次"
            }
        }
    }

    private func row(_ v: Voice) -> some View {
        HStack {
            Button {
                select(v)
            } label: {
                HStack {
                    Image(systemName: v.id == defaultID ? "largecircle.fill.circle" : "circle")
                    Text(v.name)
                }
            }
            .buttonStyle(.borderless)
            .disabled(!v.isReady)
            Spacer()
            playButton(v)
        }
        .foregroundStyle(v.isReady ? .primary : .secondary)
    }

    @ViewBuilder private func playButton(_ v: Voice) -> some View {
        if loadingID == v.id {
            ProgressView()       // 第一次试听端侧预设要等模型加载
        } else {
            Button { play(v) } label: { Image(systemName: "play.circle") }
                .buttonStyle(.borderless)
                .disabled(!v.isReady || loadingID != nil)
        }
    }

    /// 选中 = 设为全局默认（包后台任务），随即对账给跟随默认的闹钟换声音；顺带播一句试听（7.3）
    private func select(_ v: Voice) {
        guard v.isReady, v.id != defaultID else { return }
        Task {
            do {
                try await withBackgroundTask("改默认声音") { try await alarms.setDefaultVoice(id: v.id) }
                note = "正在给闹钟换声音…"
                play(v)
            } catch {
                errorText = (error as? AlarmServiceError)?.message ?? "没做成，请再试一次"
            }
        }
    }

    private func play(_ v: Voice) {
        guard loadingID == nil else { return }
        loadingID = v.id
        let spoken = phrase.spoken
        Task {
            defer { loadingID = nil }
            do {
                let url = try await alarms.preview(voiceID: v.id, text: spoken)
                guard visible else {                     // 合成期间离开了页面：结果丢弃
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                player.play(url)
            } catch {
                errorText = (error as? AlarmServiceError)?.message ?? "试听没合成出来，请再试一次"
            }
        }
    }
}

/// 声音的显示顺序：预设按 PresetVoices 的顺序在前，然后「我的声音」，系统声音按名字在后，其余（B5 的云端克隆）最后。
enum VoiceList {
    static func ordered(_ voices: [Voice]) -> [Voice] {
        func key(_ v: Voice) -> (Int, Int, String) {
            switch v.engineKindRaw {
            case PresetVoiceEngine.kind:
                return (0, PresetVoices.all.firstIndex { $0.name == v.name } ?? Int.max, v.name)
            case ZipVoiceEngine.kind:
                return (0, PresetVoices.all.count, v.name)
            case SystemVoiceEngine.kind:
                return (1, 0, v.name)
            default:
                return (2, 0, v.name)
            }
        }
        return voices.sorted { key($0) < key($1) }
    }
}

/// 播试听：产物在 tmp/agu/，播完即删；换下一句或离开页面时停掉并删掉上一句。
@MainActor @Observable
final class PreviewPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private var file: URL?

    override init() {
        super.init()
        // 开始按住说话前停掉试听（5.1 音频链路第 1 步）。selector 式观察者随对象释放自动失效
        NotificationCenter.default.addObserver(self, selector: #selector(stopForListening), name: .stopAllPreviews, object: nil)
    }

    @objc private func stopForListening() { stop() }

    func play(_ url: URL) {
        stop()
        file = url
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        if player?.play() != true { stop() }
    }

    func stop() {
        player?.stop()
        player = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(finished)
        Task { @MainActor in
            // 只收拾当前这一句；换句之后旧播放器迟到的回调不管（旧文件在换句时已删）
            guard let current = self.player, ObjectIdentifier(current) == id else { return }
            self.stop()
        }
    }
}
