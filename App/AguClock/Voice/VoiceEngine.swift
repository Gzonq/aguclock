import Foundation

/// 值类型快照：交给引擎的只有这些（7.1）。
struct SynthesisRequest: Sendable {
    var text: String
    var voiceRef: String
}

/// tmp/agu/ 下的临时文件。
struct RawAudio: Sendable {
    var fileURL: URL
}

/// 引擎内置的一个声音。rank 越小越好（系统声音：premium < enhanced < default）。
struct EngineVoice: Equatable, Sendable {
    var ref: String
    var name: String
    var rank: Int
}

/// 「给文字，还一段音频」（7.1）。纪律：只写自己的临时文件；被取消时立刻抛 CancellationError；只收值、只还值。
protocol VoiceEngine: AnyObject {
    var kindRaw: String { get }
    func builtinVoices() async -> [EngineVoice]
    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio
}

/// 按 Voice.engineKindRaw 取引擎。现有系统声音、端侧预设和「我的声音」（B5 再注册云端克隆）。
struct VoiceEngineRegistry {
    var engines: [String: VoiceEngine]

    func engine(for kindRaw: String) -> VoiceEngine? { engines[kindRaw] }
    var system: VoiceEngine? { engines[SystemVoiceEngine.kind] }
}
