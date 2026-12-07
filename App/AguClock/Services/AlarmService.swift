import AguCore
import Foundation
import Observation
import SwiftData

/// 界面要看的服务状态（红条、黄条、设置页的两行提示）。
@MainActor @Observable
final class ServiceStatus {
    var authorization: AlarmAuth = .notDetermined
    /// 系统里有、但不属于任何闹钟也不在待回收里的预约（4.5 第 3 步）
    var unknownAlarmIDs: [UUID] = []
    /// 待回收里还没撤掉的系统闹钟数
    var retiredPendingCount = 0
    /// 对账有实际改动时的一条可关闭提示
    var banner: String?
    /// 对账中止的原因
    var lastProblem: String?
}

/// 建、改、删闹钟的唯一入口（4.1）。UI、Siri、快捷指令都只调它。
/// 所有改库或改系统闹钟的操作都进同一个串行闸门；模型对象只在主 actor 上读写；改模型到保存之间没有 await。
@MainActor
final class AlarmService {
    let context: ModelContext
    let gateway: AlarmKitGateway
    let engines: VoiceEngineRegistry
    let catalog: VoiceCatalog
    let store: SoundStore
    let log: AppLog
    let status = ServiceStatus()
    /// 一次性闹钟至少要在「现在 + 这么多秒」之后（V17）。确认卡的主按钮判定用同一个数（5.3）
    nonisolated static let minimumLead: TimeInterval = 5

    /// 可注入：墙上时钟和时区（单测用可控时钟）
    var now: () -> Date = { Date() }
    var timeZone: () -> TimeZone = { TimeZone.current }
    /// 保存的薄封装，单测注入「保存失败」
    var saver: (ModelContext) throws -> Void = { try $0.save() }

    let gate = SerialGate()
    private var reconcileTask: Task<Void, Never>?
    private var reconcileAgain = false
    /// 已跑过的对账轮数（测试用）
    private(set) var reconcileRounds = 0

    init(context: ModelContext, gateway: AlarmKitGateway, engines: VoiceEngineRegistry,
         catalog: VoiceCatalog, store: SoundStore, log: AppLog) {
        self.context = context
        self.gateway = gateway
        self.engines = engines
        self.catalog = catalog
        self.store = store
        self.log = log
        store.prepare()
        if (try? context.fetch(FetchDescriptor<UserProfile>()))?.isEmpty ?? true {
            context.insert(UserProfile())
            try? context.save()
        }
        status.authorization = gateway.authorization
    }

    // MARK: - 公开入口

    /// 界面发起的保存先调它：还没问过权限就在闸门外、截止时间起算之前申请（4.2 第 0 步、4.7）。
    func requestAuthorizationIfNeeded() async {
        if gateway.authorization == .notDetermined {
            _ = await gateway.requestAuthorization()
        }
        status.authorization = gateway.authorization
    }

    /// 界面用：先申请权限，再按场景起算截止时间，再保存。
    func saveFromApp(_ draft: AlarmDraft) async throws -> AlarmSummary {
        await requestAuthorizationIfNeeded()
        let deadline: Deadline
        if case .timer = draft.schedule { deadline = .timer() } else { deadline = .app() }
        return try await save(draft, deadline: deadline)
    }

    /// 新建和编辑同一个入口，按 draft.id 判断（4.2、4.3）。
    func save(_ draft: AlarmDraft, deadline: Deadline) async throws -> AlarmSummary {
        try await gate.run { try await self.saveInGate(draft, deadline: deadline) }
    }

    func setEnabled(id: UUID, _ on: Bool, deadline: Deadline) async throws {
        try await gate.run { try await self.setEnabledInGate(id: id, on, deadline: deadline) }
    }

    /// 删除闹钟，也用于取消倒计时。系统闹钟、铃声、母带进待回收；取消没成功的留着下次重试。
    func delete(id: UUID) async throws {
        try await gate.run {
            guard let item = self.fetchItem(id) else { return }
            let r = RetiredResource(systemAlarmID: item.systemAlarmID, soundFileName: item.soundFileName,
                                    recordingFile: item.recordingFile, createdAt: self.now())
            self.context.delete(item)
            if !r.isEmpty { self.context.insert(r) }
            try self.commit()
            self.log.add(.deleted, alarm: id)
            if !r.isEmpty { self.processRetired(r, userInitiated: true) }
            self.refreshRetiredCount()
        }
    }

    /// 改全局称呼。改完调一次对账，renderKey 对不上的会被逐个替换（4.5）。
    func setNickname(_ name: String) async throws {
        try await gate.run {
            self.profile.nickname = name
            try self.commit()
        }
        requestReconcile()
    }

    /// 启动和回到前台时同步内置声音行（3.3）：系统声音和端侧预设；顺带核对「我的声音」那一行还能不能用（7.7）。
    /// 先在闸门外问齐各引擎，再在**同一次闸门**里全部登记、决定默认声音（否则首次启动时默认会先落到系统声音上）。
    func syncVoices() async {
        var voicesByKind: [String: [EngineVoice]] = [:]
        for (kind, engine) in engines.engines where VoiceCatalog.builtinKinds.contains(kind) {
            voicesByKind[kind] = await engine.builtinVoices()
        }
        try? await gate.run {
            self.catalog.apply(voicesByKind, context: self.context, profile: self.profile, now: self.now())
            self.refreshMyVoiceState()
            try self.commit()
            self.log.add(.voicesSynced, count: voicesByKind.values.reduce(0) { $0 + $1.count })
        }
    }

    /// 改全局默认声音（4.1）：和改称呼一样，进闸门、改 UserProfile、保存、再触发对账，
    /// 跟随默认的启用中闹钟由对账逐个替换（renderKey 对不上）。
    func setDefaultVoice(id: UUID) async throws {
        try await gate.run {
            guard let voice = self.fetchVoice(id), voice.isReady else { throw AlarmServiceError.voiceUnavailable }
            guard self.profile.defaultVoiceID != id else { return }
            self.profile.defaultVoiceID = id
            try self.commit()
        }
        requestReconcile()
    }

    /// 试听的固定时限（4.1）。单测可调短。
    var previewTimeout: Duration = .seconds(15)

    /// 试听（4.1）：**不进闸门**，和定时器赛跑；产物在 tmp/agu/，由调用方播完即删。
    func preview(voiceID: UUID, text: String) async throws -> URL {
        guard let voice = fetchVoice(voiceID), voice.isReady,
              let engine = engines.engine(for: voice.engineKindRaw) else { throw AlarmServiceError.voiceUnavailable }
        let request = try makeRequest(voice, text: text)
        return try await previewRace(engine.kindRaw) { try await engine.synthesize(request) }
    }

