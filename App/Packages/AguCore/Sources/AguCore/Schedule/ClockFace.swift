/// 钟面时间换算成绝对时刻（第 5.5 节），以及下次响铃时间。
import Foundation

public enum ClockFace {
    /// 钟面时间 → Date。calendar 须是公历且已设好时区。不合法的日期或时间返回 nil。
    /// 夏令时跳过的时间取跳过后的第一个时刻（.nextTime），重复的时间取第一次（.first）。
    public static func date(year: Int, month: Int, day: Int, hour: Int, minute: Int, calendar: Calendar) -> Date? {
        let dayComponents = DateComponents(year: year, month: month, day: day)
        guard dayComponents.isValidDate(in: calendar),
              (0...23).contains(hour), (0...59).contains(minute),
              let startOfDay = calendar.date(from: dayComponents)
        else { return nil }
        return calendar.nextDate(
            after: startOfDay.addingTimeInterval(-1),
            matching: DateComponents(hour: hour, minute: minute, second: 0),
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
    }

    /// 每周闹钟在 after 之后（不含）的下次响铃时刻。weekdayMask：bit0 = 周一 … bit6 = 周日。
    public static func nextWeeklyFireDate(weekdayMask: Int, hour: Int, minute: Int, after: Date, calendar: Calendar) -> Date? {
        let start = calendar.startOfDay(for: after)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let mondayBased = (calendar.component(.weekday, from: day) + 5) % 7  // 周一 = 0
            guard weekdayMask & (1 << mondayBased) != 0 else { continue }
            let c = calendar.dateComponents([.year, .month, .day], from: day)
            if let fire = date(year: c.year!, month: c.month!, day: c.day!, hour: hour, minute: minute, calendar: calendar),
               fire > after {
                return fire
            }
        }
        return nil
    }

    /// 倒计时响铃时刻 = 开始时刻 + 分钟数。
    public static func timerFireDate(startedAt: Date, minutes: Int) -> Date {
        startedAt.addingTimeInterval(TimeInterval(minutes * 60))
    }
}
