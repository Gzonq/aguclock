import AVFoundation
import UIKit

/// 按住说的一次会话（5.1，B2 只做这一种）。状态：空闲 → 申请权限中 → 启动中 → 聆听中 → 收尾中 → 空闲。
enum ListeningPhase: Equatable { case idle, requesting, starting, listening, finishing }

/// 一次会话交给界面的结果（5.3 表格的后半段）。
enum ListeningOutcome: Equatable {
    case heard(String)              // 拿到一句话，交给解析器出卡片
    case noSpeech                   // 没听清
    case tooShort                   // 按住不足 0.3 秒：当作误触
    case failed(String)             // 流错误，带大白话原因
    case permissionsReady           // 这次按下只做了申请，都允许了
    case permissionDenied(String)   // 麦克风或语音识别被拒、受限
    case unavailable(String)        // 识别不可用的具体指引
}

/// 手势到会话的动作（不依赖 SwiftUI 的 onEnded，见 5.1「手势」）。
enum HoldAction: Equatable {
    case press
    case move(inCancelZone: Bool)
    case release(confirm: Bool)
    case cancel
    case none

    /// 手指上移超过这个距离（pt）进入取消态
    static let cancelThreshold: CGFloat = 80

    /// dy：相对按下点的竖直位移，向上为负
    static func from(_ state: UIGestureRecognizer.State, dy: CGFloat) -> HoldAction {
        let inCancelZone = dy < -cancelThreshold
        switch state {
        case .began: return .press
        case .changed: return .move(inCancelZone: inCancelZone)
        case .ended: return .release(confirm: !inCancelZone)
        case .cancelled, .failed: return .cancel
        default: return .none
        }
    }
}

@MainActor @Observable
final class ListeningSession {
    private(set) var phase: ListeningPhase = .idle
    /// 当前识别到的整句（纯文字，B2 不做高亮）
    private(set) var transcript = ""
    /// 平滑后的音量，0 到 1
    private(set) var level: Float = 0
    private(set) var inCancelZone = false
    /// 松手后在等最终结果（界面显示「正在识别…」）
    private(set) var awaitingResult = false
    /// 界面处理完置回 nil
    var outcome: ListeningOutcome?

    // 时间参数（单测调短）
    var finalWait: Duration = .milliseconds(1500)
    var maxHold: Duration = .seconds(30)
    var minHold: TimeInterval = 0.3
    var teardownWait: Duration = .seconds(1)
    var now: () -> Date = Date.init

    private let mic: MicAccess
    private let access: SpeechAccess
    private var speech: SpeechToText?
    /// 每次聆听加一；旧一轮迟到的事件和回调一律不认
    private var generation = 0
    private var pressedAt: Date?
    /// 最后一次非空的中间结果
    private var lastPartial = ""
    private var consumer: Task<Void, Never>?
    private var holdLimit: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(mic: MicAccess, access: SpeechAccess) {
        self.mic = mic
        self.access = access
    }

    static func live() -> ListeningSession {
        ListeningSession(mic: LiveMicAccess(), access: LiveSpeechAccess())
    }

    /// 提前碰一下识别器：刚创建时 supportsOnDeviceRecognition 可能还没准备好（V11），别等到按下才建
    func prewarm() { access.prewarm() }

    /// 聆听层顶部的状态文字。引擎真的跑起来（started）之前不说「我在听」
    var statusText: String? {
        switch phase {
        case .starting: return "请稍等…"
        case .listening: return inCancelZone ? "松开取消" : "我在听…"
        case .finishing: return awaitingResult ? "正在识别…" : nil
        default: return nil
        }
    }

    /// 聆听层要不要显示
    var showsOverlay: Bool { phase == .starting || phase == .listening || awaitingResult }

    /// 主按钮能不能按：上一轮没收尾完之前不行（否则识别器报 1100）
    var acceptsPress: Bool { phase == .idle }

