import AguCore
import Foundation
import Observation

/// 录「我的声音」的流程状态（7.7、9.9）。界面只读它、调它的方法；文件的去留都在这里管：
/// - 原始录音处理完（或作废、取消）立刻删；
/// - 候选样本和试听只在 `tmp/agu/`，点「用这个声音」才交给 `saveMyVoice` 落盘；重录、离开页面都删掉。
@MainActor @Observable
final class MyVoiceFlow {
    enum Step: Equatable {
        case consent       // ① 勾选同意
        case micDenied     // ② 麦克风被拒：说明 +「去设置」，不显示录音按钮
        case record        // ③ 按住照着念
        case review        // ④⑤ 回放、试听、用这个声音 / 重录
    }

    private(set) var step: Step = .consent
    var consented = false
    private(set) var isRecording = false
    private(set) var processing = false
    /// 当前要告诉用户的一句话（太短、太小声、被打断、没合成出来……）
    private(set) var problem: String?
    private(set) var candidate: URL?
    private(set) var previewURL: URL?
    private(set) var previewing = false
    private(set) var saving = false

    private let alarms: AlarmService
    private let mic: MicAccess
    private let recorder: VoiceRecorder
    private let tempDir: URL
    private let process: (URL, URL) throws -> Void
    private var rawURL: URL?
    private var consentAt: Date?
    /// 候选的代数：每换一次候选（重录、离开）加一。试听结果回来时代数变了就作废
    private var generation = 0
    /// 保存途中用户离开了：不删候选（saveMyVoice 还要读它），由 save() 收尾时删
    private var leaveAfterSave = false

    /// 保存成功、但设成默认没成功（声音已经在了）
    struct SavedButNotDefault: Error {}

    init(alarms: AlarmService, mic: MicAccess, recorder: VoiceRecorder, tempDir: URL,
         process: @escaping (URL, URL) throws -> Void = SampleProcessor.process) {
        self.alarms = alarms
        self.mic = mic
        self.recorder = recorder
        self.tempDir = tempDir
        self.process = process
        recorder.onInterrupted = { [weak self] in self?.recordingInterrupted() }
    }

    /// 屏幕上照着念的那句话
    var script: String { MyVoiceScript.currentSentence }

    // MARK: - ① ② 同意与麦克风

    /// 点「下一步」：不勾同意什么都不做；还没问过麦克风就先请求，同意了才进录音
    func continueFromConsent() async {
        guard consented else { return }
        consentAt = alarms.now()
        await checkMicrophone()
    }

    /// 从「去设置」回来时也调它，重新看一次权限
    func checkMicrophone() async {
        switch mic.permission {
        case .granted:
            step = .record
        case .denied:
            step = .micDenied
        case .undetermined:
            step = await mic.request() ? .record : .micDenied
        }
    }

    // MARK: - ③ 录音

    func startRecording() {
        guard step == .record, !isRecording, !processing else { return }
        problem = nil
        let url = tempDir.appendingPathComponent("raw-\(UUID().uuidString).caf")
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try recorder.start(to: url)
            rawURL = url
            isRecording = true
        } catch {
            try? FileManager.default.removeItem(at: url)
            problem = SampleProcessor.Failure.unreadable.message
        }
    }

    /// 松手：处理成候选（放 tmp/agu/），原始录音立刻删掉
    func stopRecording() async {
        guard isRecording, let raw = rawURL else { return }
        isRecording = false
        rawURL = nil
        guard recorder.stop() else {
            try? FileManager.default.removeItem(at: raw)
            problem = "录音被打断了，这次不算，请再录一次"
            return
        }
        processing = true
        defer { processing = false }
        let out = tempDir.appendingPathComponent(MyVoiceScript.newFileName())
        let process = self.process
        let result: Result<Void, Error> = await Task.detached { Result { try process(raw, out) } }.value
        try? FileManager.default.removeItem(at: raw)                    // 处理完就删原始录音
        switch result {
        case .success:
            candidate = out
            step = .review
        case .failure(let error):
            try? FileManager.default.removeItem(at: out)
            problem = (error as? SampleProcessor.Failure)?.message ?? SampleProcessor.Failure.unreadable.message
        }
    }

    /// 录音中途被打断（来电、切到后台）：这次作废
    func recordingInterrupted() {
        guard isRecording else { return }
        isRecording = false
        _ = recorder.stop()
        if let raw = rawURL { try? FileManager.default.removeItem(at: raw) }
        rawURL = nil
        problem = "录音被打断了，这次不算，请再录一次"
    }

    // MARK: - ④ 试听

    /// 用候选样本合成试听句（闸门外，15 秒时限）。试听句里带一个字母词，让用户听到字母怎么念。
    /// 失败后界面上的「再合成一次」也调它。
    func makePreview(text: String) async {
        guard let candidate, let consentAt, !previewing else { return }
        let myGeneration = generation
        previewing = true
        discardPreview()
        let result: Result<URL, Error>
        do { result = .success(try await alarms.previewCandidate(sampleURL: candidate, text: text, consentAt: consentAt)) }
        catch { result = .failure(error) }
        guard myGeneration == generation else {                         // 合成期间重录或离开了：结果作废
            if case .success(let url) = result { try? FileManager.default.removeItem(at: url) }
            return                                                      // previewing 已由换代时清掉
        }
        previewing = false
        switch result {
        case .success(let url): previewURL = url
        case .failure: problem = "试听没合成出来，可以点「再合成一次」，或重录"
        }
    }

    // MARK: - ⑤ 用这个声音 / 重录 / 离开

    /// 点「用这个声音」：这时才落盘。makeDefault = 旁边那个「设为默认声音」开关。
    /// 保存成功但设默认失败时抛 SavedButNotDefault（声音已经在了，界面要如实说）。
    func save(makeDefault: Bool) async throws {
        guard let candidate, let consentAt, !saving else { return }
        saving = true
        defer {
            saving = false
            if leaveAfterSave { leave() }
        }
        let id = try await withBackgroundTask("保存我的声音") {
            try await alarms.saveMyVoice(candidate: candidate, consentAt: consentAt)
        }
        leave()                                                         // 已经落盘：候选和试听都不要了
        if makeDefault {
            do { try await withBackgroundTask("改默认声音") { try await alarms.setDefaultVoice(id: id) } }
            catch { throw SavedButNotDefault() }
        }
    }

    /// 点「重录」：删掉候选和试听，回到录音
    func rerecord() {
        discardCandidate()
        problem = nil
        step = .record
    }

    /// 离开页面：录到一半的、候选、试听全删，声音页里不会多出东西
    func leave() {
        guard !saving else {                                            // 保存中：saveMyVoice 还要读候选
            leaveAfterSave = true
            return
        }
        leaveAfterSave = false
        if isRecording { recorder.cancel() }
        isRecording = false
        if let raw = rawURL { try? FileManager.default.removeItem(at: raw) }
        rawURL = nil
        discardCandidate()
    }

    private func discardCandidate() {
        if let candidate { try? FileManager.default.removeItem(at: candidate) }
        candidate = nil
        generation += 1                                                 // 在途的试听作废
        previewing = false
        discardPreview()
    }

    private func discardPreview() {
        if let previewURL { try? FileManager.default.removeItem(at: previewURL) }
        previewURL = nil
    }
}
