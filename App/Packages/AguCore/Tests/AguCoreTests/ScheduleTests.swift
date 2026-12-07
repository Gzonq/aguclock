import Foundation
import Testing
@testable import AguCore

/// 第 5.5 节测试表，原样落成夹具（由脚本从设计文档逐行抽取）：时区、钟面时间、期望绝对时刻（UTC）、说明。
let clockFaceCases: [(String, String, String, String)] = [
    ("Asia/Shanghai", "2026-12-05 07:00", "2026-12-04 23:00", "常规"),
    ("Asia/Tokyo", "2026-12-05 07:00", "2026-12-04 22:00", "同一钟面时间换时区"),
    ("America/New_York", "2027-03-14 02:30", "2027-03-14 07:00", "不存在的时间，取跳过后的 03:00"),
    ("America/New_York", "2027-11-07 01:30", "2027-11-07 05:30", "重复的时间，取第一次"),
    ("Asia/Shanghai", "2028-02-29 08:00", "2028-02-29 00:00", "闰日"),
    ("Asia/Shanghai", "2027-02-29 08:00", "无（不合法）", "非闰年"),
    ("Asia/Shanghai", "2026-12-05 24:00", "无（不合法）", "小时越界"),
]

private func components(_ s: String) -> [Int] {
    s.split(whereSeparator: { "- :".contains($0) }).map { Int($0)! }
}

@Test(arguments: clockFaceCases)
func clockFaceToDate(zone: String, clock: String, expectedUTC: String, note: String) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: zone)!
    let c = components(clock)
    let result = ClockFace.date(year: c[0], month: c[1], day: c[2], hour: c[3], minute: c[4], calendar: cal)
    if expectedUTC.hasPrefix("无") {
        #expect(result == nil, "\(note)")
    } else {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let e = components(expectedUTC)
        #expect(result == utc.date(from: DateComponents(year: e[0], month: e[1], day: e[2], hour: e[3], minute: e[4])), "\(note)")
    }
}

@Test func nextWeeklyFireDate() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!  // 周五
    func at(_ d: Int, _ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))! }
    // 每周一三五 07:00：今天周五 7 点已过 → 下周一
    #expect(ClockFace.nextWeeklyFireDate(weekdayMask: 0b001_0101, hour: 7, minute: 0, after: now, calendar: cal) == at(7, 7, 0))
    // 每周五 15:00：今天还没到 → 今天
    #expect(ClockFace.nextWeeklyFireDate(weekdayMask: 0b001_0000, hour: 15, minute: 0, after: now, calendar: cal) == at(4, 15, 0))
    // 每周五 10:00：正好是现在，不算 → 下周五
    #expect(ClockFace.nextWeeklyFireDate(weekdayMask: 0b001_0000, hour: 10, minute: 0, after: now, calendar: cal) == at(11, 10, 0))
}

@Test func timerFireDate() {
    let start = Date(timeIntervalSince1970: 1_000_000)
    #expect(ClockFace.timerFireDate(startedAt: start, minutes: 90) == start.addingTimeInterval(5400))
}