    func apply(_ action: HoldAction) {
        switch action {
        case .press: press()
        case .move(let zone): move(inCancelZone: zone)
        case .release(let confirm): release(confirm: confirm)
        case .cancel: cancel()
        case .none: break
        }
    }

    // MARK: - 动作

    func press() {
        guard phase == .idle else { return }
        outcome = nil
        // 两个权限里有任何一个还没问过：这一次只做申请，不聆听
        if mic.permission == .undetermined || access.authorization == .notDetermined {
            phase = .requesting
            Task { await requestPermissions() }
            return
        }
        if let reason = deniedReason() { outcome = .permissionDenied(reason); return }
        if let guidance = access.unavailableGuidance() { outcome = .unavailable(guidance); return }
        begin()
    }

    func move(inCancelZone zone: Bool) {
        guard phase == .starting || phase == .listening else { return }
        inCancelZone = zone
    }

    func release(confirm: Bool) {
        guard phase == .starting || phase == .listening else { return }
        guard confirm else { discard(); return }
        if let pressedAt, now().timeIntervalSince(pressedAt) < minHold {
            discard()
            outcome = .tooShort
            return
        }
        finish()
    }

    /// 手势被系统取消或失败、离开前台、音频打断：丢弃这次聆听，什么都不发生。
    /// 只管按住期间；松手后的收尾自己会在 1.5 秒内结束
    func cancel() {
        guard phase == .starting || phase == .listening else { return }
        discard()
    }

    // MARK: - 内部

    private func requestPermissions() async {
        if mic.permission == .undetermined { _ = await mic.request() }
        if access.authorization == .notDetermined { _ = await access.requestAuthorization() }
        access.prewarm()
        phase = .idle
        outcome = deniedReason().map(ListeningOutcome.permissionDenied) ?? .permissionsReady
    }

    private func deniedReason() -> String? {
        if mic.permission == .denied { return "麦克风权限没开，听不到你说话。" }
        switch access.authorization {
        case .denied: return "语音识别权限没开，没法把你说的话转成文字。"
        case .restricted: return "语音识别被限制了（可能是「屏幕使用时间」里关掉了）。"
        default: return nil
        }
    }

    private func begin() {
        generation += 1
        let gen = generation
        phase = .starting
        transcript = ""
        level = 0
        inCancelZone = false
        awaitingResult = false
        lastPartial = ""
        pressedAt = now()
        let speech = access.makeSpeechToText()
        self.speech = speech
        let stream = speech.start()
        observeSystemEvents()
        consumer = Task { [weak self] in
            do {
                for try await event in stream { self?.handle(event, gen) }
                self?.streamEnded(gen, error: nil)
            } catch {
                self?.streamEnded(gen, error: error)
            }
        }
        holdLimit = Task { [weak self, maxHold] in
            try? await Task.sleep(for: maxHold)
            guard !Task.isCancelled, let self, gen == self.generation else { return }
            // 硬上限：按满就按松手处理
            self.release(confirm: !self.inCancelZone)
        }
    }

    private func handle(_ event: SpeechEvent, _ gen: Int) {
        guard gen == generation, phase != .idle else { return }
        switch event {
        case .started:
            if phase == .starting { phase = .listening }
        case .text(let s):
            transcript = s
            if !Self.isBlank(s) { lastPartial = s }
        case .level(let v):
            level = level * 0.6 + v * 0.4     // 真实音量加平滑
        }
    }

    /// 按住期间事件流结束。正常结束（识别器提前给了最终结果）→ 按松手处理，和 30 秒上限同路；
    /// 以错误结束 → 引擎配置变化（插拔耳机）按取消处理，其他错误和松手后同一套判定（有过非空中间结果就出卡片）
    private func streamEnded(_ gen: Int, error: Error?) {
        guard gen == generation, phase == .starting || phase == .listening else { return }
        if inCancelZone { discard(); return }          // 手指在上滑取消区：和 30 秒上限同口径，作废
        guard let error else { finish(); return }
        if SpeechFailure.from(error) == .interrupted { discard(); return }
        let result = verdict(final: nil, error: error)
        discard()
        outcome = result
    }

