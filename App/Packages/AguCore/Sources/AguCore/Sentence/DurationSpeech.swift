/// 倒计时模板里的 {时长}（第 6.3 节）：从分钟数生成。单独的 2 读「两」，复合数里的 2 读「二」。
public enum DurationSpeech {
    /// minutes：1 到 1440
    public static func phrase(minutes: Int) -> Phrase {
        func say(_ n: Int) -> String { ChineseNumber.hanzi(n, twoAsLiang: true) }
        let hours = minutes / 60, rest = minutes % 60
        if minutes == 30 { return Phrase(display: "半小时", spoken: "半小时") }
        if hours == 0 { return Phrase(display: "\(minutes)分钟", spoken: "\(say(minutes))分钟") }
        if rest == 0 { return Phrase(display: "\(hours)小时", spoken: "\(say(hours))小时") }
        if rest == 30 { return Phrase(display: "\(hours)个半小时", spoken: "\(say(hours))个半小时") }
        return Phrase(display: "\(hours)小时\(rest)分钟", spoken: "\(say(hours))小时\(say(rest))分钟")
    }
}
