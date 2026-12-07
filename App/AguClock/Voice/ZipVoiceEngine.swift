import AguCore
import Foundation

/// 底层模型的最小接口：真机上是 sherpa-onnx 的 ZipVoice，单测里是假的。
protocol ZipVoiceRuntime: Sendable {
    /// 加载模型；失败（底层句柄为空）返回 nil
    func load(modelDir: URL, threads: Int) -> ZipVoiceModel?
}

/// 已加载的模型。只在共用的 LocalModelQueue 上被碰。
protocol ZipVoiceModel: AnyObject {
    var sampleRate: Int { get }
    /// 阻塞调用；失败时返回空数组。referenceText 是样本的文字稿（按样本版本取的固定句）。
    func generate(text: String, referenceAudio: [Float], referenceSampleRate: Int, referenceText: String, numSteps: Int) -> [Float]
}

/// 「我的声音」需要的 5 个文件（7.7 的表）。可用 = 逐个都存在。
enum ZipVoiceFiles {
    static let encoder = "encoder.int8.onnx"
    static let decoder = "decoder.int8.onnx"
    static let lexicon = "lexicon.txt"
    static let tokens = "tokens.txt"
    static let vocoder = "vocos_24khz.onnx"
    static let all = [encoder, decoder, lexicon, tokens, vocoder]
}

/// 「我的声音」引擎：端侧 ZipVoice 零样本克隆（7.7）。kindRaw = localClone。
///
/// - 两个入口：按 Voice 合成（voiceRef = `VoiceSamples/` 里的样本文件名），按样本文件地址合成（试听还没落盘的候选）。
///   端侧预设（PresetVoiceEngine）借第三个入口：自带参考音和文字稿。
/// - 进生成接口之前，文本一律过 `ZipVoiceTextFallback`：只留词典认识的字；一个能念的都不剩就抛 `cannotSpeak`。
/// - `numSteps` 显式传 4（Swift 包装层默认 5）；不传 data_dir、不传任何规则文件（在 Sherpa 适配里）。
/// - 模型句柄归共用的 `LocalModelQueue`。
/// - 输出带随机性，同一句每次略有不同（renderKey 只看文本和声音，不受影响）。
final class ZipVoiceEngine: VoiceEngine, @unchecked Sendable {
    static let kind = "localClone"
    /// 实测数据都是 4 步的（7.7）
    static let numSteps = 4
    /// 输出峰值超过 1 时缩到这里（-1 dBFS）
    static let peakLimit: Float = powf(10, -1 / 20)

    enum Failure: Error, Equatable {
        case modelMissing, sampleMissing, unknownSampleVersion, badSample, loadFailed, noAudio
        /// 整句没有一个能念的字（7.7 文本兜底第 8 步）。不是「等会儿就能好」的失败
        case cannotSpeak
    }

    /// 样本文件的状态（声音行可不可用的一半；另一半是模型文件齐不齐）
    enum SampleStatus: Equatable { case ok, missing, unknownVersion }

    /// 调试页要看的数字（V27）
    struct Metrics {
        var loaded = false
        var lastLoadMs: Int?
        var lastSynthMs: Int?
        var threads = 2
    }

    enum LogEntry {
        case synthOK(genMs: Int, loadMs: Int?)
        case synthFailed(genMs: Int?, loadMs: Int?, error: Error)
    }

    let kindRaw = ZipVoiceEngine.kind
    let modelQueue: LocalModelQueue
    private let modelDir: URL?
    private let samplesDir: URL
    private let tempDir: URL
    private let runtime: ZipVoiceRuntime
    private let onLog: @Sendable (LogEntry) -> Void

    // ↓ 由 lock 保护
    private let lock = NSLock()
    private var metrics = Metrics()
    private var knownCharacters: Set<Character>?

    init(modelDir: URL?, samplesDir: URL, tempDir: URL, runtime: ZipVoiceRuntime, queue: LocalModelQueue,
         onLog: @escaping @Sendable (LogEntry) -> Void = { _ in }) {
        self.modelDir = modelDir
        self.samplesDir = samplesDir
        self.tempDir = tempDir
        self.runtime = runtime
        self.modelQueue = queue
        self.onLog = onLog
    }

    /// 5 个文件逐个都存在
    var filesPresent: Bool {
        guard let modelDir else { return false }
        return ZipVoiceFiles.all.allSatisfy { FileManager.default.fileExists(atPath: modelDir.appendingPathComponent($0).path) }
    }

    /// 「我的声音」不是引擎自带的声音（不进 VoiceCatalog.builtinKinds）
    func builtinVoices() async -> [EngineVoice] { [] }

    /// 样本在不在、版本认不认得（不看模型文件）
    static func sampleStatus(fileName: String, in samplesDir: URL) -> SampleStatus {
        guard isPlainFileName(fileName),
              FileManager.default.fileExists(atPath: samplesDir.appendingPathComponent(fileName).path) else { return .missing }
        return MyVoiceScript.sentence(forFileName: fileName) == nil ? .unknownVersion : .ok
    }