    /// 松手：进入收尾，最多等 finalWait 拿最终结果
    private func finish() {
        guard let speech else { return }
        let gen = generation
        phase = .finishing
        awaitingResult = true
        inCancelZone = false
        holdLimit?.cancel()
        let timeout = Task { [weak self, finalWait] in
            try? await Task.sleep(for: finalWait)
            guard !Task.isCancelled else { return }
            self?.settle(gen, final: nil, error: nil, timedOut: true)
        }
        Task { [weak self] in
            do {
                let text = try await speech.stop()
                timeout.cancel()
                self?.settle(gen, final: text, error: nil, timedOut: false)
            } catch {
                timeout.cancel()
                self?.settle(gen, final: nil, error: error, timedOut: false)
            }
        }
    }

    /// 松手后的判定（5.1）：最终结果非空用它；否则只要出现过非空的中间结果就用它出卡片，
    /// 不管之后是空结果、任何错误还是超时；都没有 → 没听清。自己取消引起的 301 吞掉
    private func settle(_ gen: Int, final: String?, error: Error?, timedOut: Bool) {
        guard gen == generation, phase == .finishing, awaitingResult else { return }
        awaitingResult = false
        if timedOut { speech?.cancel() }
        outcome = verdict(final: final, error: error)
        closeOut(gen)
    }

    /// 判定：最终结果非空用它；否则有过非空中间结果用它；都没有 → 没听清（1110、空结果，以及系统发来的 301）。
    /// 我们自己取消引起的 301 到不了这里（取消时 awaitingResult 已置否、阶段已离开聆听）
    private func verdict(final: String?, error: Error?) -> ListeningOutcome? {
        if let final, !Self.isBlank(final) { return .heard(final) }
        if !lastPartial.isEmpty { return .heard(lastPartial) }
        guard let error else { return .noSpeech }
        switch SpeechFailure.from(error) {
        case .interrupted: return nil
        case .noSpeech, .cancelled: return .noSpeech
        case let f: return .failed(Self.message(f))
        }
    }

    /// 丢弃这一轮：停掉识别，进入收尾（等它真的收完再回空闲）
    private func discard() {
        holdLimit?.cancel()
        awaitingResult = false
        inCancelZone = false
        speech?.cancel()
        phase = .finishing
        closeOut(generation)
    }

    /// 等自家的事件流结束（最多 teardownWait）再回到空闲；这期间主按钮不可按。
    /// SFSpeechToText 在 end() 里同步收掉音频并结束流，所以这里只等流，不等识别任务的内部收尾回调；
    /// 真机若仍出现 1100（上一个请求还在进行），再改成等任务的收尾回调
    private func closeOut(_ gen: Int) {
        removeObservers()
        let consumer = self.consumer
        let wait = teardownWait
        Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await consumer?.value }
                group.addTask {
                    try? await Task.sleep(for: wait)
                    consumer?.cancel()
                }
                await group.next()
                group.cancelAll()
            }
            guard let self, gen == self.generation, self.phase == .finishing else { return }
            self.phase = .idle
            self.speech = nil
            self.consumer = nil
        }
    }

    /// 离开前台、音频打断（来电、闹钟响）→ 取消。引擎配置变化由 SFSpeechToText 盯着自己的引擎，以 interrupted 结束流
    private func observeSystemEvents() {
        removeObservers()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.cancel() } }
        })
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// 去掉空白和标点后是空的
    static func isBlank(_ s: String) -> Bool {
        !s.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.punctuationCharacters.contains($0) }
    }

    static func message(_ failure: SpeechFailure) -> String {
        switch failure {
        case .audioUnavailable: return "麦克风没能启动（可能正被别的 App 占用），请再试一次。"
        case .recognizer(let code): return "识别出了点问题（错误 \(code)），请再说一次。"
        default: return "这次没听成，请再说一次。"
        }
    }
}
