import AVFoundation
import Foundation

/// 端侧模型的一条串行队列和「当前加载着哪个模型」（7.7）。现在只有 ZipVoice 一个模型，
/// 端侧预设和「我的声音」都用它（第 7 版增补，预设也改成了 ZipVoice 克隆）。
/// 不叫 Runtime：`ZipVoiceRuntime` 是包住原生调用的接缝，是另一回事。
///
/// 规矩：
/// - **模型句柄只在 `queue` 这条全 App 唯一的串行队列上被碰**——加载、生成、释放都在上面做。不用 actor。
/// - 队列上轮到一个活时，它要的模型和当前加载的不是同一个 → **先把旧句柄置空（内存先放掉），再加载新的**。任何时刻内存里最多一个模型。
/// - 「空闲」按所有引擎合计：队列上没有任何活在跑、也没有在排的。
/// - 释放的时机只有三个：在后台且空闲（进后台时空闲就放，不空闲就等最后一个活跑完再放）、内存警告、调试页手动。
/// - 没有优先级，不抢占。
final class LocalModelQueue: @unchecked Sendable {
    enum Model: String { case zipvoice }

    private let queue = DispatchQueue(label: "aguclock.localmodel", qos: .userInitiated)
    private let onRelease: @Sendable (Model) -> Void

    // ↓ 只在 queue 上读写
    private var loaded: (model: Model, handle: AnyObject)?

    // ↓ 由 lock 保护（任意线程读写）
    private let lock = NSLock()
    private var queuedJobs = 0
    private var inBackground = false
    private var loadedMirror: Model?

    /// onRelease：一个模型被放掉时（换模型、进后台、内存警告、手动）回调，用来记日志
    init(onRelease: @escaping @Sendable (Model) -> Void = { _ in }) {
        self.onRelease = onRelease
    }

    /// 派一个活到队列上。work 在队列上同步执行，要模型时在里面调 `acquire`。
    func submit(_ work: @escaping () -> Void) {
        lock.withLock { queuedJobs += 1 }
        queue.async { [self] in
            work()
            let idleInBackground = lock.withLock { () -> Bool in
                queuedJobs -= 1
                return inBackground && queuedJobs == 0
            }
            if idleInBackground { dropModel() }   // 在后台跑完了最后一个活：释放
        }
    }

    /// **只能在 submit 的活里调。** 要的就是当前加载的 → 直接用；不是 → 先置空旧句柄，再加载新的。
    /// 返回句柄（加载失败为 nil）和这次加载耗时（没加载为 nil）。
    func acquire(_ model: Model, load: () -> AnyObject?) -> (handle: AnyObject?, loadMs: Int?) {
        dispatchPrecondition(condition: .onQueue(queue))
        if let loaded, loaded.model == model {
            return (loaded.handle, nil)
        }
        dropModel()                                         // 旧的先放掉，再加载新的
        let start = ContinuousClock.now
        let handle = load()
        let ms = LocalModelQueue.ms(since: start)
        if let handle {
            loaded = (model, handle)
            lock.withLock { loadedMirror = model }
        }
        return (handle, ms)
    }

    /// 当前加载着的模型（调试页、单测看）
    var loadedModel: Model? { lock.withLock { loadedMirror } }

    /// 排着和正在跑的活数（所有引擎合计）
    var pendingJobs: Int { lock.withLock { queuedJobs } }

    /// 内存警告、调试页「立即释放模型」。排在队列上，正在跑的生成先跑完。
    func release() {
        queue.async { [self] in dropModel() }
    }

    /// App 进后台 / 回前台。进后台时队列空闲就立刻释放；不空闲则由最后一个活跑完时释放（见 submit）。
    func setInBackground(_ background: Bool) {
        lock.withLock { inBackground = background }
        if background { releaseIfIdle() }
    }

    /// 排一个检查到队尾：轮到它时队列上没有活（包括排在它后面的）才释放。
    func releaseIfIdle() {
        queue.async { [self] in
            guard lock.withLock({ queuedJobs == 0 }) else { return }
            dropModel()
        }
    }

