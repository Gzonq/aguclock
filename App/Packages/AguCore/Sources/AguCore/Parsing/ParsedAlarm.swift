/// 解析器的输入上下文与输出结果（第 5.2 节）。
import Foundation

/// 只注入这两样。解析器不读系统时钟，日历在内部自建（公历，一周从周一开始）。
public struct ParseContext {
    public var now: Date
    public var timeZone: TimeZone

    public init(now: Date, timeZone: TimeZone) {
        self.now = now
        self.timeZone = timeZone
    }
}

public enum ParseFlag: String, Hashable, Sendable {
    case ampmGuessed, timeGuessed, dateGuessed, noTime, pastTime, invalidDateTime, durationOutOfRange, unrecognized
}

/// 原句里被认出的片段，给界面高亮。range 是原句的字符（Character）下标。
public struct ParsedSpan: Equatable, Sendable {
    public enum Kind: Sendable { case time, task }
    public var range: Range<Int>
    public var kind: Kind
}

/// 已经认出的分量。schedule 为空时也保留，给确认卡预填。
public struct ParsedParts: Equatable, Sendable {
    public var year: Int?, month: Int?, day: Int?
    /// 日期是用户明说的，还是按「下一个该钟点」推的
    public var dateIsExplicit = false
    public var weekdayMask: Int?
    /// 换算后的钟点
    public var hour: Int?, minute: Int?
    /// 认出的时长（可能超出范围）
    public var timerMinutes: Int?
}

public struct ParsedAlarm: Equatable, Sendable {
    /// 只有完整且合法时才非空
    public var schedule: DraftSchedule?
    public var parts: ParsedParts
    public var task: String?
    public var flags: Set<ParseFlag>
    public var spans: [ParsedSpan]
}
