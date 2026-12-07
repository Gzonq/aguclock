import AVFoundation
import Speech

/// 语音转文字（5.1）。用协议隔开，以后可换成 SpeechAnalyzer 体系；单测用假的实现驱动 ListeningSession。
@MainActor
protocol SpeechToText: AnyObject {
    /// 开始聆听。出错时流以错误结束；识别正常结束（拿到最终结果）时流正常结束
    func start() -> AsyncThrowingStream<SpeechEvent, Error>
    /// 结束录音，返回最终文本
    func stop() async throws -> String
    /// 丢弃这次录音
    func cancel()
}

enum SpeechEvent: Equatable {
    case started                 // 引擎真的跑起来了，可以说话了
    case text(String)            // 当前识别到的整句（中间结果）
    case level(Float)            // 输入音量，0 到 1，给界面画音量条
}

/// 识别和音频链路的失败，归成会话需要区分的几类（5.1「松手后的判定」）。
enum SpeechFailure: Error, Equatable {
    case noSpeech            // 识别器报没检测到语音（错误码 1110）
    case cancelled           // 我们自己调 cancel() 引起的「请求被取消」（错误码 301），直接吞掉
    case interrupted         // 音频引擎配置变化（插拔耳机）：按取消处理
    case audioUnavailable    // 音频链路起不来（类别、激活、输入格式全 0、装 tap、启动引擎）
    case recognizer(code: Int)

    /// 识别器回调里的 NSError 归类。1110 在 kAFAssistantErrorDomain，301 在 kLSRErrorDomain，按码判断
    static func from(_ error: Error) -> SpeechFailure {
        if let f = error as? SpeechFailure { return f }
        let ns = error as NSError
        switch ns.code {
        case 1110: return .noSpeech
        case 301: return .cancelled
        default: return .recognizer(code: ns.code)
        }
    }
}

/// 语音识别权限的四种状态（和麦克风的 MicPermission 分开，因为多一个「受限」）。
enum SpeechAuth { case notDetermined, denied, restricted, authorized }

/// 语音识别的权限、可用性和识别器的创建。协议是为了单测能模拟各种情况。
@MainActor
protocol SpeechAccess {
    var authorization: SpeechAuth { get }
    func requestAuthorization() async -> SpeechAuth
    /// 不能聆听时给用户的具体指引（5.1「不可用时说什么」）；能聆听返回 nil
    func unavailableGuidance() -> String?
    func makeSpeechToText() -> SpeechToText
    /// 提前建好识别器（首页出现、申请完权限时调）
    func prewarm()
}

/// 不可用时的三条指引（5.1 的表）
enum SpeechGuidance {
    static let dictationOff = "请到 设置 → 通用 → 键盘 打开「启用听写」"
    static let assetsMissing = "请到 设置 → 通用 → 键盘 → 听写语言 里勾上「普通话」，连着 Wi-Fi 等它下载完"
    static let noOnDevice = "这台手机不支持离线识别中文，请用右上角的＋手动设"
}

@MainActor
final class LiveSpeechAccess: SpeechAccess {
    /// 识别器建一次反复用：刚创建时 supportsOnDeviceRecognition 可能还没准备好（V11）
    private lazy var recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))

    var authorization: SpeechAuth { Self.map(SFSpeechRecognizer.authorizationStatus()) }

    func requestAuthorization() async -> SpeechAuth {
        Self.map(await Self.askSystem())
    }

    func unavailableGuidance() -> String? {
        guard let recognizer else { return SpeechGuidance.noOnDevice }
        // 分不清是哪一种时把可能的都列出来
        if !recognizer.isAvailable { return SpeechGuidance.dictationOff + "\n" + SpeechGuidance.assetsMissing }
        if !recognizer.supportsOnDeviceRecognition {
            return SpeechGuidance.assetsMissing + "\n如果已经下载好了还是不行：" + SpeechGuidance.noOnDevice
        }
        return nil
    }

    func prewarm() { _ = recognizer }

    func makeSpeechToText() -> SpeechToText {
        // 只在 unavailableGuidance() == nil 之后调用，此时识别器一定存在
        SFSpeechToText(recognizer: recognizer!)
    }

    /// 回调式授权包成 async。回调可能不在主线程，所以放在 nonisolated 里建闭包
    nonisolated private static func askSystem() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
    }

    nonisolated static func map(_ s: SFSpeechRecognizerAuthorizationStatus) -> SpeechAuth {
        switch s {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        default: return .notDetermined
        }
    }
}

/// SFSpeechRecognizer 的实现：强制端侧，音频链路的启动和结束顺序写死（5.1）。每次聆听新建一个实例。
@MainActor
final class SFSpeechToText: SpeechToText {
    private let recognizer: SFSpeechRecognizer
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var continuation: AsyncThrowingStream<SpeechEvent, Error>.Continuation?
    private var stopWaiter: CheckedContinuation<String, Error>?
    private var latestText = ""
    /// 识别已经结束：最终文本或错误（只记第一次）
    private var ended: Result<String, Error>?
    private var configObserver: NSObjectProtocol?

