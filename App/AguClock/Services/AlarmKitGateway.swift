import ActivityKit // AlertConfiguration.AlertSound 在这里，AlarmKit 不会重新导出
import AlarmKit
import Foundation
import SwiftUI

/// 系统里的一条预约（只取服务需要的字段）。
struct SystemAlarm: Equatable {
    enum State { case scheduled, alerting, other }
    var id: UUID
    var state: State
    var fireDate: Date?          // 只有 .fixed 的才有，调试页显示用
    var isAlerting: Bool { state == .alerting }
}

enum AlarmAuth: Equatable { case notDetermined, denied, authorized }

/// 交给系统的一次预约。声音只有两种：Library/Sounds 里的文件名（带 .caf），或 nil = 系统默认铃声。
struct ScheduleRequest: Equatable {
    enum When: Equatable {
        case fixed(Date)
        case weekly(mask: Int, hour: Int, minute: Int)
    }
    var id: UUID
    var when: When
    var title: String
    var soundFileName: String?
}

/// AlarmKit 的薄封装（第 4.1 节）。测试用假实现。
/// 注意：AlarmKit 不需要任何 entitlement，只要 Info.plist 里的 NSAlarmKitUsageDescription。
@MainActor
protocol AlarmKitGateway: AnyObject {
    var authorization: AlarmAuth { get }
    func requestAuthorization() async -> AlarmAuth
    func alarms() throws -> [SystemAlarm]
    func schedule(_ request: ScheduleRequest) async throws
    func cancel(id: UUID) throws
    func stop(id: UUID) throws
}

/// 到上限是 AlarmKit 唯一公开的错误；其他一律当「预约失败」。
func isLimitReached(_ error: Error) -> Bool {
    (error as? AlarmManager.AlarmError) == .maximumLimitReached
}

struct AguAlarmMetadata: AlarmMetadata {}

/// 真实实现，写法沿用冒烟测试的 AlarmScheduler【已验证】。
@MainActor
final class LiveAlarmGateway: AlarmKitGateway {
    private let manager = AlarmManager.shared

    var authorization: AlarmAuth { Self.map(manager.authorizationState) }

    func requestAuthorization() async -> AlarmAuth {
        do { return Self.map(try await manager.requestAuthorization()) }
        catch { return authorization }
    }

    func alarms() throws -> [SystemAlarm] {
        try manager.alarms.map { alarm in
            var fire: Date?
            if case .fixed(let date)? = alarm.schedule { fire = date }
            let state: SystemAlarm.State
            switch alarm.state {
            case .alerting: state = .alerting
            case .scheduled: state = .scheduled
            default: state = .other
            }
            return SystemAlarm(id: alarm.id, state: state, fireDate: fire)
        }
    }

    func schedule(_ request: ScheduleRequest) async throws {
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: request.title))
        // V18：tintColor 用 Assets 里的命名颜色，真机验证系统进程能否解析
        let attributes = AlarmAttributes<AguAlarmMetadata>(presentation: AlarmPresentation(alert: alert),
                                                           metadata: AguAlarmMetadata(),
                                                           tintColor: Theme.alarmTint)
        let schedule: Alarm.Schedule
        switch request.when {
        case .fixed(let date):
            schedule = .fixed(date)
        case .weekly(let mask, let hour, let minute):
            schedule = .relative(.init(time: .init(hour: hour, minute: minute), repeats: .weekly(Self.weekdays(mask))))
        }
        let sound: AlertConfiguration.AlertSound = request.soundFileName.map { .named($0) } ?? .default
        let config = AlarmManager.AlarmConfiguration<AguAlarmMetadata>.alarm(schedule: schedule, attributes: attributes, sound: sound)
        _ = try await manager.schedule(id: request.id, configuration: config)
    }

    func cancel(id: UUID) throws { try manager.cancel(id: id) }
    func stop(id: UUID) throws { try manager.stop(id: id) }

    /// 对账触发源（4.5）：系统闹钟变化、权限变化。
    func alarmUpdates() -> some AsyncSequence<[Alarm], Never> { manager.alarmUpdates }
    func authorizationUpdates() -> some AsyncSequence<AlarmManager.AuthorizationState, Never> { manager.authorizationUpdates }

    static func map(_ s: AlarmManager.AuthorizationState) -> AlarmAuth {
        switch s {
        case .authorized: return .authorized
        case .denied: return .denied
        default: return .notDetermined
        }
    }

    /// bit0 = 周一 … bit6 = 周日
    static func weekdays(_ mask: Int) -> [Locale.Weekday] {
        let all: [Locale.Weekday] = [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
        return all.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
    }
}
