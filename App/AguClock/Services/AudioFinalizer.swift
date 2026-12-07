import AVFoundation

/// 把任何来源的音频规整成铃声规格（第 3.5 节，不变量 2）：
/// CAF / 16-bit PCM / 单声道 / 44.1kHz / 总长 ≤ 29 秒，末尾补 2 秒静音，保护级别 none。
enum AudioFinalizer {
    enum Failure: Error { case noAudio, tooLong, convert }

    static let sampleRate: Double = 44_100
    static let silenceThreshold: Float = powf(10, -45 / 20)   // 约 -45 dBFS
    static let peakTarget: Float = powf(10, -1 / 20)          // -1 dBFS
    static let maxGain: Float = powf(10, 12 / 20)             // +12 dB
    static let maxSeconds: Double = 29
    static let maxInputSeconds: Double = 60       // 输入上限：留出首尾静音被切掉的余量

    /// 读 input，写到 soundsDir/fileName。先写 `.tmp-<uuid>.caf`，成功后改名。
    static func finalize(input: URL, soundsDir: URL, fileName: String) throws {
        var samples = try readMono44k(input)

        // 切首尾静音，各留 80ms
        guard let first = samples.firstIndex(where: { abs($0) > silenceThreshold }),
              let last = samples.lastIndex(where: { abs($0) > silenceThreshold }) else { throw Failure.noAudio }
        let margin = Int(sampleRate * 0.08)
        samples = Array(samples[max(0, first - margin)...min(samples.count - 1, last + margin)])

        // 峰值归一到 -1 dBFS，增益上限 +12 dB
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let gain = min(peakTarget / peak, maxGain)
        for i in samples.indices { samples[i] *= gain }

        // 首尾各 10ms 淡入淡出
        let fade = min(Int(sampleRate * 0.01), samples.count / 2)
        for i in 0..<fade {
            let k = Float(i) / Float(fade)
            samples[i] *= k
            samples[samples.count - 1 - i] *= k
        }

        // 末尾补 2 秒静音（系统循环播放时两遍不粘连）
        samples += [Float](repeating: 0, count: Int(sampleRate * 2))
        guard Double(samples.count) / sampleRate <= maxSeconds else { throw Failure.tooLong }

        let fm = FileManager.default
        let tmp = soundsDir.appendingPathComponent(".tmp-\(UUID().uuidString).caf")
        let dest = soundsDir.appendingPathComponent(fileName)
        defer { try? fm.removeItem(at: tmp) }
        try write(samples, to: tmp)
        // 先在临时文件上设保护级别再改名：目标文件一出现就已经是 none
        try fm.setAttributes([.protectionKey: FileProtectionType.none], ofItemAtPath: tmp.path)
        try fm.moveItem(at: tmp, to: dest)
    }

    private static func readMono44k(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        // 按帧数先拒绝明显过长的输入（切静音也救不回来），免得整段读进内存
        if Double(file.length) / inFormat.sampleRate > maxInputSeconds { throw Failure.tooLong }
        guard file.length > 0,
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw Failure.noAudio }
        try file.read(into: inBuffer)

        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw Failure.convert }
        converter.downmix = true
        let ratio = sampleRate / inFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(inBuffer.frameLength) * ratio) + 4096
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
        return Array(UnsafeBufferPointer(start: data[0], count: Int(outBuffer.frameLength)))
    }

    private static func write(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { throw Failure.convert }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        // 作用域结束即关闭文件
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
    }
}
