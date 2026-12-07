#if DEBUG
import AVFoundation
import Speech
import SwiftData
import SwiftUI

/// 调试页（仅 Debug 构建，9.10）：系统闹钟列表、库记录、待回收、Library/Sounds 文件、日志，以及制造验收场景的按钮。
struct DebugView: View {
    let alarms: AlarmService
    @Query(sort: \AlarmItem.createdAt) private var items: [AlarmItem]
    @Query(sort: \RetiredResource.createdAt) private var retired: [RetiredResource]
    @Query(sort: \Voice.createdAt) private var voices: [Voice]
    @State private var systemAlarms: [SystemAlarm] = []
    @State private var listError: String?
    @State private var files: [String] = []
    @State private var logLines: [String] = []
    @State private var note: String?
    @State private var player = PreviewPlayer()
    @State private var zip = AppContainer.shared.zipVoice.currentMetrics
    @State private var loadedModel = AppContainer.shared.modelQueue.loadedModel
    @State private var samples: [String] = []
    @State private var memory = MemoryProbe.read()
    @State private var measuring = false
    @State private var speechProbe: [String] = []

    var body: some View {
        List {
            Section("权限") {
                Text("闹钟权限：\(String(describing: alarms.status.authorization))")
                Button("申请闹钟权限") { Task { await alarms.requestAuthorizationIfNeeded(); refresh() } }
            }
            Section("操作") {
                if let note { Text(note).font(.footnote) }
                Button("立即对账") { Task { await alarms.reconcileNow(); refresh() } }
                Button("塞一个未知系统闹钟") { Task { await alarms.debugInjectUnknownAlarm(); refresh() } }
                Button("建一个 1 分钟倒计时（V15）") { Task { note = await alarms.debugOneMinuteTimer(); refresh() } }
                Button("预约一个已经过去的时刻（V17）") { Task { note = await alarms.debugSchedulePastTime(); refresh() } }
                Button("试听默认声音（V4）") { Task { await preview() } }
                Button("刷新") { refresh() }
            }
            Section("语音识别（V11）") {
                Text("请求上恒设 requiresOnDeviceRecognition = true（只在本地识别）").font(.caption)
                ForEach(speechProbe, id: \.self) { Text($0).font(.caption).monospaced() }
                Button("探测（创建识别器后立刻读一次，3 秒后再读一次）") { Task { await probeSpeech() } }
            }
            Section("端侧模型（预设和我的声音共用 ZipVoice，一条队列）") {
                Text("当前加载着：\(loadedModel.map { _ in "ZipVoice" } ?? "无")")
                Text("内存：现在 \(memory.map { "\($0.now) MB" } ?? "?")，峰值 \(memory.map { "\($0.peak) MB" } ?? "?")")
                Button("立即释放模型") {
                    AppContainer.shared.modelQueue.release()
                    Task { await AppContainer.shared.modelQueue.drain(); refresh() }
                }
            }
            Section("我的声音 · ZipVoice（V27）") {
                Text("模型文件：\(AppContainer.shared.zipVoice.filesPresent ? "5 个齐全" : "不全（我的声音不可用）")")
                Text("最近一次加载：\(zip.lastLoadMs.map { "\($0) ms" } ?? "—")")
                Text("最近一次合成：\(zip.lastSynthMs.map { "\($0) ms" } ?? "—")")
                Text("样本文件：\(samples.isEmpty ? "无" : samples.joined(separator: "、"))").font(.caption)
                Button(measuring ? "合成中…" : "用我的声音合成一句并播放") { Task { await measureMyVoice() } }
                    .disabled(measuring)
            }
            Section("端侧预设（ZipVoice + 参考声音）") {
                let engine = AppContainer.shared.presets
                let present = PresetVoices.all.filter { engine.filePresent($0.file) }
                Text("参考音：\(present.count == PresetVoices.all.count ? "4 个齐全" : "有 \(present.count) 个（缺的预设不可用）")")
                ForEach(PresetVoices.all, id: \.file) { p in
                    Text("\(p.name) · \(p.file)：\(engine.filePresent(p.file) ? "在" : "缺")").font(.caption)
                }
                Text("加载、合成耗时见上面「我的声音」一栏（同一个模型）").font(.caption)
                Button(measuring ? "合成中…" : "用第一个预设合成一句并播放") { Task { await measure() } }
                    .disabled(measuring)
            }
            Section("系统闹钟（\(systemAlarms.count)）") {
                if let listError { Text("读列表失败：\(listError)").foregroundStyle(.red) }
                ForEach(systemAlarms, id: \.id) { a in
                    VStack(alignment: .leading) {
                        Text("\(a.id.uuidString.prefix(8))  \(String(describing: a.state))  \(owner(a.id))").monospaced()
                        Text("响铃：\(Formatting.absolute(a.fireDate))").font(.caption)
                        Button("取消它（制造缺失）", role: .destructive) {
                            alarms.debugCancelSystemAlarm(a.id)
                            refresh()
                        }
                        .font(.caption)
                    }
                }
            }
            Section("库记录（\(items.count)）") {
                ForEach(items) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(i.id.uuidString.prefix(8)) \(i.kindRaw) \(i.statusRaw) \(i.isEnabled ? "开" : "关") \(i.endReasonRaw ?? "") \(i.issueRaw ?? "")").monospaced()
                        Text("sys=\(i.systemAlarmID.map { String($0.uuidString.prefix(8)) } ?? "—")  fallback=\(i.voiceFallback ? "是" : "否")").font(.caption)
                        Text("file=\(i.soundFileName.map { String($0.prefix(8)) } ?? "默认铃声/无")").font(.caption)
                        Text("预约时刻：\(Formatting.absolute(i.scheduledFireDate))").font(.caption)
                    }
                }
            }
            Section("待回收（\(retired.count)）") {
                ForEach(retired) { r in
                    Text("sys=\(r.systemAlarmID.map { String($0.uuidString.prefix(8)) } ?? "—") file=\(r.soundFileName.map { String($0.prefix(8)) } ?? "—") rec=\(r.recordingFile.map { String($0.prefix(8)) } ?? "—")")
                        .font(.caption).monospaced()
                }
            }
            Section("Library/Sounds（\(files.count)）") {
                ForEach(files, id: \.self) { Text($0).font(.caption).monospaced() }
            }
            Section("声音（\(voices.count)）") {
                ForEach(voices) { v in
                    Text("\(v.name) \(v.stateRaw)\(v.id == alarms.profile.defaultVoiceID ? " · 默认" : "")\n\(v.engineVoiceRef)").font(.caption)
                }
            }
            Section("日志") {
                Button("清空日志") { alarms.log.clear(); refresh() }
                ForEach(Array(logLines.enumerated()), id: \.offset) { Text($0.element).font(.caption2).monospaced() }
            }
        }
        .navigationTitle("调试")
        .onAppear(perform: refresh)
        .onDisappear { player.stop() }
    }

    private func owner(_ id: UUID) -> String {
        if items.contains(where: { $0.systemAlarmID == id }) { return "属于闹钟" }
        if retired.contains(where: { $0.systemAlarmID == id }) { return "待回收" }
        return "不认识"
    }

    /// V11：刚创建的识别器 supportsOnDeviceRecognition 可能还没准备好，所以读两次
    private func probeSpeech() async {
        let auth = LiveSpeechAccess.map(SFSpeechRecognizer.authorizationStatus())
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) else {
            speechProbe = ["zh-CN 识别器创建失败（nil）"]
            return
        }
        func line(_ label: String) -> String {
            "\(label)：isAvailable=\(r.isAvailable) supportsOnDevice=\(r.supportsOnDeviceRecognition)"
        }
        speechProbe = ["授权：\(auth)", line("刚创建")]
        try? await Task.sleep(for: .seconds(3))
        speechProbe.append(line("3 秒后"))
    }

    private func refresh() {
        do { systemAlarms = try alarms.gateway.alarms(); listError = nil }
        catch { systemAlarms = []; listError = "\((error as NSError).domain)#\((error as NSError).code)" }
        files = alarms.store.soundFiles().map { name in
            let attrs = try? FileManager.default.attributesOfItem(atPath: alarms.store.soundURL(name).path)
            let size = (attrs?[.size] as? Int) ?? 0
            let protection = (attrs?[.protectionKey] as? FileProtectionType)?.rawValue ?? "?"
            return "\(name.prefix(8))… \(size / 1024)KB \(protection)"
        }
        logLines = alarms.log.lines
        zip = AppContainer.shared.zipVoice.currentMetrics
        loadedModel = AppContainer.shared.modelQueue.loadedModel
        samples = alarms.store.sampleFiles().map { String($0.prefix(12)) + "…" }
        memory = MemoryProbe.read()
    }

    /// 用第一个预设（模型没加载时含冷加载）合成一句，播放，并刷新耗时和内存
    private func measure() async {
        measuring = true
        defer { measuring = false; refresh() }
        guard let first = PresetVoices.all.first,
              let voice = voices.first(where: { $0.engineKindRaw == PresetVoiceEngine.kind && $0.name == first.name }) else {
            note = "还没有预设声音（模型或参考音不全，或还没同步）"
            return
        }
        do {
            player.play(try await alarms.preview(voiceID: voice.id, text: "七点了，该起床了"))
            note = "已合成「\(voice.name)」"
        } catch {
            note = (error as? AlarmServiceError)?.message ?? "没合成出来"
        }
    }

    /// V27：用「我的声音」（模型没加载时含冷加载）合成一句带字母和数字的话
    private func measureMyVoice() async {
        measuring = true
        defer { measuring = false; refresh() }
        guard let voice = alarms.myVoice() else {
            note = "还没录「我的声音」"
            return
        }
        do {
            player.play(try await alarms.preview(voiceID: voice.id, text: "七点了，该吃2片药，再做PPT了"))
            note = "已合成「我的声音」"
        } catch {
            note = (error as? AlarmServiceError)?.message ?? "没合成出来"
        }
    }

    private func preview() async {
        guard let url = await alarms.debugPreviewDefaultVoice(text: "七点了，该起床了") else {
            note = "没有可用的系统声音"
            return
        }
        player.play(url)
        note = "正在播放默认声音"
    }
}

/// 进程内存（V22）：task_vm_info 的 phys_footprint 和 ledger_phys_footprint_peak（进程的物理内存峰值），单位 MB。
enum MemoryProbe {
    static func read() -> (now: Int64, peak: Int64)? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return (Int64(info.phys_footprint >> 20), info.ledger_phys_footprint_peak >> 20)
    }
}
#endif
