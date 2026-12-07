/// 闹钟模板里的 {时间}（第 6.2 节）：从两个整数直接生成，永远用 12 小时口语读法。
public enum TimeSpeech {
    public static func phrase(hour: Int, minute: Int) -> Phrase {
        let prefix: String
        switch hour {
        case 0: prefix = "半夜"
        case 1...4: prefix = "凌晨"
        case 5...11: prefix = ""
        case 12: prefix = "中午"
        case 13...17: prefix = "下午"
        default: prefix = "晚上"
        }
        let h12 = hour % 12 == 0 ? 12 : hour % 12

        let displayMinute: String, spokenMinute: String
        switch minute {
        case 0: (displayMinute, spokenMinute) = ("", "")
        case 30: (displayMinute, spokenMinute) = ("半", "半")
        case 1...9: (displayMinute, spokenMinute) = ("零\(minute)分", "零\(ChineseNumber.hanzi(minute))分")
        default: (displayMinute, spokenMinute) = ("\(minute)分", "\(ChineseNumber.hanzi(minute))分")
        }
        return Phrase(
            display: "\(prefix)\(h12)点\(displayMinute)",
            spoken: "\(prefix)\(ChineseNumber.hanzi(h12, twoAsLiang: true))点\(spokenMinute)"
        )
    }
}
