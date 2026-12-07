import AguCore
import Foundation

/// 四个端侧预设（第 7 版增补）。**全项目唯一一处写着预设参考音的文件名。**
/// 顺序就是声音页的显示顺序，也决定首次启动的默认声音（第一个）。
/// 参考音放在包里的 `ModelAssets/presets/`，由 `scripts/make-preset-voices.py` 生成（git 忽略）。
/// 槽位按名字匹配 Voice 行（3.3）：**改名必须写迁移**把旧行的名字一起改掉；换文件只更新 engineVoiceRef，id 不变。
enum PresetVoices {
    static let all: [(name: String, file: String)] = [
        ("御姐", "yujie.wav"), ("萝莉", "loli.wav"), ("青年", "qingnian.wav"), ("中年", "zhongnian.wav"),
    ]

    /// 参考音的文字稿。四个参考音都是照固定句**第 1 版**念的：
    /// 这里永远钉死第 1 版，**不能跟着 `MyVoiceScript.currentVersion` 走**——固定句换了版本，预设参考音念的还是这句。
    static let referenceText = MyVoiceScript.sentences[1]!
}

/// 端侧预设引擎：用 ZipVoice 零样本克隆包里的四段参考音（第 7 版增补）。
/// kind 沿用 "localModel"（原来 Kokoro 的），已有的预设 Voice 行 id 不变；VoiceCatalog 按名字匹配，
/// engineVoiceRef 自动从说话人编号换成参考音文件名。
/// 合成整个交给「我的声音」那个 ZipVoiceEngine 实例（同一个模型、同一条队列、同一套文本兜底和指标）。
final class PresetVoiceEngine: VoiceEngine, @unchecked Sendable {
    static let kind = "localModel"
    enum Failure: Error, Equatable { case badVoiceRef }

    let kindRaw = PresetVoiceEngine.kind
    private let presetsDir: URL?
    private let zipVoice: ZipVoiceEngine

    init(presetsDir: URL?, zipVoice: ZipVoiceEngine) {
        self.presetsDir = presetsDir
        self.zipVoice = zipVoice
    }

    /// 某个预设的参考音在不在
    func filePresent(_ file: String) -> Bool {
        guard let presetsDir else { return false }
        return FileManager.default.fileExists(atPath: presetsDir.appendingPathComponent(file).path)
    }

    /// ZipVoice 模型齐全时，逐个报参考音在的预设；缺文件的那个不报 → 目录把它标成 unavailable
    func builtinVoices() async -> [EngineVoice] {
        guard zipVoice.filesPresent else { return [] }
        return PresetVoices.all.enumerated().compactMap { i, p in
            filePresent(p.file) ? EngineVoice(ref: p.file, name: p.name, rank: i) : nil
        }
    }

    /// voiceRef 只能是 PresetVoices 里的文件名；失败照 ZipVoiceEngine 的原样抛（模型缺、参考音缺、念不了……）
    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio {
        guard PresetVoices.all.contains(where: { $0.file == request.voiceRef }) else { throw Failure.badVoiceRef }
        guard let presetsDir else { throw ZipVoiceEngine.Failure.sampleMissing }
        return try await zipVoice.synthesize(text: request.text, sampleURL: presetsDir.appendingPathComponent(request.voiceRef),
                                             referenceText: PresetVoices.referenceText)
    }
}
