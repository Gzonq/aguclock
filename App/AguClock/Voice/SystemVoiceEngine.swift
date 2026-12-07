import AVFoundation

/// 系统中文声音（7.3）。合成写法沿用冒烟测试 SpeechFile【已验证】，补静音挪到 AudioFinalizer。
final class SystemVoiceEngine: VoiceEngine {
    static let kind = "system"
    enum Failure: Error { case voiceUnavailable, noAudio }

    let kindRaw = SystemVoiceEngine.kind
    private let tempDir: URL

    init(tempDir: URL) { self.tempDir = tempDir }

    /// 枚举 zh-CN 声音，排除 eloquence 机械音和个人声音，按质量 premium > enhanced > default 排。
    func builtinVoices() async -> [EngineVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "zh-CN" }
            .filter { !$0.identifier.lowercased().contains("eloquence") }
            .filter { !$0.voiceTraits.contains(.isPersonalVoice) }
            .map { voice in
                let rank: Int
                switch voice.quality {
                case .premium: rank = 0
                case .enhanced: rank = 1
                default: rank = 2
                }
                return EngineVoice(ref: voice.identifier, name: voice.name, rank: rank)
            }
            .sorted { ($0.rank, $0.ref) < ($1.rank, $1.ref) }
    }

    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio {
        guard let voice = AVSpeechSynthesisVoice(identifier: request.voiceRef) else { throw Failure.voiceUnavailable }
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let url = tempDir.appendingPathComponent("\(UUID().uuidString).caf")
        let job = SynthesisJob(url: url)

        let utterance = AVSpeechUtterance(string: request.text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        nonisolated(unsafe) let synth = AVSpeechSynthesizer()   // 取消时要跨线程叫停它

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RawAudio, Error>) in
                guard job.install(cont) else { return }   // 已被取消：install 里已经抛了
                synth.write(utterance) { buffer in
                    guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 {
                        job.complete()                       // 长度为 0 的 buffer 表示结束
                    } else {
                        job.append(pcm)
                    }
                }
                _ = synth   // 合成器强引用到回调结束
            }
        } onCancel: {
            // 先让 continuation 抛出，再叫停；不等结束 buffer（叫停后不保证会来）
            job.cancel()
            DispatchQueue.main.async { synth.stopSpeaking(at: .immediate) }
        }
    }
}

/// 一次合成的状态。一把锁保证 continuation 只 resume 一次（正常结束和取消两条路都覆盖）。
private final class SynthesisJob: @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    private var cont: CheckedContinuation<RawAudio, Error>?
    private var done = false
    private var file: AVAudioFile?
    private var writeError: Error?

    init(url: URL) { self.url = url }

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

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !done, writeError == nil else { return }
        do {
            if file == nil {
                // 第一个 buffer 决定格式；不要求单声道，规整交给 AudioFinalizer
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: buffer.format.sampleRate,
                    AVNumberOfChannelsKey: buffer.format.channelCount,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                ]
                file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: buffer.format.commonFormat,
                                       interleaved: buffer.format.isInterleaved)
            }
            try file?.write(from: buffer)
        } catch {
            writeError = error
        }
    }

    func complete() {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        let c = cont; cont = nil
        let hadFile = file != nil
        let error = writeError
        file = nil   // 释放即关闭文件
        lock.unlock()
        if let error {
            try? FileManager.default.removeItem(at: url)
            c?.resume(throwing: error)
        } else if !hadFile {
            c?.resume(throwing: SystemVoiceEngine.Failure.noAudio)
        } else {
            c?.resume(returning: RawAudio(fileURL: url))
        }
    }

    func cancel() {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        let c = cont; cont = nil
        file = nil
        lock.unlock()
        try? FileManager.default.removeItem(at: url)
        c?.resume(throwing: CancellationError())
    }
}
