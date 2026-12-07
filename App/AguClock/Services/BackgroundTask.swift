import UIKit

/// 界面发起的闸门操作要撑过锁屏（4.1、不变量 20）：用户点完保存马上锁屏，App 几秒内会被挂起，
/// 合成还没做完就过了截止时间。所以界面调服务时包一层后台任务，向系统要大约 30 秒把它做完。
/// 系统提前收回时间时照常结束后台任务，操作按截止时间的规则自己收场；结果（含「没设成」）照常交回界面显示。
/// Intent 发起的不需要包。
@MainActor
func withBackgroundTask<T>(_ name: String, _ operation: () async throws -> T) async rethrows -> T {
    let token = BackgroundTaskToken()
    token.id = UIApplication.shared.beginBackgroundTask(withName: name) { [token] in
        // 系统要收回时间了：先结束，免得被系统强杀。这个回调在主线程上
        MainActor.assumeIsolated { token.end() }
    }
    defer { token.end() }
    return try await operation()
}

@MainActor
private final class BackgroundTaskToken {
    var id: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