    /// 等队列上已排的活全部结束（单测、调试页用）
    func drain() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
    }

    private func dropModel() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let old = loaded else { return }
        loaded = nil                                         // 句柄在这里被释放
        lock.withLock { loadedMirror = nil }
        onRelease(old.model)
    }

    static func ms(since start: ContinuousClock.Instant) -> Int {
        let d = ContinuousClock.now - start
        return Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// 一次端侧合成的状态。一把锁保证 continuation 只 resume 一次（成功、失败、取消三条路都覆盖）。
final class LocalModelJob: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<RawAudio, Error>?
    private var done = false
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    /// 返回 false 表示已经被取消（此时已直接抛出 CancellationError）
    func install(_ c: CheckedContinuation<RawAudio, Error>) -> Bool {
        lock.lock()
        if done {
            lock.unlock()
            c.resume(throwing: CancellationError())
            return false
        }
        cont = c
        lock.unlock()
        return true
    }

    /// 返回 false 表示已经结束过（被取消），调用方负责删掉自己的文件
    func succeed(_ audio: RawAudio) -> Bool { finish(.success(audio)) }

    @discardableResult
    func fail(_ error: Error) -> Bool { finish(.failure(error)) }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
        _ = finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<RawAudio, Error>) -> Bool {
        lock.lock()
        guard !done else { lock.unlock(); return false }
        done = true
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(with: result)
        return true
    }

    /// 把一个排到队列上的活包成「立刻响应取消」的 async 调用（7.6 一次合成的第 1、2 步）
    static func run(on models: LocalModelQueue, _ work: @escaping (LocalModelJob) -> Void) async throws -> RawAudio {
        let job = LocalModelJob()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RawAudio, Error>) in
                guard job.install(cont) else { return }   // 已被取消：install 里已经抛了
                models.submit {
                    guard !job.isCancelled else { return } // 排到队头先看是不是已经被取消
                    work(job)
                }
            }
        } onCancel: {
            // 立刻让等待方抛出；已经开始的生成跑完即弃
            job.cancel()
        }
    }
}

/// 端侧引擎和样本处理共用的 WAV 读写：单声道 16-bit PCM。
enum MonoWAV {
    enum Failure: Error { case noAudio, convert }

    /// 采样写成 dir 下的新 WAV 文件
    static func write(_ samples: [Float], sampleRate: Int, in dir: URL) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).wav")
        try write(samples, sampleRate: sampleRate, to: url)
        return url
    }

    static func write(_ samples: [Float], sampleRate: Int, to url: URL) throws {
        let rate = Double(sampleRate)
        guard !samples.isEmpty,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw Failure.noAudio
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    /// 读任意 AVAudioFile 能读的文件，混成单声道、转成 targetRate（nil = 保持原采样率）
    static func read(_ url: URL, targetRate: Double? = nil, maxSeconds: Double = 60) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        guard file.length > 0, Double(file.length) / inFormat.sampleRate <= maxSeconds,
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
            throw Failure.noAudio
        }
        try file.read(into: inBuffer)
        let rate = targetRate ?? inFormat.sampleRate
        if inFormat.channelCount == 1, rate == inFormat.sampleRate, inFormat.commonFormat == .pcmFormatFloat32,
           let data = inBuffer.floatChannelData {
            return (Array(UnsafeBufferPointer(start: data[0], count: Int(inBuffer.frameLength))), rate)
        }
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw Failure.convert }
        converter.downmix = true
        let capacity = AVAudioFrameCount(Double(inBuffer.frameLength) * rate / inFormat.sampleRate) + 4096
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { throw Failure.convert }
        var fed = false
        var convError: NSError?
        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if fed { outStatus.pointee = .endOfStream; return nil }
            fed = true
            outStatus.pointee = .haveData
            return inBuffer
        }
        if status == .error { throw convError ?? Failure.convert }
        guard let data = outBuffer.floatChannelData else { throw Failure.convert }
        return (Array(UnsafeBufferPointer(start: data[0], count: Int(outBuffer.frameLength))), rate)
    }
}
