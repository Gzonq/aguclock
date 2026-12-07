import Foundation
import Testing
@testable import AguCore

// MARK: - 词典

/// ZipVoice 的 lexicon.txt（模型文件，被 git 忽略，放在 App/ModelAssets/zipvoice/）。
/// 不在时（比如别人只拉了代码）跟真词典有关的用例跳过，其余用例用「CJK 统一汉字都算认识」照跑。
enum Lexicon {
    static let url: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // AguCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // AguCore
        .deletingLastPathComponent()   // Packages
        .deletingLastPathComponent()   // App
        .appendingPathComponent("ModelAssets/zipvoice/lexicon.txt")

    static let characters: Set<Character>? = {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ZipVoiceTextFallback.lexiconCharacters(fromLexiconText: text)
    }()

    static var present: Bool { characters != nil }

    /// 没有真词典时的近似：CJK 统一汉字基本区
    static func cjk(_ ch: Character) -> Bool {
        guard ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v)
    }
}

// MARK: - 文本兜底：7.7 的测试表

private let fallbackTable: [(String, String)] = [
    ("七点了，小王该吃2片药了", "七点了，小王该吃两片药了"),
    ("七点了，小王该跑5公里了", "七点了，小王该跑五公里了"),
    ("记得买3瓶水", "记得买三瓶水"),
    ("还有15个人没到", "还有十五个人没到"),
    ("带上120块钱", "带上一百二十块钱"),
    ("房间号是1203", "房间号是一千二百零三"),
    ("打电话给13800138000", "打电话给一三八零零一三八零零零"),
    ("第05号柜子", "第零五号柜子"),
    ("2026年的计划", "二零二六年的计划"),
    ("买3.5斤苹果", "买三点五斤苹果"),
    ("版本3.5.1", "版本三点五点一"),
    ("存了1,000块", "存了一千块"),
    ("电量还剩50%", "电量还剩百分之五十"),
    ("等3-5个人", "等三到五个人"),
    ("第2名", "第二名"),
    ("一共2000块", "一共二千块"),
    ("还有0个", "还有零个"),
    ("七点了，Tony该做PPT了", "七点了，踢欧恩歪该做屁屁踢了"),
    ("该开ＰＰＴ会了", "该开屁屁踢会了"),
    ("今天２０度", "今天二十度"),
    ("七点了，该起床了", "七点了，该起床了"),
]

/// 测试表之外、规格里写明读法的数（10、110、1010、1000）和我加的两条（第2个、半角标点）
private let extraCases: [(String, String)] = [
    ("等10分钟", "等十分钟"),
    ("走110步", "走一百一十步"),
    ("1010号", "一千零一十号"),
    ("1000米", "一千米"),
    ("第2个路口", "第二个路口"),
    ("该吃2个苹果", "该吃两个苹果"),
    ("温度是36℃", "温度是三十六摄氏度"),
    ("外面-3°C", "外面零下三摄氏度"),
    ("气温-2.5℃", "气温零下二点五摄氏度"),
    ("3:30出门", "三点三十出门"),
    ("3-5个", "三到五个"),
    ("快起床,别睡了!", "快起床，别睡了！"),
    ("起床 啦 ok", "起床啦欧开"),
]

@Suite("ZipVoice 文本兜底")
struct ZipVoiceTextFallbackTests {
    @Test("7.7 测试表（汉字都算认识）", arguments: fallbackTable + extraCases)
    func table(_ input: String, _ expected: String) throws {
        #expect(try ZipVoiceTextFallback.process(input, isKnown: Lexicon.cjk) == expected)
    }

    @Test("7.7 测试表（真词典）", .enabled(if: Lexicon.present), arguments: fallbackTable + extraCases)
    func tableWithLexicon(_ input: String, _ expected: String) throws {
        let known = Lexicon.characters!
        #expect(try ZipVoiceTextFallback.process(input, isKnown: { known.contains($0) }) == expected)
    }

