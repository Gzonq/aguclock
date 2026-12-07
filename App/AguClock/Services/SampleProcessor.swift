import Foundation

/// 把一段原始录音处理成「我的声音」的候选样本（7.7）。
///
/// **不套 `AudioFinalizer`**：它会补 2 秒尾静音、转成 44.1kHz、把保护级别设成 none，都不是样本要的。
/// 这里只做：转成 24kHz 单声道、切掉首尾静音、音量归一、写成 16-bit WAV。
/// 把关（不过就让用户重录）：处理后 3 到 8 秒；峰值不低于 -30 dBFS（太小声或没录上）。念错字不检测。
enum SampleProcessor {
    enum Failure: Error, Equatable {
        case tooShort, tooLong, tooQuiet, unreadable

        /// 界面上的大白话
        var message: String {
            switch self {
            case .tooShort: return "念得太快或没念完，请稍慢一点念完整句"
            case .tooLong: return "太长了，只念屏幕上这一句就好"
            case .tooQuiet: return "声音太小，没录上。靠近一点再念一次"
            case .unreadable: return "这次没录好，请再录一次"
            }
        }
    }

    static let sampleRate: Double = 24_000
    static let minSeconds: Double = 3
    static let maxSeconds: Double = 8
    static let minPeak: Float = powf(10, -30 / 20)            // -30 dBFS
    static let silenceThreshold: Float = powf(10, -45 / 20)   // 约 -45 dBFS，和 AudioFinalizer 一样
    static let marginSeconds: Double = 0.1                    // 首尾各留 100ms
    static let peakTarget: Float = powf(10, -1 / 20)          // 归一到 -1 dBFS

    /// 读 input，写成 output（24kHz 单声道 16-bit WAV）。不过关时抛错、不写文件。
    static func process(input: URL, output: URL) throws {
        let raw: [Float]
        do { raw = try MonoWAV.read(input, targetRate: sampleRate, maxSeconds: 60).samples }
        catch { throw Failure.unreadable }

        let peak = raw.reduce(Float(0)) { max($0, abs($1)) }
        guard peak >= minPeak else { throw Failure.tooQuiet }

        guard let first = raw.firstIndex(where: { abs($0) > silenceThreshold }),
              let last = raw.lastIndex(where: { abs($0) > silenceThreshold }) else { throw Failure.tooQuiet }
        let margin = Int(sampleRate * marginSeconds)
        var samples = Array(raw[max(0, first - margin)...min(raw.count - 1, last + margin)])

        let seconds = Double(samples.count) / sampleRate
        guard seconds >= minSeconds else { throw Failure.tooShort }
        guard seconds <= maxSeconds else { throw Failure.tooLong }

        let gain = peakTarget / peak
        for i in samples.indices { samples[i] *= gain }
        do { try MonoWAV.write(samples, sampleRate: Int(sampleRate), to: output) }
        catch { throw Failure.unreadable }
    }
}
