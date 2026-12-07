import Foundation
import Testing
import UIKit
import AVFoundation
@testable import AguClock

// MARK: - 假的语音识别

/// 假 SpeechToText：测试手动推事件；stop() 按 stopResult 返回，没设时一直等到 cancel()。
@MainActor
final class FakeSpeech: SpeechToText {
    private var continuation: AsyncThrowingStream<SpeechEvent, Error>.Continuation?
    private var waiter: CheckedContinuation<String, Error>?
    /// nil = stop() 一直等（模拟最终结果迟迟不来）
    var stopResult: Result<String, Error>?
    /// 开始时立刻发 started
    var startsImmediately = true
    /// false = cancel() 之后事件流迟迟不结束（看会话是否等它）
    var cancelFinishesStream = true
    private(set) var stopCalls = 0
    private(set) var cancelCalls = 0

    func start() -> AsyncThrowingStream<SpeechEvent, Error> {
        let (stream, c) = AsyncThrowingStream<SpeechEvent, Error>.makeStream()
        continuation = c
        if startsImmediately { c.yield(.started) }
        return stream
    }

    func stop() async throws -> String {
        stopCalls += 1
        if let stopResult {
            finishStream(stopResult)
            return try stopResult.get()
        }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func cancel() {
        cancelCalls += 1
        let e = SpeechFailure.cancelled
        waiter?.resume(throwing: e)
        waiter = nil
        if cancelFinishesStream { finishStream(.failure(e)) }
    }

    /// 识别器提前给了最终结果：流正常结束，之后 stop() 直接返回它
    func finishWithFinal(_ text: String) {
        stopResult = .success(text)
        finishStream(.success(text))
    }

    /// 测试最后把迟迟不结束的流收掉
    func endStream() { finishStream(.success("")) }

    func send(_ e: SpeechEvent) { continuation?.yield(e) }
    func fail(_ error: Error) { finishStream(.failure(error)) }

    private func finishStream(_ r: Result<String, Error>) {
        switch r {
        case .success: continuation?.finish()
        case .failure(let e): continuation?.finish(throwing: e)
        }
        continuation = nil
    }
}

@MainActor
final class FakeSpeechAccess: SpeechAccess {
    var authorization: SpeechAuth
    var answer: SpeechAuth = .authorized
    var guidance: String?
    private(set) var requests = 0
    private(set) var made: [FakeSpeech] = []
    var configure: (FakeSpeech) -> Void = { _ in }

    init(_ authorization: SpeechAuth = .authorized) { self.authorization = authorization }

    func requestAuthorization() async -> SpeechAuth {
        requests += 1
        authorization = answer
        return answer
    }

    func unavailableGuidance() -> String? { guidance }
    private(set) var prewarms = 0
    func prewarm() { prewarms += 1 }

    func makeSpeechToText() -> SpeechToText {
        let s = FakeSpeech()
        configure(s)
        made.append(s)
        return s
    }
}

/// 识别器的错误长这样（NSError + 码）
func recognizerError(_ code: Int) -> NSError { NSError(domain: "kAFAssistantErrorDomain", code: code) }

/// 轮询等条件成立（会话里的收尾都是异步的）
@MainActor
func waitUntil(_ timeout: Duration = .seconds(2), _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

/// 让主 actor 上排队的任务（事件流的消费）跑一轮
@MainActor
func settleMainActor() async {
    for _ in 0..<5 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(20))
}

// MARK: - 状态机

@MainActor @Suite(.serialized)
struct ListeningSessionTests {
    let mic = FakeMic(.granted)
    let access = FakeSpeechAccess()
    let session: ListeningSession

    init() {
        session = ListeningSession(mic: mic, access: access)
        session.finalWait = .milliseconds(150)
        session.teardownWait = .milliseconds(200)
        // 默认每次读时钟都过了 1 秒（按住时长够）
        var t = Date(timeIntervalSince1970: 1_000_000)
        session.now = { t = t.addingTimeInterval(1); return t }
    }

    private var speech: FakeSpeech { access.made.last! }

