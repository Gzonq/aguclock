import ActivityKit // AlertConfiguration.AlertSound 在这里，AlarmKit 不会重新导出
import AlarmKit
import SwiftUI

struct TalkingMeta: AlarmMetadata {
    var label: String
}

/// 所有 AlarmKit 调用都收在这里。注意：AlarmKit 不需要任何 entitlement，只要 Info.plist 里的 NSAlarmKitUsageDescription。
enum AlarmScheduler {
    static let manager = AlarmManager.shared

    enum SoundSource: String, CaseIterable, Identifiable {
        case runtimeMyVoice = "A 运行时文件·我的声音"
        case bundleMyVoice = "B 打包文件·我的声音"
        case runtimeSystemTTS = "C 运行时合成·系统声音"
        case systemDefault = "D 系统默认铃声（对照组）"
        var id: String { rawValue }
    }

    @discardableResult
    static func authorize() async -> Bool {
        switch manager.authorizationState {
        case .authorized: return true
        case .denied: return false
        default:
            do { return try await manager.requestAuthorization() == .authorized }
            catch { return false }
        }
    }

    /// 按测试变量准备铃声。withExtension 决定传给 AlarmKit 的名字带不带 ".caf"（论坛说法不一，两种都测）。
    static func makeSound(_ source: SoundSource, text: String, id: UUID, withExtension: Bool) async throws -> (AlertConfiguration.AlertSound, String) {
        let fileName = "\(id.uuidString).caf"
        let ref = withExtension ? fileName : id.uuidString
        switch source {
        case .runtimeMyVoice:
            _ = try SpeechFile.copyBundledVoice(as: fileName)
            return (.named(ref), ref)
        case .bundleMyVoice:
            let name = withExtension ? "my_voice_7am.caf" : "my_voice_7am"
            return (.named(name), name)
        case .runtimeSystemTTS:
            _ = try await SpeechFile.synthesizeSystemVoice(text: text, name: fileName)
            return (.named(ref), ref)
        case .systemDefault:
            return (.default, "default")
        }
    }

    static func attributes(title: String) -> AlarmAttributes<TalkingMeta> {
        let alert = AlarmPresentation.Alert(title: LocalizedStringResource(stringLiteral: title))
        return AlarmAttributes(presentation: AlarmPresentation(alert: alert),
                               metadata: TalkingMeta(label: title),
                               tintColor: .orange)
    }

    /// 指定日期时间、只响一次（诉求：只在 12 月 9 日响）
    static func scheduleOnce(at date: Date, title: String, sound: AlertConfiguration.AlertSound, id: UUID) async throws {
        let config = AlarmManager.AlarmConfiguration<TalkingMeta>.alarm(
            schedule: .fixed(date),
            attributes: attributes(title: title),
            sound: sound)
        _ = try await manager.schedule(id: id, configuration: config)
    }

    /// 每周几重复（和一次性的并存）
    static func scheduleWeekly(hour: Int, minute: Int, weekdays: [Locale.Weekday], title: String,
                               sound: AlertConfiguration.AlertSound, id: UUID) async throws {
        let relative = Alarm.Schedule.Relative(
            time: .init(hour: hour, minute: minute),
            repeats: .weekly(weekdays))
        let config = AlarmManager.AlarmConfiguration<TalkingMeta>.alarm(
            schedule: .relative(relative),
            attributes: attributes(title: title),
            sound: sound)
        _ = try await manager.schedule(id: id, configuration: config)
    }

    static func currentAlarms() throws -> [Alarm] {
        try manager.alarms
    }

    /// 返回取消失败的条目（id 前 8 位 + 错误），空数组 = 全部成功
    static func cancelAll() throws -> [String] {
        var failures: [String] = []
        for alarm in try currentAlarms() {
            do { try manager.cancel(id: alarm.id) }
            catch { failures.append("\(alarm.id.uuidString.prefix(8)): \(error)") }
        }
        return failures
    }
}