    /// 试听的赛跑：固定时限，失败或超时都抛 previewFailed
    func previewRace(_ engineKind: String, _ work: @escaping () async throws -> RawAudio) async throws -> URL {
        let started = ContinuousClock.now
        switch await Self.race(until: started + previewTimeout, work) {
        case .audio(let raw):
            return raw.fileURL
        case .timedOut:
            log.add(.synthTimeout, engine: engineKind, ms: Self.ms(since: started))
        case .failed(let error):
            log.add(.synthFailed, engine: engineKind, ms: Self.ms(since: started), error: error)
        }
        throw AlarmServiceError.previewFailed
    }

    /// 用户在设置页点「清理」：把未知预约登记进待回收再处理（用户亲手发起，正在响的先停）。
    func cleanUpUnknownAlarms() async {
        for id in status.unknownAlarmIDs {
            try? await gate.run {
                guard !self.isKnownSystemAlarm(id) else { return }
                let r = RetiredResource(systemAlarmID: id, createdAt: self.now())
                self.context.insert(r)
                try self.commit()
                self.processRetired(r, userInitiated: true)
            }
        }
        await reconcileNow()
    }

    /// 对账（4.5）。运行中再被触发只记一次待办，本轮结束后补跑一轮。
    func requestReconcile() {
        if reconcileTask != nil {
            reconcileAgain = true
            return
        }
        reconcileTask = Task { @MainActor in
            repeat {
                self.reconcileAgain = false
                await self.reconcileOnce()
            } while self.reconcileAgain
            self.reconcileTask = nil
        }
    }

    /// 只等已经在跑的对账（含补跑）结束，**不触发**新的一轮（测试用：验证某个入口自己触发了对账）
    func waitForPendingReconcile() async {
        await reconcileTask?.value
    }

    /// 触发一次对账并等它（含补跑）结束
    func reconcileNow() async {
        requestReconcile()
        await reconcileTask?.value
    }

    // MARK: - 读

    var profile: UserProfile {
        if let p = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first { return p }
        let p = UserProfile()
        context.insert(p)
        return p
    }

