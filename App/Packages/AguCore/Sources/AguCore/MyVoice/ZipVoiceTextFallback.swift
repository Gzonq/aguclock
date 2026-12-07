/// 「我的声音」（ZipVoice）的文本兜底（7.7）：进 ZipVoice 之前，文本里只能留下它念得出来的字。
///
/// 实测：ZipVoice 的词典是纯中文的，遇到不认识的字符会**整段吞掉、不报错**（「7点了」念成「点了」）。
/// 所以把数字转成汉字、字母逐个换成中文读音、其余不认识的字符去掉。只有 ZipVoice（「我的声音」和端侧预设）用它；
/// 系统声音仍拿原样的文本自己读，`SpokenTextNormalizer` 的白名单规矩不动。
///
/// 处理顺序本身是规格：全角折半角 → 千分位 → 确定读法的符号 → 小数点 → 数字 → 字母 → 去掉不认识的 → 一个能念的都不剩就抛错。
import Foundation

public enum ZipVoiceTextFallback {
    /// 「这句话念不了」：处理后一个能念的字都不剩（比如整句是表情符号）
    public struct CannotSpeak: Error, Equatable { public init() {} }

    /// 去掉不认识的字符之后允许留下的几个基本标点
    public static let basicPunctuation: Set<Character> = ["，", "。", "！", "？", "、"]

    /// 字母的中文读音（不分大小写，逐个念）。表里用的每个字都要在词典里（单测校验）。
    public static let letterReadings: [Character: String] = [
        "A": "诶", "B": "比", "C": "西", "D": "迪", "E": "伊", "F": "艾弗", "G": "吉",
        "H": "艾尺", "I": "艾", "J": "杰", "K": "开", "L": "艾勒", "M": "艾姆",
        "N": "恩", "O": "欧", "P": "屁", "Q": "丘", "R": "阿尔", "S": "艾斯", "T": "踢",
        "U": "优", "V": "维", "W": "达不溜", "X": "艾克斯", "Y": "歪", "Z": "贼",
    ]

    /// 单独一个 2 后面紧跟这些量词时写「两」
    public static let measureWords = ["个", "片", "次", "杯", "瓶", "碗", "块", "斤", "天", "位", "条", "张",
                                      "本", "件", "颗", "粒", "包", "公里", "分钟", "小时"]