    /// 按下并等引擎跑起来
    private func pressAndListen() async {
        session.press()
        await waitUntil { session.phase == .listening }
    }

    private func waitIdle() async { await waitUntil { session.phase == .idle } }

    @Test("松手后出最终结果")
    func finalResult() async {
        await pressAndListen()
        speech.send(.text("明早7点"))
        await settleMainActor()
        speech.stopResult = .success("明早7点叫我健身")
        session.release(confirm: true)
        #expect(session.phase == .finishing)
        #expect(session.statusText == "正在识别…")
        await waitIdle()
        #expect(session.outcome == .heard("明早7点叫我健身"))
    }

    @Test("等 1.5 秒（这里调短）没等到最终结果：用最后一次中间结果，并取消识别")
    func timeoutUsesPartial() async {
        await pressAndListen()
        speech.send(.text("明早7点叫"))
        speech.send(.text("明早7点叫我健身"))
        await settleMainActor()
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .heard("明早7点叫我健身"))
        #expect(speech.cancelCalls == 1)
    }

    @Test("松手后来了错误，但之前有中间结果：仍出卡片")
    func errorAfterReleaseWithPartial() async {
        await pressAndListen()
        speech.send(.text("提醒我喝水"))
        await settleMainActor()
        speech.stopResult = .failure(recognizerError(1101))
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .heard("提醒我喝水"))
    }

    @Test("最终结果是空的，但之前有中间结果：用中间结果")
    func emptyFinalUsesPartial() async {
        await pressAndListen()
        speech.send(.text("提醒我喝水"))
        await settleMainActor()
        speech.stopResult = .success("")
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .heard("提醒我喝水"))
    }

    @Test("松手后流出错且没有任何结果：1110 算没听清，其他错误显示原因")
    func errorAfterReleaseWithoutResult() async {
        await pressAndListen()
        speech.stopResult = .failure(recognizerError(1110))
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .noSpeech)

        await pressAndListen()
        speech.stopResult = .failure(recognizerError(1101))
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .failed(ListeningSession.message(.recognizer(code: 1101))))
    }

    @Test("空结果算没听清：去掉空白和标点后为空")
    func blankIsNoSpeech() async {
        await pressAndListen()
        speech.send(.text(" ，。 "))
        await settleMainActor()
        speech.stopResult = .success("  。")
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .noSpeech)
    }

    @Test("自己取消引起的 301 被吞掉；系统发来的 301 算没听清")
    func cancelled301() async {
        await pressAndListen()
        session.release(confirm: false)                  // 自己取消：假识别器以 cancelled 结束
        await waitIdle()
        #expect(session.outcome == nil)

        await pressAndListen()
        speech.stopResult = .failure(NSError(domain: "kLSRErrorDomain", code: 301))
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .noSpeech)
    }

    @Test("按住不足 0.3 秒：当作误触，提示按住说话，不出卡片")
    func tooShort() async {
        var t = Date(timeIntervalSince1970: 0)
        session.now = { t }
        await pressAndListen()
        t = t.addingTimeInterval(0.2)
        session.release(confirm: true)
        await waitIdle()
        #expect(session.outcome == .tooShort)
        #expect(speech.cancelCalls == 1)
        #expect(speech.stopCalls == 0)
    }

    @Test("上滑进入取消态，松手 → 取消，什么都不发生；滑回来恢复")
    func slideToCancel() async {
        await pressAndListen()
        speech.send(.text("明早7点"))
        await settleMainActor()
        session.apply(.move(inCancelZone: true))
        #expect(session.inCancelZone)
        #expect(session.statusText == "松开取消")
        session.apply(.move(inCancelZone: false))
        #expect(!session.inCancelZone)
        session.apply(.move(inCancelZone: true))
        session.apply(.release(confirm: false))
        await waitIdle()
        #expect(session.outcome == nil)
        #expect(speech.cancelCalls == 1)
        #expect(speech.stopCalls == 0)
    }

    @Test("手势被系统取消：丢弃，什么都不发生")
    func gestureCancelled() async {
        await pressAndListen()
        speech.send(.text("明早7点"))
        await settleMainActor()
        session.apply(.cancel)
        await waitIdle()
        #expect(session.outcome == nil)
        #expect(speech.cancelCalls == 1)
    }

    @Test("离开前台（收到 willResignActive）：取消")
    func resignActive() async {
        await pressAndListen()
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        await waitIdle()
        #expect(session.outcome == nil)
        #expect(speech.cancelCalls == 1)
    }

    @Test("松手前流出错：有过非空中间结果就出卡片，没有就按错误给提示；引擎配置变化（interrupted）按取消处理")
    func errorBeforeRelease() async {
        await pressAndListen()
        speech.send(.text("明早"))
        await settleMainActor()
        speech.fail(SpeechFailure.audioUnavailable)
        await waitIdle()
        #expect(session.outcome == .heard("明早"))

        await pressAndListen()
        speech.fail(SpeechFailure.audioUnavailable)
        await waitIdle()
        #expect(session.outcome == .failed(ListeningSession.message(.audioUnavailable)))

        await pressAndListen()
        speech.fail(recognizerError(1110))
        await waitIdle()
        #expect(session.outcome == .noSpeech)

        await pressAndListen()
        speech.fail(SpeechFailure.interrupted)
        await waitIdle()
        #expect(session.outcome == nil)
        // 作废之后的松手不起作用
        session.release(confirm: true)
        #expect(speech.stopCalls == 0)
    }

    @Test("收尾期间再按被拒（识别器会报 1100）")
    func pressDuringFinishingRejected() async {
        await pressAndListen()
        session.release(confirm: true)      // stop() 一直等
        #expect(session.phase == .finishing)
        #expect(!session.acceptsPress)
        session.press()
        #expect(access.made.count == 1)
        await waitIdle()
        session.press()
        #expect(access.made.count == 2)
    }

    @Test("按满 30 秒（这里调短）自动按松手处理")
    func holdLimit() async {
        session.maxHold = .milliseconds(100)
        await pressAndListen()
        speech.send(.text("提醒我喝水"))
        await settleMainActor()
        speech.stopResult = .success("提醒我喝水")
        await waitIdle()
        #expect(speech.stopCalls == 1)
        #expect(session.outcome == .heard("提醒我喝水"))
        // 手指后来真松开：不起作用
        session.release(confirm: true)
        #expect(speech.stopCalls == 1)
    }

    @Test("按住期间识别器提前给了最终结果：直接按松手处理出卡片")
    func finalWhileHolding() async {
        await pressAndListen()
        speech.send(.text("明早7点叫我"))
        await settleMainActor()
        speech.finishWithFinal("明早7点叫我健身")
        await waitIdle()
        #expect(speech.stopCalls == 1)
        #expect(session.outcome == .heard("明早7点叫我健身"))
        session.release(confirm: true)                   // 手指后来才松开：不起作用
        #expect(speech.stopCalls == 1)
    }

    @Test("引擎还没跑起来（starting）时取消：丢弃")
    func cancelWhileStarting() async {
        access.configure = { $0.startsImmediately = false }
        session.press()
        #expect(session.phase == .starting)
        session.apply(.cancel)
        await waitIdle()
        #expect(speech.cancelCalls == 1)
        #expect(session.outcome == nil)
    }

    @Test("音频打断（interruptionNotification 开始）：取消；打断结束的通知不管")
    func audioInterruption() async {
        await pressAndListen()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        #expect(session.phase == .listening)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        await waitIdle()
        #expect(speech.cancelCalls == 1)
        #expect(session.outcome == nil)
    }

    @Test("按满上限时手指在取消区：按松手取消处理，什么都不发生")
    func holdLimitInCancelZone() async {
        session.maxHold = .milliseconds(100)
        await pressAndListen()
        speech.send(.text("提醒我喝水"))
        session.apply(.move(inCancelZone: true))
        await waitIdle()
        #expect(speech.stopCalls == 0)
        #expect(speech.cancelCalls == 1)
        #expect(session.outcome == nil)
    }

    @Test("收尾要等事件流真的结束才回空闲（最多 teardownWait）")
    func closeOutWaitsForStream() async {
        session.teardownWait = .seconds(5)
        access.configure = { $0.cancelFinishesStream = false }
        await pressAndListen()
        session.apply(.cancel)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(session.phase == .finishing)             // 流还没结束：仍在收尾，主按钮不可按
        speech.endStream()
        await waitIdle()
        #expect(session.phase == .idle)
    }

    @Test("首页出现和申请完权限时预热识别器")
    func prewarm() async {
        session.prewarm()
        #expect(access.prewarms == 1)
        let access2 = FakeSpeechAccess(.notDetermined)
        let s = ListeningSession(mic: FakeMic(.granted), access: access2)
        s.press()
        await waitUntil { s.phase == .idle }
        #expect(access2.prewarms == 1)
    }

    @Test("started 之前不显示「我在听」")
    func notListeningBeforeStarted() async {
        access.configure = { $0.startsImmediately = false }
        session.press()
        #expect(session.phase == .starting)
        #expect(session.statusText == "请稍等…")
        speech.send(.started)
        await waitUntil { session.phase == .listening }
        #expect(session.statusText == "我在听…")
    }

    @Test("首次按下只申请权限，不聆听；都允许后提示再按一次")
    func firstPressOnlyRequests() async {
        let mic = FakeMic(.undetermined)
        let access = FakeSpeechAccess(.notDetermined)
        let s = ListeningSession(mic: mic, access: access)
        s.press()
        #expect(s.phase == .requesting)
        await waitUntil { s.phase == .idle }
        #expect(mic.requests == 1 && access.requests == 1)
        #expect(access.made.isEmpty)
        #expect(s.outcome == .permissionsReady)
    }

    @Test("权限被拒或受限：说明原因，不聆听")
    func permissionDenied() async {
        let s1 = ListeningSession(mic: FakeMic(.denied), access: FakeSpeechAccess())
        s1.press()
        guard case .permissionDenied? = s1.outcome else { Issue.record("应该是权限被拒"); return }
        let access = FakeSpeechAccess(.restricted)
        let s2 = ListeningSession(mic: FakeMic(.granted), access: access)
        s2.press()
        guard case .permissionDenied? = s2.outcome else { Issue.record("应该是受限"); return }
        #expect(access.made.isEmpty)
    }

    @Test("识别不可用（含不支持端侧）：不聆听，给具体指引")
    func unavailable() async {
        access.guidance = SpeechGuidance.noOnDevice
        session.press()
        #expect(session.outcome == .unavailable(SpeechGuidance.noOnDevice))
        #expect(access.made.isEmpty)
        #expect(session.phase == .idle)
    }

    @Test("识别器的错误归类：1110 没听清、301 取消")
    func failureMapping() {
        #expect(SpeechFailure.from(recognizerError(1110)) == .noSpeech)
        #expect(SpeechFailure.from(NSError(domain: "kLSRErrorDomain", code: 301)) == .cancelled)
        #expect(SpeechFailure.from(recognizerError(1100)) == .recognizer(code: 1100))
        #expect(SpeechFailure.from(SpeechFailure.interrupted) == .interrupted)
    }
}

// MARK: - 手势到会话的映射

@Suite("手势到会话的映射")
struct HoldGestureMappingTests {
    @Test func mapping() {
        let t = HoldAction.cancelThreshold
        #expect(HoldAction.from(.began, dy: 0) == .press)
        #expect(HoldAction.from(.changed, dy: -10) == .move(inCancelZone: false))
        #expect(HoldAction.from(.changed, dy: -t - 1) == .move(inCancelZone: true))
        #expect(HoldAction.from(.ended, dy: -10) == .release(confirm: true))
        #expect(HoldAction.from(.ended, dy: 30) == .release(confirm: true))
        #expect(HoldAction.from(.ended, dy: -t - 1) == .release(confirm: false))
        #expect(HoldAction.from(.cancelled, dy: 0) == .cancel)
        #expect(HoldAction.from(.failed, dy: 0) == .cancel)
        #expect(HoldAction.from(.possible, dy: 0) == HoldAction.none)
    }
}
