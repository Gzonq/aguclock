/// 手写整句的朗读文本（第 6.4 节）：只把白名单里的数字写法逐字转成汉字。
/// 不加、不删、不改时段词，不改 24 小时制；白名单之外的数字原样留给引擎。
import Foundation

public enum SpokenTextNormalizer {
    public static func normalize(_ text: String) -> String {
        var s = text
        // H:MM → H点M分；:00 → H点
        s = replace(s, "([0-9]+):([0-9]{2})(?![0-9])") { g in
            guard let h = Int(g[1]), let m = Int(g[2]), (0...23).contains(h), (0...59).contains(m) else { return nil }
            return hour(h) + "点" + (m == 0 ? "" : minute(m))
        }
        // H点M分、H点0M分
        s = replace(s, "([0-9]+)点([0-9]+)分") { g in
            guard let h = Int(g[1]), let m = Int(g[2]), (0...23).contains(h), (1...59).contains(m) else { return nil }
            return hour(h) + "点" + minute(m)
        }
        // H点、H点半（「半」本来就是汉字，不用动）；「H点0分 / H点00分」不在白名单，整段原样
        s = replace(s, "([0-9]+)点(?!0+分)") { g in
            guard let h = Int(g[1]), (0...23).contains(h) else { return nil }
            return hour(h) + "点"
        }
        // M月D号、M月D日：2 写「二」
        s = replace(s, "([0-9]+)月([0-9]+)([号日])") { g in
            guard let mo = Int(g[1]), let d = Int(g[2]), (1...12).contains(mo), (1...31).contains(d) else { return nil }
            return ChineseNumber.hanzi(mo) + "月" + ChineseNumber.hanzi(d) + g[3]
        }
        // N个半小时、N分钟、N小时：单独的 2 写「两」
        s = replace(s, "([0-9]+)(个半小时|分钟|小时)") { g in
            guard let n = Int(g[1]), (0...99).contains(n) else { return nil }
            return ChineseNumber.hanzi(n, twoAsLiang: true) + g[2]
        }
        return s
    }

    private static func hour(_ h: Int) -> String { ChineseNumber.hanzi(h, twoAsLiang: true) }
    private static func minute(_ m: Int) -> String { (m < 10 ? "零" : "") + ChineseNumber.hanzi(m) + "分" }

    /// 逐个替换匹配；transform 拿到各捕获组文本（下标 0 是整段），返回 nil 表示不在白名单内、原样保留。
    /// 数字左边紧挨数字、小数点或「第」的不算（2.5小时、第2点）。Swift Regex 不支持后顾，所以在这里查。
    private static func replace(_ s: String, _ pattern: String, _ transform: ([String]) -> String?) -> String {
        s.replacing(try! Regex(pattern)) { match in
            let groups = match.output.map { $0.substring.map(String.init) ?? "" }
            if match.range.lowerBound > s.startIndex, "0123456789.第".contains(s[s.index(before: match.range.lowerBound)]) {
                return groups[0]
            }
            return transform(groups) ?? groups[0]
        }
    }
}
