import AVFoundation
import UIKit

/// 麦克风权限（7.7 录音流程第 2 步）。协议是为了单测能模拟「被拒」。
enum MicPermission { case undetermined, denied, granted }

@MainActor
protocol MicAccess {
    var permission: MicPermission { get }
    func request() async -> Bool
}

struct LiveMicAccess: MicAccess {
    var permission: MicPermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    func request() async -> Bool { await AVAudioApplication.requestRecordPermission() }
}

/// 按住录音（「我的声音」用；B3'c 的原声也会用它）。录到调用方给的临时文件。
/// 录音中途被打断（来电、切到后台）→ 回调 onInterrupted，这次作废，由调用方删文件、提示重录。
@MainActor
protocol VoiceRecorder: AnyObject {
    var onInterrupted: (() -> Void)? { get set }
    func start(to url: URL) throws
    /// 松手。返回录音是否完整（被打断过就是 false）
    func stop() -> Bool
    /// 不要这次录音了（离开页面）
    func cancel()
}

@MainActor
final class LiveRecorder: NSObject, VoiceRecorder {
    var onInterrupted: (() -> Void)?
    private var recorder: AVAudioRecorder?
    private var interrupted = false
    private var observers: [NSObjectProtocol] = []
    /// 一次最多录这么久（样本把关是 4 到 8 秒，留足余量）
    static let maxSeconds: TimeInterval = 15

    func start(to url: URL) throws {
        cancel()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        do {
            let r = try AVAudioRecorder(url: url, settings: settings)
            interrupted = false
            guard r.record(forDuration: Self.maxSeconds) else { throw SampleProcessor.Failure.unreadable }
            recorder = r
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
        observeInterruptions()
    }

    func stop() -> Bool {
        recorder?.stop()
        recorder = nil
        removeObservers()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return !interrupted
    }

    func cancel() {
        guard let r = recorder else { return }
        r.stop()
        r.deleteRecording()
        recorder = nil
        removeObservers()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func observeInterruptions() {
        let center = NotificationCenter.default
        let mark: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.markInterrupted() }
        }
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: mark))
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main, using: mark))
    }

    private func markInterrupted() {
        guard recorder != nil, !interrupted else { return }
        interrupted = true
        recorder?.stop()
        onInterrupted?()
    }

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}
