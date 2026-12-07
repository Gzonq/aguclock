import SwiftUI
import UIKit

@main
struct AguClockApp: App {
    /// 单测以本 App 为宿主运行时不启动服务，免得真实对账干扰测试
    private let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if isUnitTestHost {
                Text("单元测试运行中")
            } else if let container = AppContainer.shared.modelContainer, let alarms = AppContainer.shared.alarms {
                RootView(alarms: alarms)
                    .modelContainer(container)
            } else {
                StoreErrorView(detail: AppContainer.shared.startupError ?? "")
            }
        }
    }
}

/// 把对账的各个触发源接上（4.5）：启动、回到前台、系统时间或时区变化、前台期间系统闹钟变化。
struct RootView: View {
    let alarms: AlarmService
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            HomeView(alarms: alarms)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            Task {
                await alarms.syncVoices()
                alarms.requestReconcile()
            }
        }
        .task(id: scenePhase == .active) {
            if scenePhase == .active { await AppContainer.shared.watchAlarmUpdatesWhileForeground() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            alarms.requestReconcile()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            alarms.requestReconcile()
        }
    }
}

/// 建库失败的错误页。不删库、不重建，数据原样留着。
struct StoreErrorView: View {
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("打不开闹钟数据").font(.title2.bold())
            Text("你的闹钟数据还在手机里，没有被删除。请先不要删掉 App，把这个页面截图发给开发者。")
            Text(detail).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            Spacer()
        }
        .padding()
    }
}
