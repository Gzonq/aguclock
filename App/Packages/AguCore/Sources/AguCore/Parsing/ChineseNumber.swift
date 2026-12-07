/// 中文数字与整数互转（第 5.2 节记号 N、第 6 章朗读写法）。
import Foundation

public enum ChineseNumber {
    private static let digits: [Character: Int] = [
        "零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9,
    ]
    private static let hanziDigits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]

    /// 阿拉伯数字串或中文数字（0 到 99，「两」= 2）转成整数；认不出或溢出返回 nil。
    public static func value(_ text: some StringProtocol) -> Int? {
        if !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) { return Int(text) }
        let chars = Array(text)
        if let ten = chars.firstIndex(of: "十") {
            let tensPart = chars[..<ten], unitsPart = chars[(ten + 1)...]
            guard tensPart.count <= 1, unitsPart.count <= 1 else { return nil }
            let tens = tensPart.isEmpty ? 1 : digits[tensPart.first!]
            let units = unitsPart.isEmpty ? 0 : digits[unitsPart.first!]
            guard let tens, let units, tens >= 1 else { return nil }
            return tens * 10 + units
        }
        // 「零五」这类（8点零五）按个位读
        if chars.count == 2, chars[0] == "零" { return digits[chars[1]] }
        guard chars.count == 1 else { return nil }
        return digits[chars[0]]
    }

    /// 0 到 99 的整数写成汉字；超出范围退回阿拉伯数字。
    /// twoAsLiang 为 true 时单独的 2 写「两」（两点、两小时），复合数里的 2 始终写「二」。
    public static func hanzi(_ n: Int, twoAsLiang: Bool = false) -> String {
        guard (0...99).contains(n) else { return String(n) }
        if n == 2 && twoAsLiang { return "两" }
        if n < 10 { return hanziDigits[n] }
        let tens = n / 10, units = n % 10
        return (tens == 1 ? "" : hanziDigits[tens]) + "十" + (units == 0 ? "" : hanziDigits[units])
    }
}
