import AVFoundation
import AlarmKit
import Foundation
import SwiftData
@testable import AguClock

struct InjectedError: Error {}

/// 假 AlarmKitGateway：记下每次调用，可注入各种失败。
@MainActor
final class FakeGateway: AlarmKitGateway {
    var authorization: AlarmAuth = .authorized
    var authorizationAfterRequest: AlarmAuth = .authorized
    private(set) var stored: [UUID: SystemAlarm] = [:]
    private(set) var requests: [UUID: ScheduleRequest] = [:]
    private(set) var scheduleCalls: [ScheduleRequest] = []
    private(set) var cancelCalls: [UUID] = []
    private(set) var stopCalls: [UUID] = []

    var listFails = false
    var scheduleError: Error?
    var scheduleLandsDespiteError = false
    var scheduleDelay: Duration?
    var cancelFails: Set<UUID> = []
    var onSchedule: ((ScheduleRequest) -> Void)?

    func requestAuthorization() async -> AlarmAuth {
        authorization = authorizationAfterRequest
        return authorization
    }

    func alarms() throws -> [SystemAlarm] {
        if listFails { throw InjectedError() }
        return Array(stored.values)
    }

    func schedule(_ request: ScheduleRequest) async throws {
        scheduleCalls.append(request)
        onSchedule?(request)
        if let scheduleDelay { try? await Task.sleep(for: scheduleDelay) }
        if let scheduleError {
            if scheduleLandsDespiteError { land(request) }
            throw scheduleError
        }
        land(request)
    }

    func cancel(id: UUID) throws {
        cancelCalls.append(id)
        if cancelFails.contains(id) { throw InjectedError() }
        stored[id] = nil
    }

    func stop(id: UUID) throws {
        stopCalls.append(id)
        guard let alarm = stored[id], alarm.isAlerting else { return }
        if case .fixed? = requests[id]?.when { stored[id] = nil } else { stored[id]?.state = .scheduled }
    }

    // 测试里用来摆布系统状态
    func land(_ r: ScheduleRequest) {
        var fire: Date?
        if case .fixed(let d) = r.when { fire = d }
        stored[r.id] = SystemAlarm(id: r.id, state: .scheduled, fireDate: fire)
        requests[r.id] = r
    }
    func remove(_ id: UUID?) { if let id { stored[id] = nil } }
    func removeAll() { stored.removeAll() }
    func setAlerting(_ id: UUID?) { if let id { stored[id]?.state = .alerting } }
    func injectUnknown() -> UUID {
        let id = UUID()
        stored[id] = SystemAlarm(id: id, state: .scheduled, fireDate: nil)
        return id
    }
    func resetCounters() {
        scheduleCalls = []
        cancelCalls = []
        stopCalls = []
    }
}

/// 假引擎。
final class FakeEngine: VoiceEngine {
    enum Behavior {
        case ok
        case fail
        case delay(Duration)                 // 响应取消
        case hangIgnoringCancel              // 永不返回，取消也不理
        case lateIgnoringCancel(TimeInterval) // 不理取消，过一会儿送来结果
    }

    let kindRaw: String
    let tempDir: URL
    var voices: [EngineVoice] = []
    var behavior: Behavior = .ok
    var onSynthesize: (() -> Void)?
    private(set) var calls = 0

    init(kind: String, tempDir: URL) {
        kindRaw = kind
        self.tempDir = tempDir
    }

    func builtinVoices() async -> [EngineVoice] { voices }

    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio {
        calls += 1
        onSynthesize?()
        switch behavior {
        case .ok:
            return try ToneFile.make(in: tempDir)
        case .fail:
            throw InjectedError()
        case .delay(let d):
            try await Task.sleep(for: d)
            return try ToneFile.make(in: tempDir)
        case .hangIgnoringCancel:
            await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
            throw InjectedError()
        case .lateIgnoringCancel(let seconds):
            await withUnsafeContinuation { (c: UnsafeContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() }
            }
            return try ToneFile.make(in: tempDir)
        }
    }
}

enum ToneFile {
    /// 一段 22.05kHz 单声道正弦波，模拟系统合成的输出
    static func make(in dir: URL, seconds: Double = 0.4, sampleRate: Double = 22_050, channels: AVAudioChannelCount = 1) throws -> RawAudio {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).caf")
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels, interleaved: false)!
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for ch in 0..<Int(channels) {
            let data = buffer.floatChannelData![ch]
            for i in 0..<Int(frames) { data[i] = 0.3 * sinf(2 * .pi * 440 * Float(i) / Float(sampleRate)) }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return RawAudio(fileURL: url)
    }
}

/// 一套隔离的测试环境：内存 SwiftData、临时目录、假 gateway、两个假引擎、可控墙上时钟、可注入保存失败。
@MainActor
final class Harness {
    let container: ModelContainer
    let gateway = FakeGateway()
    let root: URL
    let store: SoundStore
    let system: FakeEngine
    let clone: FakeEngine
    /// 端侧预设的假引擎（kind = localModel），报 PresetVoices 的四个声音（ref = 参考音文件名）。只在 presets: true 时注册
    let presets: FakeEngine
    /// 额外注册的引擎（如真实的 PresetVoiceEngine、ZipVoiceEngine）；按 kindRaw 覆盖同名的
    var extraEngines: [VoiceEngine] = []
    private let registerPresets: Bool
    var clock: Date
    var tz = TimeZone(identifier: "Asia/Shanghai")!
    var saveCount = 0
    var failSaveAt: Set<Int> = []
    private(set) var service: AlarmService!

