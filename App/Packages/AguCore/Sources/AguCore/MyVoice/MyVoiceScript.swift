/// 「我的声音」的固定句和样本版本（7.7）。
///
/// 录样本时屏幕上给一句固定的话，用户照着念，这句话就是 ZipVoice 要的参考文字稿。
/// 样本文件名是 `v<版本>-<uuid>.wav`，合成时按文件名里的版本取对应的句子。
///
/// **固定句只要改一个字，就必须换新的版本号，旧版本的句子留在表里**（不变量 21）：
/// 否则旧样本的文字稿对不上，合成质量会变差而且没人知道为什么。
import Foundation

public enum MyVoiceScript {
    /// 版本 → 固定句。20 到 22 个字，正常语速念完约 4 到 5 秒，不带任何人名和称呼。
    public static let sentences: [Int: String] = [
        1: "今天天气真不错，吃完早饭我想到楼下的公园里走走。",
    ]

    /// 新录的样本用这个版本
    public static let currentVersion = 1

    public static var currentSentence: String { sentences[currentVersion]! }

    /// 新样本的文件名：v<版本>-<uuid>.wav
    public static func newFileName(version: Int = currentVersion, id: UUID = UUID()) -> String {
        "v\(version)-\(id.uuidString).wav"
    }

    /// 文件名里的版本号；不是 `v<数字>-….wav` 的形状返回 nil
    public static func version(ofFileName name: String) -> Int? {
        guard name.hasPrefix("v"), name.hasSuffix(".wav"), let dash = name.firstIndex(of: "-") else { return nil }
        let digits = name[name.index(after: name.startIndex)..<dash]
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    /// 按文件名里的版本取固定句；版本认不出（比如装了旧版 App）返回 nil → 这个声音不可用，要重录
    public static func sentence(forFileName name: String) -> String? {
        version(ofFileName: name).flatMap { sentences[$0] }
    }
}