    private static let hanziDigits: [Character] = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]

    /// isKnown：这个字在 ZipVoice 的词典里（App 里由 lexicon.txt 的单字键集合提供）。
    public static func process(_ text: String, isKnown: (Character) -> Bool) throws -> String {
        var s = foldFullWidth(Array(text))
        s = removeThousandsSeparators(s)
        s = readSymbols(s)
        s = readDecimals(s)
        s = readNumbers(s)
        s = readLetters(s)
        let out = keepSpeakable(s, isKnown: isKnown)
        guard out.contains(where: { !basicPunctuation.contains($0) }) else { throw CannotSpeak() }
        return String(out)
    }

    /// lexicon.txt 里的单字键（每行第一列；只收一个字的那些）
    public static func lexiconCharacters(fromLexiconText text: String) -> Set<Character> {
        var set = Set<Character>()
        for line in text.split(whereSeparator: \.isNewline) {
            guard let key = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first, key.count == 1 else { continue }
            set.insert(key.first!)
        }
        return set
    }

    // MARK: - 1. 全角折半角

    /// 全角的数字、字母，以及 ％ － ～ ． 这几个符号。中文标点（，！？）不折：它们本来就要留下。
    private static func foldFullWidth(_ s: [Character]) -> [Character] {
        s.map { ch in
            guard ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value else { return ch }
            let isDigitOrLetter = (0xFF10...0xFF19).contains(v) || (0xFF21...0xFF3A).contains(v) || (0xFF41...0xFF5A).contains(v)
            let isSymbol = [0xFF05, 0xFF0D, 0xFF5E, 0xFF0E].contains(v)   // ％ － ～ ．
            guard isDigitOrLetter || isSymbol, let half = Unicode.Scalar(v - 0xFEE0) else { return ch }
            return Character(half)
        }
    }

    // MARK: - 2. 千分位

    /// 数字中间的千分位逗号去掉：逗号前是数字、后面恰好 3 位数字再接非数字（1,000 → 1000）
    private static func removeThousandsSeparators(_ s: [Character]) -> [Character] {
        var out: [Character] = []
        for i in s.indices {
            if s[i] == ",", i > 0, isDigit(s[i - 1]) {
                let next3 = (1...3).allSatisfy { i + $0 < s.count && isDigit(s[i + $0]) }
                let afterIsDigit = i + 4 < s.count && isDigit(s[i + 4])
                if next3 && !afterIsDigit { continue }
            }
            out.append(s[i])
        }
        return out
    }

    // MARK: - 3. 确定读法的符号

    /// N% → 百分之N；℃、°C → 摄氏度；两段数字之间的 - 或 ~ → 到
    private static func readSymbols(_ s: [Character]) -> [Character] {
        var out: [Character] = []
        var i = 0
        while i < s.count {
            let ch = s[i]
            if ch == "%" {
                // 往回找紧挨着的数字（可带小数点），挪到「百分之」后面
                var j = out.count
                while j > 0, isDigit(out[j - 1]) || out[j - 1] == "." { j -= 1 }
                if j < out.count, isDigit(out[j]) {
                    let number = Array(out[j...])
                    out.removeSubrange(j...)
                    out += Array("百分之") + number
                    i += 1
                    continue
                }
            } else if ch == "℃" {
                out += Array("摄氏度"); i += 1; continue
            } else if ch == "°", i + 1 < s.count, s[i + 1] == "C" || s[i + 1] == "c" {
                out += Array("摄氏度"); i += 2; continue
            } else if ch == "-" || ch == "~", let prev = out.last, isDigit(prev), i + 1 < s.count, isDigit(s[i + 1]) {
                out.append("到"); i += 1; continue
            } else if ch == "-", out.last.map({ !isDigit($0) }) ?? true, isTemperature(s, from: i + 1) {
                out += Array("零下"); i += 1; continue                 // -3°C → 零下三摄氏度
            } else if ch == ":", let prev = out.last, isDigit(prev), i + 2 < s.count, isDigit(s[i + 1]), isDigit(s[i + 2]),
                      i + 3 >= s.count || !isDigit(s[i + 3]) {
                out.append("点"); i += 1; continue                    // 3:30 → 3点30 → 三点三十
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    /// 从 i 开始是「数字（可带小数）+ ℃ 或 °C」
    private static func isTemperature(_ s: [Character], from i: Int) -> Bool {
        var j = i
        guard j < s.count, isDigit(s[j]) else { return false }
        while j < s.count, isDigit(s[j]) || s[j] == "." { j += 1 }
        guard j < s.count else { return false }
        if s[j] == "℃" { return true }
        return s[j] == "°" && j + 1 < s.count && (s[j + 1] == "C" || s[j + 1] == "c")
    }

    // MARK: - 4. 小数点

    /// 两段数字之间的每一个点都读「点」，点后面那段逐位读（3.5 → 3点五；3.5.1 → 3点五点一）。点前那段留给第 5 步。
    private static func readDecimals(_ s: [Character]) -> [Character] {
        var out: [Character] = []
        var i = 0
        while i < s.count {
            guard isDigit(s[i]) else { out.append(s[i]); i += 1; continue }
            while i < s.count, isDigit(s[i]) { out.append(s[i]); i += 1 }      // 点前那段原样
            while i + 1 < s.count, s[i] == ".", isDigit(s[i + 1]) {
                out.append("点")
                i += 1
                while i < s.count, isDigit(s[i]) { out.append(hanziDigits[Int(String(s[i]))!]); i += 1 }
            }
        }
        return out
    }

    // MARK: - 5. 数字

    private static func readNumbers(_ s: [Character]) -> [Character] {
        var out: [Character] = []
        var i = 0
        while i < s.count {
            guard isDigit(s[i]) else { out.append(s[i]); i += 1; continue }
            var j = i
            while j < s.count, isDigit(s[j]) { j += 1 }
            let run = Array(s[i..<j])
            let rest = String(s[j...])
            if run.count == 4, rest.hasPrefix("年") {
                out += digitwise(run)                                   // 2026年 → 二零二六年
            } else if (run.count > 1 && run[0] == "0") || run.count > 4 {
                out += digitwise(run)                                   // 05 → 零五；手机号逐位读
            } else {
                let n = Int(String(run))!
                let afterOrdinal = i > 0 && s[i - 1] == "第"           // 第2个 → 第二个，不是「第两个」
                if n == 2, !afterOrdinal, measureWords.contains(where: { rest.hasPrefix($0) }) {
                    out.append("两")
                } else {
                    out += Array(integer(n))
                }
            }
            i = j
        }
        return out
    }

    private static func digitwise(_ run: [Character]) -> [Character] {
        run.map { hanziDigits[Int(String($0))!] }
    }

    /// 0 到 9999 的整数读法：10 → 十；110 → 一百一十；1010 → 一千零一十；2000 → 二千
    static func integer(_ n: Int) -> String {
        guard n > 0 else { return "零" }
        let units = ["千", "百", "十", ""]
        let digits = [n / 1000 % 10, n / 100 % 10, n / 10 % 10, n % 10]
        var out = ""
        var started = false
        var pendingZero = false
        for (k, d) in digits.enumerated() {
            if d == 0 {
                if started { pendingZero = true }
                continue
            }
            if pendingZero { out.append("零") }
            out.append(hanziDigits[d])
            out += units[k]
            started = true
            pendingZero = false
        }
        if (10...19).contains(n) { out.removeFirst() }   // 十五，不是「一十五」
        return out
    }

    // MARK: - 6. 字母

    private static func readLetters(_ s: [Character]) -> [Character] {
        s.flatMap { ch -> [Character] in
            guard ch.isASCII, ch.isLetter, let reading = letterReadings[Character(ch.uppercased())] else { return [ch] }
            return Array(reading)
        }
    }

    // MARK: - 7. 去掉不认识的

    /// 半角标点先换成对应的中文标点（不然会被当成不认识的字符去掉，句子里的停顿就没了），
    /// 然后只留词典认识的字和几个基本标点。
    private static func keepSpeakable(_ s: [Character], isKnown: (Character) -> Bool) -> [Character] {
        let punct: [Character: Character] = [",": "，", ";": "，", ":": "，", "；": "，", "：": "，",
                                             "!": "！", "?": "？", ".": "。"]
        return s.compactMap { raw in
            let ch = punct[raw] ?? raw
            if basicPunctuation.contains(ch) || isKnown(ch) { return ch }
            return nil
        }
    }

    private static func isDigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" && ch.isASCII }
}