    func fetchItem(_ id: UUID) -> AlarmItem? {
        (try? context.fetch(FetchDescriptor<AlarmItem>(predicate: #Predicate { $0.id == id })))?.first
    }

    func allItems() -> [AlarmItem] {
        (try? context.fetch(FetchDescriptor<AlarmItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    func allRetired() -> [RetiredResource] {
        (try? context.fetch(FetchDescriptor<RetiredResource>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    /// 读失败要区别于「0 条」的地方用这两个（待回收的引用检查、未知预约统计）
    func fetchItemsOrThrow() throws -> [AlarmItem] { try context.fetch(FetchDescriptor<AlarmItem>()) }
    func fetchRetiredOrThrow() throws -> [RetiredResource] { try context.fetch(FetchDescriptor<RetiredResource>()) }

    func fetchVoice(_ id: UUID) -> Voice? {
        (try? context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { $0.id == id })))?.first
    }

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone()
        return c
    }

    /// 一次性的绝对时刻：once 按当前时区换算钟面时间；timer = 开始时刻 + 时长（与时区无关）。每周的返回 nil。
    func oneShotDate(_ cfg: AlarmConfig, timerStartedAt: Date?) -> Date? {
        switch cfg.schedule {
        case let .once(y, m, d, h, mi):
            return ClockFace.date(year: y, month: m, day: d, hour: h, minute: mi, calendar: calendar)
        case let .timer(minutes):
            return timerStartedAt.map { ClockFace.timerFireDate(startedAt: $0, minutes: minutes) }
        case .weekly:
            return nil
        }
    }

    /// 系统里那条预约的下次响铃：一次性的看 scheduledFireDate，每周的按记录算下次响铃（4.1 维护窗口）。
    func nextFire(of item: AlarmItem) -> Date? {
        if item.isOneShot { return item.scheduledFireDate }
        return ClockFace.nextWeeklyFireDate(weekdayMask: item.weekdayMask, hour: item.hour ?? 0, minute: item.minute ?? 0,
                                            after: now(), calendar: calendar)
    }

    /// 重新查询一个系统预约。读列表失败抛 listUnavailable（绝不把「读不到」当成「不在」）。
    func systemAlarm(_ id: UUID?) throws -> SystemAlarm? {
        guard let id else { return nil }
        do { return try gateway.alarms().first { $0.id == id } }
        catch { throw AlarmServiceError.listUnavailable }
    }

    /// 读库失败时按「认识」处理（宁可不清理）
    func isKnownSystemAlarm(_ id: UUID) -> Bool {
        guard let items = try? fetchItemsOrThrow(), let rows = try? fetchRetiredOrThrow() else { return true }
        return items.contains { $0.systemAlarmID == id } || rows.contains { $0.systemAlarmID == id }
    }

    // MARK: - 写的基础

    /// 保存；失败就回滚上下文并抛 saveFailed。
    func commit() throws {
        do {
            try saver(context)
        } catch {
            context.rollback()
            log.add(.saveFailed, error: error)
            throw AlarmServiceError.saveFailed
        }
    }

    // MARK: - 新建与编辑

    private func saveInGate(_ draft: AlarmDraft, deadline: Deadline) async throws -> AlarmSummary {
        if let item = fetchItem(draft.id) {
            return try await edit(item, draft: draft, deadline: deadline)
        }
        var cfg = AlarmConfig(draft: draft, existingRecording: nil)
        var newRecording: URL?
        if case .recording(let url) = draft.sound {
            guard let url else { throw AlarmServiceError.invalid }
            newRecording = url
            cfg.recordingFile = SoundStore.newFileName()
        }
        try validate(cfg, timerStartedAt: now())

        // 先写库：pending、启用；倒计时这一步定下开始时刻
        let item = AlarmItem(id: draft.id, createdAt: now())
        cfg.apply(to: item)
        let phrase = cfg.phrase(globalNickname: profile.nickname)
        item.displayText = phrase.display
        item.spokenText = phrase.spoken
        if cfg.isTimer { item.timerStartedAt = now() }
        context.insert(item)
        try commit()
        switch draft.origin {
        case .app: log.add(.createdFromApp, alarm: item.id)
        case .siri: log.add(.createdFromSiri, alarm: item.id)
        case .shortcut: log.add(.createdFromShortcut, alarm: item.id)
        }

        // 原声：临时录音复制（不是移动）到已登记的母带文件名
        if let src = newRecording, let name = cfg.recordingFile {
            do { try FileManager.default.copyItem(at: src, to: store.recordingURL(name)) }
            catch {
                discardFailedCreate(item)
                throw AlarmServiceError.recordingFailed
            }
        }

        do {
            let outcome = try await ensureScheduled(item, deadline: deadline)
            return summary(item, outcome)
        } catch AlarmServiceError.notAuthorized where !cfg.isTimer {
            throw AlarmServiceError.notAuthorized          // 记录保留（pending + notAuthorized），拿到权限后对账排上
        } catch {
            log.add(.createFailed, alarm: item.id, error: error)
            discardFailedCreate(item)                       // 其他失败、倒计时的任何失败：不留记录
            throw error
        }
    }

    /// 新建失败的善后：删掉刚插入的记录，资源进待回收（4.2 第 5 步）。
    /// 已知限制（双重故障）：如果这里删记录的保存本身也失败，记录会留成 pending，
    /// 之后被对账补排上——而用户刚被告知「没设成」。概率极低，暂不处理。
    private func discardFailedCreate(_ item: AlarmItem) {
        let r = RetiredResource(systemAlarmID: item.systemAlarmID, soundFileName: item.soundFileName,
                                recordingFile: item.recordingFile, createdAt: now())
        context.delete(item)
        if !r.isEmpty { context.insert(r) }
        do { try commit() } catch { return }
        if !r.isEmpty { processRetired(r, userInitiated: false) }
    }

    private func edit(_ item: AlarmItem, draft: AlarmDraft, deadline: Deadline) async throws -> AlarmSummary {
        guard item.kind != .timer, item.status != .ended, !AlarmConfig(draft: draft, existingRecording: nil).isTimer else {
            throw AlarmServiceError.notEditable
        }
        let cfg = AlarmConfig(draft: draft, existingRecording: item.recordingFile)
        var newRecording: URL?
        if case .recording(let url) = draft.sound {
            newRecording = url
            if url == nil && item.recordingFile == nil { throw AlarmServiceError.invalid }
        }

        // 幂等：配置完全相同且已经是 active，什么都不做
        if newRecording == nil, cfg == AlarmConfig(item: item), item.status == .active {
            return summary(item, currentOutcome(item))
        }
        try validate(cfg, timerStartedAt: nil)

        if !item.isEnabled || item.status == .pending {
            // 关闭中：只更新配置字段，不合成、不预约。pending（没权限、崩溃残留、上次补排没成功）：更新后排一次
            try applyEditedConfig(cfg, newRecording: newRecording, to: item)
            guard item.isEnabled else {
                log.add(.edited, alarm: item.id)
                return summary(item, currentOutcome(item))
            }
            do {
                let outcome = try await ensureScheduled(item, deadline: deadline)
                log.add(.edited, alarm: item.id)
                return summary(item, outcome)
            } catch AlarmServiceError.notAuthorized {
                throw AlarmServiceError.notAuthorized
            } catch {
                item.issue = .notScheduled
                try? commit()
                log.add(.editFailed, alarm: item.id, error: error)
                throw error
            }
        }

        // active：替换流程
        do {
            let result = try await replace(item, to: cfg, newRecording: newRecording, deadline: deadline, auto: false)
            log.add(.edited, alarm: item.id)
            if case .replaced(let outcome) = result { return summary(item, outcome) }
            return summary(item, currentOutcome(item))
        } catch {
            log.add(.editFailed, alarm: item.id, error: error)
            throw error
        }
    }

    /// 写配置字段并刷新句子（不碰排程状态）
    private func applyConfig(_ cfg: AlarmConfig, to item: AlarmItem) {
        cfg.apply(to: item)
        let phrase = cfg.phrase(globalNickname: profile.nickname)
        item.displayText = phrase.display
        item.spokenText = phrase.spoken
    }

    /// 关闭中或 pending 的闹钟改配置：新录音先登记再复制；不再被引用的旧母带在同一次保存里进待回收。
    private func applyEditedConfig(_ newCfg: AlarmConfig, newRecording: URL?, to item: AlarmItem) throws {
        var cfg = newCfg
        var credential: RetiredResource?
        if let src = newRecording {
            let name = SoundStore.newFileName()
            let r = RetiredResource(systemAlarmID: nil, recordingFile: name, createdAt: now())
            context.insert(r)
            try commit()
            do { try FileManager.default.copyItem(at: src, to: store.recordingURL(name)) }
            catch { processRetired(r, userInitiated: false); throw AlarmServiceError.recordingFailed }
            cfg.recordingFile = name
            credential = r
        }
        let oldRecording = item.recordingFile
        applyConfig(cfg, to: item)
        if newRecording != nil, item.issue == .recordingMissing { item.issue = nil }
        if let oldRecording, oldRecording != item.recordingFile {
            if credential == nil {
                let r = RetiredResource(systemAlarmID: nil, createdAt: now())
                context.insert(r)
                credential = r
            }
            credential?.recordingFile = oldRecording
        } else {
            credential?.recordingFile = nil
        }
        do {
            try commit()
        } catch {
            // 回滚后：新录音那条凭据（已落盘）仍指向新母带，交给它删
            if newRecording != nil, let credential { processRetired(credential, userInitiated: false) }
            throw error
        }
        if let credential { processRetired(credential, userInitiated: false) }
    }

    /// 校验（4.1）：星期为空、时长越界、日期不合法、时刻已过、手写句子为空或超过 60 字。
    private func validate(_ cfg: AlarmConfig, timerStartedAt: Date?) throws {
        if case .custom(let s) = cfg.sentence {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard AlarmConfig.hasSpeakableContent(t), t.count <= 60 else { throw AlarmServiceError.invalid }
        }
        switch cfg.schedule {
        case let .weekly(mask, h, mi):
            guard mask & 0x7F != 0, (0...23).contains(h), (0...59).contains(mi) else { throw AlarmServiceError.invalid }
        case let .timer(minutes):
            guard (1...1440).contains(minutes) else { throw AlarmServiceError.invalid }
        case .once:
            guard let date = oneShotDate(cfg, timerStartedAt: timerStartedAt) else { throw AlarmServiceError.invalid }
            guard date > now().addingTimeInterval(Self.minimumLead) else { throw AlarmServiceError.pastTime }
        }
    }

    private func summary(_ item: AlarmItem, _ outcome: SoundOutcome) -> AlarmSummary {
        AlarmSummary(id: item.id, displayText: item.displayText, sound: outcome, fireDate: nextFire(of: item))
    }

    private func currentOutcome(_ item: AlarmItem) -> SoundOutcome {
        if !item.voiceFallback { return .target }
        return item.soundFileName == nil ? .defaultRingtone : .systemVoice
    }

    // MARK: - 开关

    private func setEnabledInGate(id: UUID, _ on: Bool, deadline: Deadline) async throws {
        guard let item = fetchItem(id) else { throw AlarmServiceError.notFound }
        guard item.kind != .timer, item.status != .ended else { throw AlarmServiceError.notEditable }
        if on {
            if item.isEnabled && item.status == .active { return }
            item.isEnabled = true
            try commit()
            do {
                try await ensureScheduled(item, deadline: deadline)
                log.add(.toggled, alarm: id, count: 1)
            } catch AlarmServiceError.notAuthorized {
                throw AlarmServiceError.notAuthorized         // 开关保持打开，拿到权限后自动排上
            } catch {
                // 开关弹回去；这次换上的新 id 交给待回收去查、去撤
                log.add(.toggleFailed, alarm: id, error: error)
                let r = RetiredResource(systemAlarmID: item.systemAlarmID, createdAt: now())
                item.isEnabled = false
                item.systemAlarmID = nil
                item.status = .pending
                if !r.isEmpty { context.insert(r) }
                if (try? commit()) != nil, !r.isEmpty { processRetired(r, userInitiated: false) }
                throw error
            }
        } else {
            guard item.isEnabled else { return }
            let r = RetiredResource(systemAlarmID: item.systemAlarmID, createdAt: now())
            item.isEnabled = false
            item.systemAlarmID = nil
            item.status = .pending
            if item.issue != .recordingMissing && item.issue != .voiceCannotSpeak { item.issue = nil }   // 铃声本身的事留着
            if !r.isEmpty { context.insert(r) }
            try commit()
            log.add(.toggled, alarm: id, count: 0)
            // 用户关掉一个正在响的闹钟，就是要它停
            if !r.isEmpty { processRetired(r, userInitiated: true) }
            refreshRetiredCount()
        }
    }

    // MARK: - ensureScheduled（4.4）

    /// 所有「让一个闹钟进入已预约状态」的路径都走这里。失败时记录停在 pending，善后由调用方按场景做。
    @discardableResult
    func ensureScheduled(_ item: AlarmItem, deadline: Deadline) async throws -> SoundOutcome {
        // 0. 权限与时间
        guard gateway.authorization == .authorized else {
            if item.issue != .notAuthorized {
                item.issue = .notAuthorized
                try commit()
            }
            throw AlarmServiceError.notAuthorized
        }
        let cfg = AlarmConfig(item: item)
        if item.isOneShot {
            guard let d = oneShotDate(cfg, timerStartedAt: item.timerStartedAt), d > now().addingTimeInterval(Self.minimumLead) else {
                throw AlarmServiceError.pastTime
            }
        }

        // 1. 铃声可用 = 文件存在且 renderKey 等于按当前配置算出的值
        let phrase = cfg.phrase(globalNickname: profile.nickname)
        let expected = expectedRenderKey(cfg, spoken: phrase.spoken)
        let usable = item.renderKey != nil && item.renderKey == expected && store.soundExists(item.soundFileName)

        // 2. 先登记，再动手：同一次保存里写 pending、新 id、（需要时）新文件名，旧的进待回收
        let newID = UUID()
        let r = RetiredResource(systemAlarmID: item.systemAlarmID, createdAt: now())
        item.status = .pending
        item.systemAlarmID = newID
        item.displayText = phrase.display
        item.spokenText = phrase.spoken
        var newFile: String?
        if !usable {
            r.soundFileName = item.soundFileName
            newFile = SoundStore.newFileName()
            item.soundFileName = newFile
            item.renderKey = nil
        }
        if !r.isEmpty { context.insert(r) }
        try commit()

        // 3. 铃声不可用则合成到那个新文件名
        var outcome: SoundOutcome = .target
        if let newFile {
            let result = await render(cfg, spoken: phrase.spoken, into: newFile, deadline: deadline, mode: .full)!
            item.soundFileName = result.fileName
            item.renderKey = result.renderKey
            item.voiceFallback = result.fallback
            if result.recordingMissing { item.issue = .recordingMissing }
            else if result.cannotSpeak { item.issue = .voiceCannotSpeak }
            else if item.issue == .recordingMissing || item.issue == .voiceCannotSpeak { item.issue = nil }
            outcome = result.outcome
            try commit()
        }

        // 4. 预约紧前再查一次时间；一旦调用预约接口就等它返回，期间不出闸门
        let fire = item.isOneShot ? oneShotDate(cfg, timerStartedAt: item.timerStartedAt) : nil
        if item.isOneShot {
            guard let fire, fire > now().addingTimeInterval(Self.minimumLead) else { throw AlarmServiceError.pastTime }
        }
        guard ContinuousClock.now < deadline.end else { throw AlarmServiceError.timeout }
        do {
            try await gateway.schedule(try request(id: newID, cfg: cfg, fire: fire, title: item.displayText, sound: item.soundFileName))
        } catch {
            log.add(.scheduleFailed, alarm: item.id, system: newID, error: error)
            throw isLimitReached(error) ? AlarmServiceError.limitReached : AlarmServiceError.scheduleFailed
        }

        // 5. 只有预约成功返回之后才写 active
        item.status = .active
        item.scheduledFireDate = fire
        // 「录音丢了」「这句话选的声音念不了」是铃声本身的事，预约成功不清它们
        if item.issue != .recordingMissing && item.issue != .voiceCannotSpeak { item.issue = nil }
        try commit()
        log.add(.scheduled, alarm: item.id, system: newID)

        // 6. 处理第 2 步那条待回收
        if !r.isEmpty { processRetired(r, userInitiated: false) }
        return outcome
    }

    /// 一次性的必须带时刻；没有就是调用方的 bug，抛 invalid，绝不兜底成「现在」。
    func request(id: UUID, cfg: AlarmConfig, fire: Date?, title: String, sound: String?) throws -> ScheduleRequest {
        let when: ScheduleRequest.When
        if case let .weekly(mask, h, mi) = cfg.schedule {
            when = .weekly(mask: mask, hour: h, minute: mi)
        } else {
            guard let fire else { throw AlarmServiceError.invalid }
            when = .fixed(fire)
        }
        return ScheduleRequest(id: id, when: when, title: title, soundFileName: sound)
    }

    // MARK: - 替换流程（4.3）

    enum ReplaceResult { case replaced(SoundOutcome), unchanged }

    /// 先排新的、再撤旧的。auto = 由对账触发：只试目标声音，没有进展就零改动。
    func replace(_ item: AlarmItem, to newCfg: AlarmConfig, newRecording: URL?, deadline: Deadline, auto: Bool) async throws -> ReplaceResult {
        // 0. 没权限：什么都不留，直接告诉用户（读到的列表也不可信）
        guard gateway.authorization == .authorized else { throw AlarmServiceError.needsAuthorization }
        // 查询旧预约
        let s1 = item.systemAlarmID
        if try systemAlarm(s1)?.isAlerting == true { throw AlarmServiceError.ringing }

        // 1. 分配新 id（和需要的新文件名、新母带名），回滚凭据先落盘
        var cfg = newCfg
        let s2 = UUID()
        let m2: String? = newRecording != nil ? SoundStore.newFileName() : nil
        if let m2 { cfg.recordingFile = m2 }
        let phrase = cfg.phrase(globalNickname: profile.nickname)
        let expected = expectedRenderKey(cfg, spoken: phrase.spoken)
        let fileUsable = item.renderKey != nil && item.renderKey == expected && store.soundExists(item.soundFileName)
        let f2: String? = fileUsable ? nil : SoundStore.newFileName()
        let r = RetiredResource(systemAlarmID: s2, soundFileName: f2, recordingFile: m2, createdAt: now())
        context.insert(r)
        try commit()
        if let m2, let src = newRecording {
            do { try FileManager.default.copyItem(at: src, to: store.recordingURL(m2)) }
            catch {
                processRetired(r, userInitiated: false)
                throw AlarmServiceError.recordingFailed
            }
        }

        // 2. 需要的话合成新铃声到 F2
        var soundFile = item.soundFileName
        var key = item.renderKey
        var fallback = item.voiceFallback
        var recordingMissing = item.issue == .recordingMissing
        var cannotSpeak = item.issue == .voiceCannotSpeak
        var outcome = currentOutcome(item)
        var fileChanged = false
        if let f2 {
            var result = await render(cfg, spoken: phrase.spoken, into: f2, deadline: deadline, mode: auto ? .targetOnly : .full)
            if result == nil, auto, !store.soundExists(item.soundFileName) {
                // 现有文件缺失时才退到系统声音
                result = await render(cfg, spoken: phrase.spoken, into: f2, deadline: deadline, mode: .fallbackOnly)
                result?.cannotSpeak = cannotSpeak               // 跳过了目标声音，沿用原来的判断
            }
            // auto：结果是默认铃声、现状也是默认铃声 → 没有进展（不变量 10），不能算「换了文件」
            if let r = result, auto, r.fileName == nil, item.soundFileName == nil { result = nil }
            if let result {
                soundFile = result.fileName
                key = result.renderKey
                fallback = result.fallback
                recordingMissing = result.recordingMissing
                cannotSpeak = result.cannotSpeak
                outcome = result.outcome
                fileChanged = true
            }
        }
        // 是否一次性、时刻、排程是否相同，一律按**新配置**判断（每周 ↔ 只响一次的编辑会改变它）
        let newIsOneShot: Bool
        if case .weekly = cfg.schedule { newIsOneShot = false } else { newIsOneShot = true }
        let fire = newIsOneShot ? oneShotDate(cfg, timerStartedAt: item.timerStartedAt) : nil
        let scheduleSame: Bool
        switch (item.isOneShot, newIsOneShot) {
        case (true, true): scheduleSame = fire == item.scheduledFireDate
        case (false, false): scheduleSame = cfg.schedule == AlarmConfig(item: item).schedule
        default: scheduleSame = false
        }
        if auto && !fileChanged && scheduleSame {
            // 「铃声 + 排程」和现状完全一样：放弃，系统闹钟一下都没碰
            processRetired(r, userInitiated: false)
            log.add(.replaceSkipped, alarm: item.id)
            return .unchanged
        }

        // 3. 预约前复查（紧挨着第 4 步）
        let old: SystemAlarm?
        do { old = try systemAlarm(s1) }
        catch { processRetired(r, userInitiated: false); throw error }
        if old?.isAlerting == true {
            processRetired(r, userInitiated: false)
            throw AlarmServiceError.ringing
        }
        if old != nil, let oldFire = nextFire(of: item), oldFire.timeIntervalSince(now()) < 30 {
            processRetired(r, userInitiated: false)
            throw AlarmServiceError.aboutToRing
        }
        if newIsOneShot {
            guard let fire, fire > now().addingTimeInterval(Self.minimumLead) else {
                processRetired(r, userInitiated: false)
                throw AlarmServiceError.pastTime
            }
        }
        guard ContinuousClock.now < deadline.end else {
            processRetired(r, userInitiated: false)
            throw AlarmServiceError.timeout
        }

        // 4. 预约 S2，等它返回，期间不出闸门
        do {
            let req: ScheduleRequest
            do { req = try request(id: s2, cfg: cfg, fire: fire, title: phrase.display, sound: soundFile) }
            catch { processRetired(r, userInitiated: false); throw error }
            try await gateway.schedule(req)
        } catch AlarmServiceError.invalid {
            throw AlarmServiceError.invalid
        } catch {
            log.add(.scheduleFailed, alarm: item.id, system: s2, error: error)
            processRetired(r, userInitiated: false)     // S2 万一其实落地了，也由它查出来撤掉
            throw isLimitReached(error) ? AlarmServiceError.limitReached : AlarmServiceError.scheduleFailed
        }

        // 5. 同一次保存里完成交换：item ← 新的；R ← 旧的
        let oldFile = item.soundFileName
        let oldRecording = item.recordingFile
        cfg.apply(to: item)
        item.displayText = phrase.display
        item.spokenText = phrase.spoken
        item.systemAlarmID = s2
        item.soundFileName = soundFile
        item.renderKey = key
        item.voiceFallback = fallback
        item.scheduledFireDate = fire
        item.status = .active
        item.issue = recordingMissing ? .recordingMissing : (cannotSpeak ? .voiceCannotSpeak : nil)
        r.systemAlarmID = s1
        r.soundFileName = fileChanged ? oldFile : nil
        r.recordingFile = oldRecording != item.recordingFile ? oldRecording : nil
        do {
            try commit()                                  // 失败时已回滚：R 仍是 {S2, F2, M2}
        } catch {
            processRetired(r, userInitiated: false)
            throw error
        }
        log.add(.scheduled, alarm: item.id, system: s2)

        // 6. 取消 S1、确认不在、删旧文件、删 R；没完成的留给对账。
        // 已知限制（4.3）：若此后进程崩溃、同时系统又拒绝取消 S1，新旧两个预约会并存到某次对账撤掉 S1 为止，期间可能响两次。
        processRetired(r, userInitiated: false)
        return .replaced(outcome)
    }

    // MARK: - 合成（8.3）

    enum RenderMode { case full, targetOnly, fallbackOnly }

    struct RenderResult {
        var fileName: String?      // nil = 系统默认铃声
        var renderKey: String?
        var fallback: Bool
        var outcome: SoundOutcome
        var recordingMissing = false
        /// 目标是「我的声音」而这句话一个能念的字都没有（7.7）：用了系统声音，但不承诺「稍后自动换」
        var cannotSpeak = false
    }

    /// 合成用的声音：闹钟自己选的，没选就是全局默认；都没有就用当前最佳系统声音。
    func targetVoice(_ cfg: AlarmConfig) -> Voice? {
        if let id = cfg.voiceID ?? profile.defaultVoiceID, let v = fetchVoice(id) { return v }
        return catalog.bestSystemVoice(context: context)
    }

    /// renderKey 存明文（3.1）：合成 = 声音 id | engineVoiceRef | spokenText；原声 = rec | 母带文件名。
    func expectedRenderKey(_ cfg: AlarmConfig, spoken: String) -> String? {
        if cfg.isRecording { return cfg.recordingFile.map { "rec|\($0)" } }
        guard let v = targetVoice(cfg) else { return nil }
        return Self.renderKey(v, spoken: spoken)
    }

    static func renderKey(_ voice: Voice, spoken: String) -> String {
        "\(voice.id.uuidString)|\(voice.engineVoiceRef)|\(spoken)"
    }

    /// 合成铃声到 fileName。full：目标 → 系统声音 → 默认铃声；targetOnly：只试目标，失败返回 nil；
    /// fallbackOnly：跳过目标，系统声音 → 默认铃声。
    func render(_ cfg: AlarmConfig, spoken: String, into fileName: String, deadline: Deadline, mode: RenderMode) async -> RenderResult? {
        if cfg.isRecording {
            guard let rec = cfg.recordingFile, store.recordingExists(rec) else {
                if mode == .targetOnly { return nil }
                return RenderResult(fileName: nil, renderKey: nil, fallback: true, outcome: .defaultRingtone, recordingMissing: true)
            }
            do {
                try await finalize(store.recordingURL(rec), into: fileName)
                return RenderResult(fileName: fileName, renderKey: "rec|\(rec)", fallback: false, outcome: .target)
            } catch {
                log.add(.finalizeFailed, error: error)
                if mode == .targetOnly { return nil }
                return RenderResult(fileName: nil, renderKey: nil, fallback: true, outcome: .defaultRingtone)
            }
        }

        let target = targetVoice(cfg)
        var cannotSpeak = false
        if mode != .fallbackOnly, let target, target.isReady, let engine = engines.engine(for: target.engineKindRaw),
           ContinuousClock.now < deadline.targetEngineUntil {
            switch await synthesize(engine, text: spoken, voice: target, into: fileName, until: deadline.targetEngineUntil) {
            case .ok:
                return RenderResult(fileName: fileName, renderKey: Self.renderKey(target, spoken: spoken), fallback: false, outcome: .target)
            case .failed(let unspeakable):
                cannotSpeak = unspeakable
            }
        }
        if mode == .targetOnly { return nil }

        if let system = catalog.bestSystemVoice(context: context), let engine = engines.system,
           ContinuousClock.now < deadline.systemVoiceUntil,
           await synthesize(engine, text: spoken, voice: system, into: fileName, until: deadline.systemVoiceUntil) == .ok {
            log.add(.usedSystemVoice)
            let same = system.id == target?.id
            return RenderResult(fileName: fileName, renderKey: Self.renderKey(system, spoken: spoken),
                                fallback: !same, outcome: same ? .target : .systemVoice, cannotSpeak: cannotSpeak)
        }
        log.add(.usedDefaultRingtone)
        return RenderResult(fileName: nil, renderKey: nil, fallback: true, outcome: .defaultRingtone, cannotSpeak: cannotSpeak)
    }

    /// 从一行 Voice 造合成请求：保存、对账、试听都经过这里（4.1、7.7）。
    /// 同意的第二道检查（第一道在界面）：克隆类声音没有 consentAt 就抛错。写死这两种，不做成可配置的。
    func makeRequest(_ voice: Voice, text: String) throws -> SynthesisRequest {
        if Self.cloneKinds.contains(voice.engineKindRaw), voice.consentAt == nil { throw AlarmServiceError.noConsent }
        return SynthesisRequest(text: text, voiceRef: voice.engineVoiceRef)
    }

    static let cloneKinds: Set<String> = [ZipVoiceEngine.kind, "cloudClone"]

    enum SynthResult: Equatable { case ok, failed(cannotSpeak: Bool) }

    /// 引擎和定时器赛跑；成功就规整进 Library/Sounds。失败时带上「是不是整句念不了」。
    private func synthesize(_ engine: VoiceEngine, text: String, voice: Voice, into fileName: String,
                            until: ContinuousClock.Instant) async -> SynthResult {
        let started = ContinuousClock.now
        let request: SynthesisRequest
        do { request = try makeRequest(voice, text: text) } catch {
            log.add(.synthFailed, engine: engine.kindRaw, error: error)
            return .failed(cannotSpeak: false)
        }
        let raw: RawAudio
        switch await Self.race(until: until, { try await engine.synthesize(request) }) {
        case .audio(let audio):
            raw = audio
        case .timedOut:
            log.add(.synthTimeout, engine: engine.kindRaw, ms: Self.ms(since: started))
            return .failed(cannotSpeak: false)
        case .failed(let error):
            let unspeakable = (error as? ZipVoiceEngine.Failure) == .cannotSpeak
            log.add(unspeakable ? .cannotSpeak : .synthFailed, engine: engine.kindRaw, ms: Self.ms(since: started), error: error)
            return .failed(cannotSpeak: unspeakable)
        }
        defer { try? FileManager.default.removeItem(at: raw.fileURL) }
        do {
            try await finalize(raw.fileURL, into: fileName)
            return .ok
        } catch {
            log.add(.finalizeFailed, engine: engine.kindRaw, error: error)
            return .failed(cannotSpeak: false)
        }
    }

    private func finalize(_ input: URL, into fileName: String) async throws {
        let dir = store.soundsDir
        try await Task.detached {
            try AudioFinalizer.finalize(input: input, soundsDir: dir, fileName: fileName)
        }.value
    }

    typealias RaceOutcome = RaceBox.Outcome

    /// 合成跑在非结构化任务里，和定时器赛跑，谁先到用谁；定时器先到就取消它，**不等它结束**。
    /// 迟到的结果由 RaceBox 删掉，不会落地。
    static func race(until: ContinuousClock.Instant, _ synthesize: @escaping () async throws -> RawAudio) async -> RaceOutcome {
        let box = RaceBox()
        let work = Task {
            do { box.finish(.audio(try await synthesize())) }
            catch { box.finish(.failed(error)) }
        }
        let timer = Task {
            try? await Task.sleep(until: until, clock: .continuous)
            box.finish(.timedOut)
        }
        let result = await box.wait()
        timer.cancel()
        if case .timedOut = result { work.cancel() }
        return result
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = ContinuousClock.now - start
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }

    // MARK: - 待回收（3.2）

    enum RetireResult { case done, kept, listFailed }

    /// 处理一行待回收的固定步骤。
    @discardableResult
    func processRetired(_ row: RetiredResource, userInitiated: Bool) -> RetireResult {
        // 0. 没权限时读到的列表不可信
        guard gateway.authorization == .authorized else { return .kept }

        // 1. 系统闹钟：重新查询；正在响的只在用户亲手删除时先停；cancel 无论抛不抛错都再查一次
        if let sid = row.systemAlarmID {
            guard var list = try? gateway.alarms() else { return .listFailed }
            if let alarm = list.first(where: { $0.id == sid }) {
                if alarm.isAlerting {
                    guard userInitiated else {
                        log.add(.retiredKept, system: sid)
                        return .kept
                    }
                    do { try gateway.stop(id: sid) } catch { log.add(.stopFailed, system: sid, error: error) }
                    guard let again = try? gateway.alarms() else { return .listFailed }
                    list = again
                }
                if list.contains(where: { $0.id == sid }) {
                    do { try gateway.cancel(id: sid) } catch { log.add(.cancelFailed, system: sid, error: error) }
                    guard let again = try? gateway.alarms() else { return .listFailed }
                    if again.contains(where: { $0.id == sid }) {
                        log.add(.retiredKept, system: sid)
                        return .kept
                    }
                }
            }
            row.systemAlarmID = nil
        }

        // 2. 确认系统闹钟不在之后才删文件；仍被引用的文件不删，本行保留
        var keep = false
        guard let items = try? fetchItemsOrThrow() else { return .kept }   // 读库失败：不删任何文件
        if let f = row.soundFileName {
            if items.contains(where: { $0.soundFileName == f }) {
                keep = true
            } else {
                do { try store.removeIfPresent(store.soundURL(f)); row.soundFileName = nil }
                catch { keep = true; log.add(.fileDeleteFailed, error: error) }
            }
        }
        if let m = row.recordingFile {
            if items.contains(where: { $0.recordingFile == m }) {
                keep = true
            } else {
                do { try store.removeIfPresent(store.recordingURL(m)); row.recordingFile = nil }
                catch { keep = true; log.add(.fileDeleteFailed, error: error) }
            }
        }
        if keep {
            try? commit()
            return .kept
        }

        // 3. 都处理完：删本行
        context.delete(row)
        do { try commit() } catch { return .kept }
        log.add(.retiredDone)
        return .done
    }

    func refreshRetiredCount() {
        status.retiredPendingCount = allRetired().filter { $0.systemAlarmID != nil }.count
    }

    // MARK: - 对账（4.5）

    private enum ItemChange { case none, rescheduled, timeZoneMoved, other }

    private func reconcileOnce() async {
        reconcileRounds += 1
        let auth = gateway.authorization
        status.authorization = auth
        guard auth == .authorized else {
            log.add(.reconcileAborted, count: 0)
            return                                          // 未授权：只显示提示，不改任何状态
        }
        log.add(.reconcileStart)
        var rescheduled = 0
        var moved = 0
        do {
            // 第 1 步：逐条处理待回收，每条单独进出闸门
            for rid in allRetired().map(\.id) {
                let result: RetireResult = try await gate.run {
                    guard let row = self.allRetired().first(where: { $0.id == rid }) else { return .done }
                    return self.processRetired(row, userInitiated: false)
                }
                if result == .listFailed { throw AlarmServiceError.listUnavailable }
            }

            // 第 2 步：逐个闹钟，按目标声音的引擎种类分组排好（同一种引擎挨在一起，少换端侧模型）
            for id in itemIDsGroupedByEngine() {
                do {
                    let change = try await gate.run { try await self.reconcileItem(id) }
                    if change == .rescheduled { rescheduled += 1 }
                    if change == .timeZoneMoved { moved += 1 }
                } catch AlarmServiceError.listUnavailable {
                    throw AlarmServiceError.listUnavailable
                } catch {
                    log.add(.reconcileItemFailed, alarm: id, error: error)    // 单个闹钟出错不影响其他闹钟
                }
            }

            // 第 3 步：未知预约只报告，不取消
            let list: [SystemAlarm]
            do { list = try gateway.alarms() } catch { throw AlarmServiceError.listUnavailable }
            if let items = try? fetchItemsOrThrow(), let rows = try? fetchRetiredOrThrow() {
                let known = Set(items.compactMap(\.systemAlarmID) + rows.compactMap(\.systemAlarmID))
                status.unknownAlarmIDs = list.map(\.id).filter { !known.contains($0) }
                if !status.unknownAlarmIDs.isEmpty { log.add(.unknownAlarms, count: status.unknownAlarmIDs.count) }
            }   // 读库失败：沿用上次的统计，不把所有预约都当成未知

            // 第 4 步：删除 30 天前结束的记录（母带进待回收）
            await purgeOldEnded()

            refreshRetiredCount()
            status.lastProblem = nil
            if moved > 0 {
                status.banner = "时区变了，已按当地时间重新排好 \(moved) 个闹钟"
            } else if rescheduled > 0 {
                status.banner = "之前没排上的 \(rescheduled) 个闹钟已经排好"
            }
            log.add(.reconcileEnd, count: rescheduled + moved)
        } catch {
            // 走到这里的只有 listUnavailable
            status.lastProblem = "读不到系统闹钟列表，这次没有检查闹钟"
            log.add(.reconcileAborted, error: error)
        }
    }

    /// 没结束的闹钟 id，按目标声音的引擎种类稳定排序（原声单独一组）。组内保持创建顺序。
    func itemIDsGroupedByEngine() -> [UUID] {
        let live = allItems().filter { $0.status != .ended }
        let keyed = live.enumerated().map { index, item -> (String, Int, UUID) in
            let cfg = AlarmConfig(item: item)
            let group = cfg.isRecording ? "rec" : (targetVoice(cfg)?.engineKindRaw ?? "")
            return (group, index, item.id)
        }
        return keyed.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    private func reconcileItem(_ id: UUID) async throws -> ItemChange {
        guard let item = fetchItem(id), item.status != .ended else { return .none }
        let now = now()
        let cfg = AlarmConfig(item: item)
        let d = oneShotDate(cfg, timerStartedAt: item.timerStartedAt)

        // 关着的：只有 once 且钟面时刻已过 → 归档为已过期
        if !item.isEnabled {
            if item.kind == .once, let d, d <= now {
                try finish(item, .expired)
                return .other
            }
            return .none
        }

        let s = try systemAlarm(item.systemAlarmID)
        if s?.isAlerting == true { return .none }

        // 时区改回来了：按当前时区算出的时刻又等于原预约，keepsOldTime 不再成立
        if item.issue == .keepsOldTime, item.kind == .once, d == item.scheduledFireDate {
            item.issue = nil
            try commit()
        }

        if item.isOneShot, let d {
            if item.status == .active, s == nil, let fired = item.scheduledFireDate, fired <= now {
                try finish(item, .fired)
                return .other
            }
            if s == nil, d <= now {
                try finish(item, .expired)
                return .other
            }
            if s != nil, let fired = item.scheduledFireDate, fired <= now {
                log.add(.firedButStillListed, alarm: item.id)
                return .none
            }
            if item.kind == .once, s != nil, d != item.scheduledFireDate, d <= now {
                if item.issue != .keepsOldTime {
                    item.issue = .keepsOldTime
                    try commit()
                    log.add(.keepsOldTime, alarm: item.id)
                }
                return .none
            }
        }

        if item.status == .pending || s == nil {
            // 缺的补，立刻做，不受维护窗口限制
            do {
                try await ensureScheduled(item, deadline: .maintenance())
                return .rescheduled
            } catch AlarmServiceError.notAuthorized {
                return .none
            } catch {
                if fetchItem(id) != nil, item.issue != .notScheduled {
                    item.issue = .notScheduled
                    try? commit()
                }
                return .none
            }
        }

        // active 且系统里在
        do {
            if item.kind == .once, let d, d != item.scheduledFireDate, d > now {
                // 时区纠正，不看 10 分钟窗口，只受 30 秒复查约束
                let result = try await replace(item, to: cfg, newRecording: nil, deadline: .maintenance(), auto: true)
                if case .replaced = result {
                    log.add(.timeZoneReschedule, alarm: item.id)
                    return .timeZoneMoved
                }
                return .none
            }
            if let next = nextFire(of: item), next.timeIntervalSince(now) < 600 { return .none }
            let phrase = cfg.phrase(globalNickname: profile.nickname)
            let stale = !store.soundExists(item.soundFileName) || item.renderKey != expectedRenderKey(cfg, spoken: phrase.spoken)
            if stale || item.voiceFallback {
                let result = try await replace(item, to: cfg, newRecording: nil, deadline: .maintenance(), auto: true)
                if case .replaced = result { log.add(.voiceRefreshed, alarm: item.id) }
                return .other
            }
        } catch AlarmServiceError.listUnavailable {
            throw AlarmServiceError.listUnavailable
        } catch {
            log.add(.replaceFailed, alarm: item.id, error: error)
        }
        return .none
    }

    /// 一次性的结束（3.5）：once 归档（同一次保存里清空铃声和预约字段），timer 直接删除；铃声进待回收。
    private func finish(_ item: AlarmItem, _ reason: EndReason) throws {
        let r = RetiredResource(systemAlarmID: item.systemAlarmID, soundFileName: item.soundFileName, createdAt: now())
        let id = item.id
        let isTimer = item.kind == .timer
        if isTimer {
            context.delete(item)
        } else {
            item.status = .ended
            item.endReasonRaw = reason.rawValue
            item.soundFileName = nil
            item.renderKey = nil
            item.systemAlarmID = nil
            item.issue = nil
        }
        if !r.isEmpty { context.insert(r) }
        try commit()
        log.add(isTimer ? .timerEnded : (reason == .fired ? .archivedFired : .archivedExpired), alarm: id)
        if !r.isEmpty { processRetired(r, userInitiated: false) }
    }

    private func purgeOldEnded() async {
        let cutoff = now().addingTimeInterval(-30 * 24 * 3600)
        let old = allItems().filter { item in
            guard item.status == .ended else { return false }
            let ref = item.scheduledFireDate ?? oneShotDate(AlarmConfig(item: item), timerStartedAt: nil)
            return (ref ?? item.createdAt) < cutoff
        }.map(\.id)
        for id in old {
            try? await gate.run {
                guard let item = self.fetchItem(id) else { return }
                let r = RetiredResource(systemAlarmID: nil, recordingFile: item.recordingFile, createdAt: self.now())
                self.context.delete(item)
                if !r.isEmpty { self.context.insert(r) }
                try self.commit()
                self.log.add(.purgedEnded, alarm: id)
                if !r.isEmpty { self.processRetired(r, userInitiated: false) }
            }
        }
    }
}

/// 赛跑的裁判：第一个到的结果算数，只 resume 一次；输掉的合成结果直接删掉。
final class RaceBox: @unchecked Sendable {
    enum Outcome { case audio(RawAudio), failed(Error), timedOut }
    private let lock = NSLock()
    private var outcome: Outcome?
    private var cont: CheckedContinuation<Outcome, Never>?

    func finish(_ o: Outcome) {
        lock.lock()
        guard outcome == nil else {
            lock.unlock()
            if case .audio(let late) = o { try? FileManager.default.removeItem(at: late.fileURL) }   // 迟到的不落地
            return
        }
        outcome = o
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: o)
    }

    func wait() async -> Outcome {
        await withCheckedContinuation { c in
            lock.lock()
            if let o = outcome {
                lock.unlock()
                c.resume(returning: o)
            } else {
                cont = c
                lock.unlock()
            }
        }
    }
}
