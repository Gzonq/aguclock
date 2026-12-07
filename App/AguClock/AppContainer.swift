import Foundation
import SwiftData
import UIKit

/// 进程里唯一的服务容器（4.1）。不依赖任何 Scene 或 View：App 和将来的 Intent 都从这里拿同一个实例。
/// 建库或开库失败时**不删库重建**：记下错误，界面显示错误页，闹钟数据原样留着。
@MainActor
final class AppContainer {
    static let shared = AppContainer()

    let modelContainer: ModelContainer?
    let alarms: AlarmService?
    let startupError: String?
    /// 端侧引擎的具体类型：调试页要它们的指标（7.1，不进协议）
    let presets: PresetVoiceEngine
    let zipVoice: ZipVoiceEngine
    /// 端侧引擎共用的模型队列：进后台、内存警告、调试页「立即释放模型」都找它（7.7）
    let modelQueue: LocalModelQueue
    private let gateway = LiveAlarmGateway()
    private var observers: [NSObjectProtocol] = []

    /// 包里的预设参考音文件夹（project.yml 把 ModelAssets 以 folder 形式拷进包根目录）。缺文件时那个预设显示不可用。
    static var presetsDir: URL? {
        Bundle.main.url(forResource: "ModelAssets", withExtension: nil)?.appendingPathComponent("presets", isDirectory: true)
    }

    static var zipVoiceModelDir: URL? {
        Bundle.main.url(forResource: "ModelAssets", withExtension: nil)?.appendingPathComponent("zipvoice", isDirectory: true)
    }

    private init() {
        let log = AppLog()
        let store = SoundStore.live
        store.prepare()
        store.clearTemporaryFiles()
        let queue = LocalModelQueue { model in
            Task { @MainActor in log.add(.modelReleased, engine: ZipVoiceEngine.kind) }
        }
        let zipVoice = ZipVoiceEngine(modelDir: Self.zipVoiceModelDir, samplesDir: store.samplesDir, tempDir: store.tempDir,
                                      runtime: SherpaZipVoiceRuntime(), queue: queue) { entry in
            Task { @MainActor in Self.record(entry, in: log) }
        }
        let presets = PresetVoiceEngine(presetsDir: Self.presetsDir, zipVoice: zipVoice)
        self.presets = presets
        self.zipVoice = zipVoice
        self.modelQueue = queue
        do {
            let container = try ModelContainer(for: AlarmItem.self, RetiredResource.self, Voice.self, UserProfile.self)
            container.mainContext.autosaveEnabled = false
            let engines = VoiceEngineRegistry(engines: [SystemVoiceEngine.kind: SystemVoiceEngine(tempDir: store.tempDir),
                                                        PresetVoiceEngine.kind: presets,
                                                        ZipVoiceEngine.kind: zipVoice])
            modelContainer = container
            alarms = AlarmService(context: container.mainContext, gateway: gateway, engines: engines,
                                  catalog: VoiceCatalog(), store: store, log: log)
            startupError = nil
            log.add(.launch)
            // 启动时清一次无主样本（7.7）：保存或删除「我的声音」中途崩溃会留下这种文件
            Task { [alarms] in await alarms?.cleanUpOrphanSamples() }
        } catch {
            modelContainer = nil
            alarms = nil
            startupError = String(describing: error)
            log.add(.launch, error: error)
        }
        observeAuthorization()
        observeModelRelease()
    }

    /// 端侧模型释放的两个系统时机（7.6、7.7）：进后台且队列空闲、内存警告。第三个是调试页手动。
    private func observeModelRelease() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [modelQueue] _ in
            modelQueue.setInBackground(true)
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [modelQueue] _ in
            modelQueue.setInBackground(false)
        })
        observers.append(center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [modelQueue] _ in
            modelQueue.release()
        })
    }

    /// 端侧引擎的记录转进 AppLog（成功也记，带毫秒）。预设也走 ZipVoice，记在 localClone 名下
    private static func record(_ entry: ZipVoiceEngine.LogEntry, in log: AppLog) {
        switch entry {
        case let .synthOK(genMs, loadMs):
            log.add(.synthOK, engine: ZipVoiceEngine.kind, ms: genMs, loadMs: loadMs)
        case let .synthFailed(genMs, loadMs, error):
            log.add(.synthFailed, engine: ZipVoiceEngine.kind, ms: genMs, loadMs: loadMs, error: error)
        }
    }

    /// 闹钟权限变为已授权 → 立即对账，把 pending 的排上（4.7）
    private func observeAuthorization() {
        guard let alarms else { return }
        Task { @MainActor [gateway] in
            for await state in gateway.authorizationUpdates() {
                let auth = LiveAlarmGateway.map(state)
                alarms.status.authorization = auth
                if auth == .authorized { alarms.requestReconcile() }
            }
        }
    }

    /// 前台期间系统闹钟有变化 → 对账（4.5）。调用方在离开前台时取消这个任务。
    func watchAlarmUpdatesWhileForeground() async {
        guard let alarms else { return }
        for await _ in gateway.alarmUpdates() {
            if Task.isCancelled { return }
            alarms.requestReconcile()
        }
    }
}