    /// 按 Voice 合成：voiceRef 是 `VoiceSamples/` 里的样本文件名
    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio {
        guard Self.isPlainFileName(request.voiceRef) else { throw Failure.sampleMissing }
        return try await synthesize(text: request.text, sampleURL: samplesDir.appendingPathComponent(request.voiceRef))
    }

    /// 按样本文件地址合成：试听还没落盘的候选（`tmp/agu/v<版本>-<uuid>.wav`），不要求样本已经登记成 Voice
    func synthesize(text: String, sampleURL: URL) async throws -> RawAudio {
        // 1. 样本在、版本认得（文字稿按文件名里的版本取）
        guard FileManager.default.fileExists(atPath: sampleURL.path) else { throw Failure.sampleMissing }
        guard let referenceText = MyVoiceScript.sentence(forFileName: sampleURL.lastPathComponent) else {
            throw Failure.unknownSampleVersion
        }
        return try await synthesize(text: text, sampleURL: sampleURL, referenceText: referenceText)
    }

    /// 给定参考音和它的文字稿合成。「我的声音」走上面那个入口；端侧预设（PresetVoiceEngine）直接调这里，
    /// 文字稿由它自己给（预设参考音是照固定句第 1 版念的）。
    func synthesize(text: String, sampleURL: URL, referenceText: String) async throws -> RawAudio {
        // 1. 样本在、模型文件齐全
        guard FileManager.default.fileExists(atPath: sampleURL.path) else { throw Failure.sampleMissing }
        guard let modelDir, filesPresent, let known = knownCharacterSet(modelDir) else { throw Failure.modelMissing }
        // 2. 文本兜底：交给生成接口的只有词典认识的字
        let speakable: String
        do { speakable = try ZipVoiceTextFallback.process(text, isKnown: { known.contains($0) }) }
        catch { throw Failure.cannotSpeak }
        // 3. 参考采样
        let reference: (samples: [Float], sampleRate: Double)
        do { reference = try MonoWAV.read(sampleURL, maxSeconds: 30) } catch { throw Failure.badSample }

        return try await LocalModelJob.run(on: modelQueue) { [self] job in
            run(job, text: speakable, reference: reference.samples, referenceRate: Int(reference.sampleRate),
                referenceText: referenceText, modelDir: modelDir)
        }
    }

    // MARK: - 调试

    var currentMetrics: Metrics {
        var m = lock.withLock { metrics }
        m.loaded = modelQueue.loadedModel == .zipvoice
        return m
    }

    // MARK: - 队列上的活

    private func run(_ job: LocalModelJob, text: String, reference: [Float], referenceRate: Int,
                     referenceText: String, modelDir: URL) {
        let threads = lock.withLock { metrics.threads }
        let (handle, loadMs) = modelQueue.acquire(.zipvoice) { runtime.load(modelDir: modelDir, threads: threads) }
        guard let model = handle as? ZipVoiceModel else {                                  // 句柄为空 → 失败
            fail(job, Failure.loadFailed, genMs: nil, loadMs: loadMs)
            return
        }
        if let loadMs { lock.withLock { metrics.lastLoadMs = loadMs } }
        let start = ContinuousClock.now
        let samples = model.generate(text: text, referenceAudio: reference, referenceSampleRate: referenceRate,
                                     referenceText: referenceText, numSteps: Self.numSteps)
        let genMs = LocalModelQueue.ms(since: start)
        guard !samples.isEmpty else {                           // 采样数为 0 → 失败
            fail(job, Failure.noAudio, genMs: genMs, loadMs: loadMs)
            return
        }
        guard !job.isCancelled else { return }                   // 已被取消：结果丢弃
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let output = peak > 1 ? samples.map { $0 * (Self.peakLimit / peak) } : samples   // 超出满幅的整体缩到 -1 dBFS，免得写 16-bit 时削波
        do {
            let url = try MonoWAV.write(output, sampleRate: model.sampleRate, in: tempDir)
            lock.withLock { metrics.lastSynthMs = genMs }
            if job.succeed(RawAudio(fileURL: url)) {
                onLog(.synthOK(genMs: genMs, loadMs: loadMs))
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        } catch {
            fail(job, error, genMs: genMs, loadMs: loadMs)
        }
    }

    private func fail(_ job: LocalModelJob, _ error: Error, genMs: Int?, loadMs: Int?) {
        if job.fail(error) { onLog(.synthFailed(genMs: genMs, loadMs: loadMs, error: error)) }
    }

    /// lexicon.txt 的单字键集合，第一次用时读一次（约 1.7MB）
    private func knownCharacterSet(_ modelDir: URL) -> Set<Character>? {
        if let cached = lock.withLock({ knownCharacters }) { return cached }
        guard let text = try? String(contentsOf: modelDir.appendingPathComponent(ZipVoiceFiles.lexicon), encoding: .utf8) else {
            return nil
        }
        let set = ZipVoiceTextFallback.lexiconCharacters(fromLexiconText: text)
        guard !set.isEmpty else { return nil }
        lock.withLock { knownCharacters = set }
        return set
    }

    /// voiceRef 只能是一个文件名，不能带路径
    private static func isPlainFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }
}
