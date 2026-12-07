import AguCore
import AVFoundation
import SwiftUI

/// 录「我的声音」（9.9，系统样式）：① 勾选同意 → ② 麦克风权限 → ③ 按住照着念 → ④ 回放 + 试听 → ⑤ 用这个声音 / 重录。
/// 点「用这个声音」之前退出，什么都不留（A29）。
struct MyVoiceRecordView: View {
    let alarms: AlarmService
    @State private var flow: MyVoiceFlow
    @State private var player = KeepingPlayer()
    @State private var makeDefault = false
    @State private var errorText: String?
    @State private var recordStarted: Date?
    @State private var dismissAfterAlert = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    init(alarms: AlarmService) {
        self.alarms = alarms
        _flow = State(initialValue: MyVoiceFlow(alarms: alarms, mic: LiveMicAccess(), recorder: LiveRecorder(),
                                                tempDir: alarms.store.tempDir))
    }

    /// 试听句：带一个字母词，顺便让用户听到字母是怎么念的（7.7 文本兜底）
    private var previewText: String {
        SentenceTemplate.alarm(hour: 7, minute: 0, nickname: alarms.profile.nickname, task: "做PPT").spoken
    }

    var body: some View {
        Form {
            switch flow.step {
            case .consent: consentSection
            case .micDenied: micDeniedSection
            case .record: recordSection
            case .review: reviewSection
            }
            if let problem = flow.problem {
                Section { Text(problem).foregroundStyle(.orange) }
            }
            Section {
            } footer: {
                Text("声音样本只留在这台手机上，不进备份。")
            }
        }
        .navigationTitle("我的声音")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(flow.saving)          // 保存中不让返回（候选还要被读）
        .onDisappear {
            player.stop()
            flow.leave()
        }
        .onChange(of: scenePhase) { _, phase in
            // 从系统设置回来：重新看一次麦克风权限
            if phase == .active, flow.step == .micDenied { Task { await flow.checkMicrophone() } }
        }
        .alert("没做成", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("好") { if dismissAfterAlert { dismiss() } }
        } message: { Text(errorText ?? "") }
    }

    // MARK: - ①

    private var consentSection: some View {
        Section {
            Toggle("这是我本人的声音，或我已告知声音主人并取得其同意", isOn: $flow.consented)
            Button("下一步") { Task { await flow.continueFromConsent() } }
                .disabled(!flow.consented)
        } footer: {
            Text("录一句话（约 4 秒），之后闹钟就能用这个声音说话。")
        }
    }

    // MARK: - ②

    private var micDeniedSection: some View {
        Section {
            Text("没有麦克风权限，没法录音。到 设置 → 本 App → 麦克风，把它打开。")
            Button("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        }
    }

    // MARK: - ③

    private var recordSection: some View {
        Section {
            Text("请照着念：").font(.subheadline).foregroundStyle(.secondary)
            Text(flow.script).font(.title2.weight(.semibold)).padding(.vertical, 4)
            holdToRecord
            Text("请在安静的地方录，按住下面的按钮念完整句再松手").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var holdToRecord: some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                Image(systemName: flow.isRecording ? "waveform.circle.fill" : "mic.circle.fill")
                    .font(.system(size: 72))
                    .foregroundStyle(flow.isRecording ? Color.red : Color.accentColor)
                if flow.processing {
                    ProgressView("正在处理…")
                } else if flow.isRecording, let recordStarted {
                    TimelineView(.periodic(from: recordStarted, by: 0.1)) { context in
                        Text(String(format: "%.1f 秒", context.date.timeIntervalSince(recordStarted))).monospacedDigit()
                    }
                } else {
                    Text("按住录音")
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !flow.isRecording, !flow.processing else { return }
                        player.stop()
                        flow.startRecording()
                        if flow.isRecording { recordStarted = Date() }
                    }
                    .onEnded { _ in
                        recordStarted = nil
                        Task { await afterRecording() }
                    }
            )
            .accessibilityLabel("按住录音")
            Spacer()
        }
        .padding(.vertical, 8)
    }

    private func afterRecording() async {
        await flow.stopRecording()
        guard flow.step == .review, let candidate = flow.candidate else { return }
        player.play(candidate)                       // ④ 先回放自己的录音
        await flow.makePreview(text: previewText)    // 同时合成一句试听
        while player.isPlaying { try? await Task.sleep(for: .milliseconds(200)) }   // 自己的录音放完再放试听
        if flow.step == .review, let url = flow.previewURL { player.play(url) }
    }

    private func playPreviewAgain() async {
        await flow.makePreview(text: previewText)
        if flow.step == .review, let url = flow.previewURL { player.play(url) }
    }

    // MARK: - ④ ⑤

    private var reviewSection: some View {
        Group {
            Section {
                Button {
                    if let c = flow.candidate { player.play(c) }
                } label: { Label("听我的录音", systemImage: "play.circle") }
                HStack {
                    Button {
                        if let url = flow.previewURL { player.play(url) }
                    } label: { Label("听用我的声音合成的试听", systemImage: "play.circle") }
                        .disabled(flow.previewURL == nil)
                    if flow.previewing { Spacer(); ProgressView() }
                }
                if flow.previewURL == nil && !flow.previewing {
                    Button("再合成一次") { Task { await playPreviewAgain() } }
                }
                Text("试听句：「\(SentenceTemplate.alarm(hour: 7, minute: 0, nickname: alarms.profile.nickname, task: "做PPT").display)」")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("句子里的英文字母会一个一个念出来").font(.footnote).foregroundStyle(.secondary)
                Text("试听里多字、少字或听不清，请重录").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Toggle("设为默认声音", isOn: $makeDefault)
                Button {
                    Task {
                        player.stop()
                        do {
                            try await flow.save(makeDefault: makeDefault)
                            dismiss()
                        } catch is MyVoiceFlow.SavedButNotDefault {
                            dismissAfterAlert = true
                            errorText = "「我的声音」已经保存好了，但没能设成默认声音。请在声音页点它前面的圆圈再选一次"
                        } catch {
                            errorText = (error as? AlarmServiceError)?.message ?? "没保存下来，请再试一次"
                        }
                    }
                } label: {
                    if flow.saving { ProgressView() } else { Text("用这个声音").bold() }
                }
                .disabled(flow.saving)
                Button("不像，重录") {
                    player.stop()
                    flow.rerecord()
                }
                .disabled(flow.saving)
            }
        }
    }
}

/// 播放但**不删文件**：候选样本要能反复回放（PreviewPlayer 播完会删文件，这里不能用它）。
/// 文件的去留由 MyVoiceFlow 管。
@MainActor @Observable
final class KeepingPlayer: NSObject {
    private var player: AVAudioPlayer?

    override init() {
        super.init()
        // 开始按住说话前停掉试听（5.1 音频链路第 1 步）
        NotificationCenter.default.addObserver(self, selector: #selector(stopForListening), name: .stopAllPreviews, object: nil)
    }

    @objc private func stopForListening() { stop() }

    var isPlaying: Bool { player?.isPlaying ?? false }

    func play(_ url: URL) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(contentsOf: url)
        if player?.play() != true { player = nil }
    }

    func stop() {
        player?.stop()
        player = nil
    }
}
