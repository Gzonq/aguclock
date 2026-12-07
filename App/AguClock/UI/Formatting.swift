import AguCore
import Foundation

/// 列表和调试页用到的文字（B1a 最简界面）。
enum Formatting {
    static let weekdayChars = ["一", "二", "三", "四", "五", "六", "日"]

    /// 「每周一三五 07:00」；七天都选是「每天 07:00」
    static func weekly(mask: Int, hour: Int, minute: Int) -> String {
        let days = (0..<7).filter { mask & (1 << $0) != 0 }
        let prefix = days.count == 7 ? "每天" : "每周" + days.map { weekdayChars[$0] }.joined()
        return "\(prefix) \(hhmm(hour, minute))"
    }

    static func hhmm(_ h: Int, _ m: Int) -> String { String(format: "%02d:%02d", h, m) }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// 调试页：当前时区的本地时间 + UTC，用来看「绝对时间」有没有变
    static func absolute(_ date: Date?) -> String {
        guard let date else { return "—" }
        let local = DateFormatter()
        local.dateFormat = "MM-dd HH:mm:ss zzz"
        let utc = DateFormatter()
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "MM-dd HH:mm 'UTC'"
        return "\(local.string(from: date)) / \(utc.string(from: date))"
    }

    static func schedule(_ item: AlarmItem) -> String {
        switch item.kind {
        case .once:
            return "\(item.month ?? 0)月\(item.day ?? 0)日 \(hhmm(item.hour ?? 0, item.minute ?? 0)) 只响一次"
        case .weekly:
            return weekly(mask: item.weekdayMask, hour: item.hour ?? 0, minute: item.minute ?? 0)
        case .timer:
            let fire = item.timerStartedAt.map { ClockFace.timerFireDate(startedAt: $0, minutes: item.timerMinutes ?? 0) }
            return "倒计时 · \(fire.map(time) ?? "—") 响"
        }
    }

    /// 卡片上的提示（9.3），由状态和 issueRaw 翻译而来
    static func issue(_ item: AlarmItem) -> String? {
        if item.status == .ended {
            return item.endReason == .fired ? "已响过" : "已过期，没确认响过"
        }
        switch item.issue {
        case .notAuthorized where item.status == .pending: return "没排上：没有闹钟权限"
        case .notScheduled where item.status == .pending: return "没排上，下次打开 App 会再试"
        case .keepsOldTime: return "时区变了，仍按原定时刻响（当地 \(item.scheduledFireDate.map(time) ?? "—")）"
        case .recordingMissing: return "录音丢了，请重录"
        case .voiceCannotSpeak:
            return item.soundFileName == nil ? "这句话选的声音念不了，这次只能响普通铃声" : "这句话选的声音念不了，用的是系统声音"
        default: break
        }
        if item.isEnabled && item.status == .pending { return "没排上" }
        return nil
    }

    static func sound(_ item: AlarmItem) -> String? {
        guard item.voiceFallback, item.status == .active, item.issue != .voiceCannotSpeak else { return nil }   // 那条已经说了
        return item.soundFileName == nil ? "这次只能响普通铃声" : "这次用的是系统声音"
    }
}