    /// 2026-12-05 08:00:00 上海
    static let start: Date = {
        var c = DateComponents(year: 2026, month: 12, day: 5, hour: 8, minute: 0)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return Calendar(identifier: .gregorian).date(from: c)!
    }()

    init(presets registerPresets: Bool = false) throws {
        self.registerPresets = registerPresets
        container = try ModelContainer(for: AlarmItem.self, RetiredResource.self, Voice.self, UserProfile.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        root = FileManager.default.temporaryDirectory.appendingPathComponent("agu-tests-\(UUID().uuidString)")
        store = SoundStore(soundsDir: root.appendingPathComponent("Sounds"),
                           recordingsDir: root.appendingPathComponent("Recordings"),
                           tempDir: root.appendingPathComponent("tmp"))
        system = FakeEngine(kind: SystemVoiceEngine.kind, tempDir: store.tempDir)
        clone = FakeEngine(kind: "cloudClone", tempDir: store.tempDir)
        system.voices = [EngineVoice(ref: "sys.best", name: "系统声音甲", rank: 0),
                         EngineVoice(ref: "sys.other", name: "系统声音乙", rank: 2)]
        presets = FakeEngine(kind: PresetVoiceEngine.kind, tempDir: store.tempDir)
        presets.voices = PresetVoices.all.enumerated().map { EngineVoice(ref: $1.file, name: $1.name, rank: $0) }
        clock = Harness.start
        service = makeService()
    }

    /// 新建一个服务实例（同一个库、同一套文件），模拟冷启动
    func makeService() -> AlarmService {
        var engines: [String: VoiceEngine] = [system.kindRaw: system, clone.kindRaw: clone]
        if registerPresets { engines[presets.kindRaw] = presets }
        for e in extraEngines { engines[e.kindRaw] = e }
        let s = AlarmService(context: container.mainContext, gateway: gateway,
                             engines: VoiceEngineRegistry(engines: engines),
                             catalog: VoiceCatalog(), store: store,
                             log: AppLog(defaults: UserDefaults(suiteName: "agu-tests-\(UUID().uuidString)")!))
        s.now = { [unowned self] in self.clock }
        s.timeZone = { [unowned self] in self.tz }
        s.saver = { [unowned self] ctx in
            self.saveCount += 1
            if self.failSaveAt.contains(self.saveCount) { throw InjectedError() }
            try ctx.save()
        }
        return s
    }

    func replaceService() { service = makeService() }

    /// 同步系统声音；cloneAsDefault 时再加一个「克隆」声音并设为默认（用来区分目标声音和系统兜底）
    func setUpVoices(cloneAsDefault: Bool = false) async throws {
        await service.syncVoices()
        if cloneAsDefault {
            let v = Voice(name: "我的声音", engineKindRaw: clone.kindRaw, engineVoiceRef: "clone-1", createdAt: clock)
            v.consentAt = clock                                 // 克隆类声音没有同意时间造不出合成请求（7.7）
            service.context.insert(v)
            service.profile.defaultVoiceID = v.id
            try service.context.save()
        }
    }

    /// 让接下来第 n 次保存失败（从 1 数）
    func failSave(after n: Int) { failSaveAt = [saveCount + n] }

    // MARK: 草稿

    func once(minutesFromNow m: Int, task: String? = "健身", id: UUID = UUID()) -> AlarmDraft {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: clock.addingTimeInterval(TimeInterval(m * 60)))
        return AlarmDraft(id: id, schedule: .once(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!), task: task)
    }

    func onceAt(hour: Int, minute: Int, task: String? = "健身") -> AlarmDraft {
        AlarmDraft(id: UUID(), schedule: .once(year: 2026, month: 12, day: 5, hour: hour, minute: minute), task: task)
    }

    func weekly(mask: Int = 0b10101, hour: Int = 7, minute: Int = 0) -> AlarmDraft {
        AlarmDraft(id: UUID(), schedule: .weekly(weekdayMask: mask, hour: hour, minute: minute), task: "健身")
    }

    func timer(_ minutes: Int) -> AlarmDraft {
        AlarmDraft(id: UUID(), schedule: .timer(minutes: minutes), task: "关火")
    }

    // MARK: 查询

    func item(_ id: UUID) -> AlarmItem? { service.fetchItem(id) }
    var items: [AlarmItem] { service.allItems() }
    var retired: [RetiredResource] { service.allRetired() }
    var soundFiles: Set<String> { Set(store.soundFiles()) }
    var tempFiles: [String] { (try? FileManager.default.contentsOfDirectory(atPath: store.tempDir.path)) ?? [] }

    /// 「收拾干净」：系统里的预约恰好是启用中闹钟的 systemAlarmID；没有待回收；铃声目录里恰好是被引用的文件；没有 pending
    func isClean() -> Bool {
        let live = items.filter { $0.status != .ended }
        let expectedAlarms = Set(live.filter(\.isEnabled).compactMap(\.systemAlarmID))
        let referenced = Set(items.compactMap(\.soundFileName))
        return Set(gateway.stored.keys) == expectedAlarms
            && retired.isEmpty
            && soundFiles == referenced
            && live.allSatisfy { !$0.isEnabled || $0.status == .active }
    }
}