    init(recognizer: SFSpeechRecognizer) {
        self.recognizer = recognizer
    }

    func start() -> AsyncThrowingStream<SpeechEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<SpeechEvent, Error>.makeStream()
        self.continuation = continuation
        do {
            try startAudio(continuation)
        } catch {
            task?.cancel()
            if engine == nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
            end(.failure(error is SpeechFailure ? error : SpeechFailure.audioUnavailable))
        }
        return stream
    }

    func stop() async throws -> String {
        teardownAudio()
        if let ended { return try ended.get() }
        return try await withCheckedThrowingContinuation { stopWaiter = $0 }
    }

    func cancel() {
        task?.cancel()
        end(.failure(SpeechFailure.cancelled))
    }

    // MARK: - 音频链路

    /// 启动顺序（5.1）：停试听 → 设类别 → 激活 → 新建引擎 → 校验输入格式 → 装 tap → 启动引擎 → 发 started
    private func startAudio(_ continuation: AsyncThrowingStream<SpeechEvent, Error>.Continuation) throws {
        NotificationCenter.default.post(name: .stopAllPreviews, object: nil)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)                                    // 不加蓝牙免提（HFP）选项
        try session.setAllowHapticsAndSystemSoundsDuringRecording(true)     // 否则录音期间震动出不来
        try session.setActive(true)

        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // 音频路由异常时会拿到全 0 的格式，装 tap 会直接崩
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechFailure.audioUnavailable }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        request.taskHint = .dictation
        request.requiresOnDeviceRecognition = true      // 强制端侧：说的话不离开手机
        self.request = request
        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] update in
            self?.receive(update)
        })

        try Self.installTap(on: input, format: format, request: SendableBox(request), continuation: continuation)
        engine.prepare()
        try engine.start()
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupt() }
        }
        continuation.yield(.started)          // 「可以说了」的震动和文案都等这一刻
    }

    /// 结束顺序（5.1）：拆 tap → 停引擎 → endAudio → 取消激活。重复调用无副作用
    private func teardownAudio() {
        guard let engine else { return }
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        request?.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        self.engine = nil
    }

    private func interrupt() {
        task?.cancel()
        end(.failure(SpeechFailure.interrupted))
    }

    private func receive(_ update: RecognitionUpdate) {
        guard ended == nil else { return }
        if let text = update.text {
            latestText = text
            continuation?.yield(.text(text))
        }
        if update.isFinal {
            end(.success(update.text ?? latestText))
        } else if let failure = update.failure {
            end(.failure(failure))
        }
    }

    /// 识别结束（只认第一次）：交出结果、结束事件流、收掉音频
    private func end(_ result: Result<String, Error>) {
        guard ended == nil else { return }
        ended = result
        teardownAudio()
        task = nil
        if let stopWaiter {
            self.stopWaiter = nil
            stopWaiter.resume(with: result)
        }
        switch result {
        case .success: continuation?.finish()
        case .failure(let e): continuation?.finish(throwing: e)
        }
        continuation = nil
    }

    // MARK: - 跑在别的线程上的部分（nonisolated 里建闭包，免得被推断成主 actor 隔离）

    private struct RecognitionUpdate: Sendable {
        var text: String?
        var isFinal: Bool
        var failure: SpeechFailure?
    }

    nonisolated private static func resultHandler(
        _ deliver: @escaping @MainActor (RecognitionUpdate) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let update = RecognitionUpdate(text: result?.bestTranscription.formattedString,
                                           isFinal: result?.isFinal ?? false,
                                           failure: error.map(SpeechFailure.from))
            Task { @MainActor in deliver(update) }
        }
    }

    nonisolated private static func installTap(on input: AVAudioInputNode, format: AVAudioFormat,
                                               request: SendableBox<SFSpeechAudioBufferRecognitionRequest>,
                                               continuation: AsyncThrowingStream<SpeechEvent, Error>.Continuation) throws {
        // 音量从同一个 tap 里算
        if #available(iOS 27.0, *) {
            try input.installAudioTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                let pcm = AVAudioPCMBuffer(copying: buffer)
                request.value.append(pcm)
                continuation.yield(.level(level(of: pcm)))
            }
        } else {
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.value.append(buffer)
                continuation.yield(.level(level(of: buffer)))
            }
        }
    }

    /// 一段音频的音量：第一个声道的均方根换成分贝，-50 dB 到 -10 dB 映射到 0 到 1
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = (sum / Float(n)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        return min(max((db + 50) / 40, 0), 1)
    }
}

/// 识别请求要在音频线程上 append；它本身是线程安全的（Apple 的示例就这么用），只是没标 Sendable
private struct SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension Notification.Name {
    /// 开始聆听前停掉正在播的任何试听（5.1 音频链路第 1 步）
    static let stopAllPreviews = Notification.Name("agu.stopAllPreviews")
}
