/// 闹钟的排程草稿：某一天 / 每周重复 / 倒计时。字段命名与 AlarmItem（第 3.1 节）对齐。
import Foundation

public enum DraftSchedule: Equatable, Sendable {
    /// 钟面日期和时间（不是绝对时刻，换算见 ClockFace）
    case once(year: Int, month: Int, day: Int, hour: Int, minute: Int)
    /// weekdayMask：bit0 = 周一 … bit6 = 周日
    case weekly(weekdayMask: Int, hour: Int, minute: Int)
    /// 整分钟，1 到 1440
    case timer(minutes: Int)
}