    @Test("一个能念的字都不剩：抛出「念不了」", arguments: ["😀😀", "", "  ", "！？。", "@#$"])
    func cannotSpeak(_ input: String) {
        #expect(throws: ZipVoiceTextFallback.CannotSpeak()) {
            try ZipVoiceTextFallback.process(input, isKnown: Lexicon.cjk)
        }
    }

    @Test("整数读法 0 到 9999")
    func integers() {
        let cases: [(Int, String)] = [(0, "零"), (1, "一"), (10, "十"), (11, "十一"), (20, "二十"), (100, "一百"),
                                      (101, "一百零一"), (110, "一百一十"), (1000, "一千"), (1001, "一千零一"),
                                      (1010, "一千零一十"), (1100, "一千一百"), (2000, "二千"), (9999, "九千九百九十九")]
        for (n, s) in cases { #expect(ZipVoiceTextFallback.integer(n) == s, "\(n)") }
    }

    @Test("字母表、数字和单位用到的每个字都在词典里", .enabled(if: Lexicon.present))
    func readingsInLexicon() {
        let known = Lexicon.characters!
        let used = ZipVoiceTextFallback.letterReadings.values.joined() + "零一二两三四五六七八九十百千点到百分之摄氏度"
        let missing = used.filter { !known.contains($0) }
        #expect(missing.isEmpty, "词典里没有：\(missing)")
    }

    @Test("性质：随机字符串处理后要么念不了，要么每个字都在词典里或是基本标点；输出里没有数字和字母")
    func propertyCJK() {
        checkProperty(isKnown: Lexicon.cjk)
    }

    @Test("性质（真词典）", .enabled(if: Lexicon.present))
    func propertyLexicon() {
        let known = Lexicon.characters!
        checkProperty(isKnown: { known.contains($0) })
    }

    private func checkProperty(isKnown: (Character) -> Bool) {
        var rng = SplitMix64(seed: 20261205)
        let pools: [[Character]] = [
            Array("七点了小王该起床健身吃药开会喝水龘𠀀犇"),
            Array("0123456789０１２３４５６７８９"),
            Array("abcxyzABCXYZＡＢＣａｂｃ"),
            Array("%℃°-~.,，。！？、:;!?@#$&*()[]{}<>/\\|+=_ '\"\n\t％－～．"),
            ["😀", "👍🏻", "🇨🇳", "❤️", "é", "ß", "Ω", "あ", "한"],
        ]
        for _ in 0..<3000 {
            let length = Int(rng.next() % 24)
            var s = ""
            for _ in 0..<length {
                let pool = pools[Int(rng.next() % UInt64(pools.count))]
                s.append(pool[Int(rng.next() % UInt64(pool.count))])
            }
            do {
                let out = try ZipVoiceTextFallback.process(s, isKnown: isKnown)
                for ch in out {
                    #expect(isKnown(ch) || ZipVoiceTextFallback.basicPunctuation.contains(ch), "输入「\(s)」输出「\(out)」含「\(ch)」")
                    #expect(!(ch.isASCII && (ch.isNumber || ch.isLetter)), "输入「\(s)」输出「\(out)」")
                }
            } catch {
                #expect(error is ZipVoiceTextFallback.CannotSpeak)
            }
        }
    }
}

/// 固定种子的伪随机数（性质测试可复现）
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - 样本版本和固定句

@Suite("我的声音：固定句与样本版本")
struct MyVoiceScriptTests {
    @Test("新文件名带当前版本，能按文件名取回固定句")
    func roundTrip() {
        let name = MyVoiceScript.newFileName()
        #expect(name.hasPrefix("v\(MyVoiceScript.currentVersion)-"))
        #expect(name.hasSuffix(".wav"))
        #expect(MyVoiceScript.version(ofFileName: name) == MyVoiceScript.currentVersion)
        #expect(MyVoiceScript.sentence(forFileName: name) == MyVoiceScript.currentSentence)
    }

    @Test("认不出的版本或形状：返回 nil", arguments: ["v99-abc.wav", "abc.wav", "v-abc.wav", "vx-abc.wav", "v1-abc.caf", "v1abc.wav"])
    func unknown(_ name: String) {
        #expect(MyVoiceScript.sentence(forFileName: name) == nil)
    }

    @Test("每个版本的固定句 20 到 22 个字")
    func length() {
        for (_, s) in MyVoiceScript.sentences {
            let count = s.filter { !ZipVoiceTextFallback.basicPunctuation.contains($0) }.count
            #expect((20...22).contains(count), "\(s)")
        }
    }

    @Test("固定句的每个字都在词典里（它是 ZipVoice 的参考文字稿）", .enabled(if: Lexicon.present))
    func sentencesInLexicon() {
        let known = Lexicon.characters!
        for (_, s) in MyVoiceScript.sentences {
            #expect(s.allSatisfy { known.contains($0) || ZipVoiceTextFallback.basicPunctuation.contains($0) }, "\(s)")
        }
    }
}
