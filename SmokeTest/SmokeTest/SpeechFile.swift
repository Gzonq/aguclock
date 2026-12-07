import AVFoundation

/// 生成/准备闹钟要用的音频文件，全部落到 Library/Sounds 里（AlarmKit 只认 main bundle 或这个目录）。
enum SpeechFile {
    enum Failure: LocalizedError {
        case noAudio, missingBundleFile, notMono(AVAudioChannelCount)
        var errorDescription: String? {
            switch self {
            case .notMono(let n): return "系统朗读输出了 \(n) 声道，测试 App 只处理单声道"
            case .noAudio: return "系统朗读没有产出任何音频"
            case .missingBundleFile: return "App 里找不到 my_voice_7am.caf"
            }
        }
    }

    static var soundsDir: URL {
        let lib = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        return lib.appendingPathComponent("Sounds", isDirectory: true)
    }

    static func ensureSoundsDir() throws {
        try FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
    }

    /// 测试 A：把 App 里打包的「我的声音」复制成一个运行时新文件（模拟"云端合成后下载到手机"）。
    static func copyBundledVoice(as name: String) throws -> URL {
        guard let src = Bundle.main.url(forResource: "my_voice_7am", withExtension: "caf") else {
            throw Failure.missingBundleFile
        }
        try ensureSoundsDir()
        let dst = soundsDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dst)
        try FileManager.default.copyItem(at: src, to: dst)
        return dst
    }

    /// 测试 C：App 运行时用系统中文声音把一句话合成成 CAF（16-bit PCM 单声道），句末补 2 秒静音，系统循环播放时两遍不粘连。
    static func synthesizeSystemVoice(text: String, name: String) async throws -> URL {
        try ensureSoundsDir()
        let url = soundsDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate

        let writer = BufferWriter(url: url)
        let synth = AVSpeechSynthesizer()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            synth.write(utterance) { buffer in
                // 回调会在结束时给一个长度为 0 的 buffer
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    guard !writer.finished else { return } // 只 resume 一次
                    cont.resume(with: Result { try writer.finish() })
                } else {
                    writer.append(pcm)
                }
            }
        }
        _ = synth // 保证合成器活到回调结束
        return url
    }

    /// 把系统朗读吐出来的 buffer 写进文件；第一个 buffer 决定格式。
    private final class BufferWriter {
        let url: URL
        var file: AVAudioFile?
        var format: AVAudioFormat?
        var error: Error?
        var finished = false

        init(url: URL) { self.url = url }

        func append(_ buffer: AVAudioPCMBuffer) {
            guard error == nil, !finished else { return }
            do {
                if file == nil {
                    guard buffer.format.channelCount == 1 else { throw Failure.notMono(buffer.format.channelCount) }
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatLinearPCM,
                        AVSampleRateKey: buffer.format.sampleRate,
                        AVNumberOfChannelsKey: 1,
                        AVLinearPCMBitDepthKey: 16,
                        AVLinearPCMIsFloatKey: false,
                        AVLinearPCMIsBigEndianKey: false,
                    ]
                    file = try AVAudioFile(forWriting: url, settings: settings,
                                           commonFormat: buffer.format.commonFormat,
                                           interleaved: buffer.format.isInterleaved)
                    format = buffer.format
                }
                try file?.write(from: buffer)
            } catch {
                self.error = error
            }
        }

        func finish() throws {
            guard !finished else { return }
            finished = true
            if let error { throw error }
            guard let file, let format else { throw Failure.noAudio }
            let silenceFrames = AVAudioFrameCount(format.sampleRate * 2)
            if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: silenceFrames) {
                silence.frameLength = silenceFrames
                // 新分配的内存不保证是 0，显式清零才是真静音
                for buf in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
                    if let data = buf.mData { memset(data, 0, Int(buf.mDataByteSize)) }
                }
                try file.write(from: silence)
            }
            self.file = nil // 释放即关闭文件
        }
    }
}
