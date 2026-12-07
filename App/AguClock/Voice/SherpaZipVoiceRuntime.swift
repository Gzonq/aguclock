import Foundation
import SherpaOnnx

/// 真机用的底层：sherpa-onnx 2.0.3 的 ZipVoice（7.7）。只做参数翻译，判断「句柄为空、采样数为 0」在引擎里。
/// 配置照协调者在 Mac 上验证过的写法：tokens、encoder、decoder、vocoder、lexicon 五项；
/// **不传 data_dir**（2.0.0 起被忽略）、**不传任何规则文件**。
struct SherpaZipVoiceRuntime: ZipVoiceRuntime {
    func load(modelDir: URL, threads: Int) -> ZipVoiceModel? {
        func path(_ name: String) -> String { modelDir.appendingPathComponent(name).path }
        let tokens = path(ZipVoiceFiles.tokens)
        let encoder = path(ZipVoiceFiles.encoder)
        let decoder = path(ZipVoiceFiles.decoder)
        let vocoder = path(ZipVoiceFiles.vocoder)
        let lexicon = path(ZipVoiceFiles.lexicon)
        // 配置里的 C 字符串指向这些 String 的存储或自动释放池里的副本：建句柄之前它们必须都还活着
        return withExtendedLifetime([tokens, encoder, decoder, vocoder, lexicon]) {
            autoreleasepool { () -> ZipVoiceModel? in
                let zipvoice = sherpaOnnxOfflineTtsZipvoiceModelConfig(tokens: tokens, encoder: encoder, decoder: decoder,
                                                                       vocoder: vocoder, lexicon: lexicon)
                let modelConfig = sherpaOnnxOfflineTtsModelConfig(numThreads: threads, debug: 0, zipvoice: zipvoice)
                var config = sherpaOnnxOfflineTtsConfig(model: modelConfig, maxNumSentences: 1)
                let wrapper = SherpaOnnxOfflineTtsWrapper(config: &config)
                guard wrapper.tts != nil else { return nil }
                return SherpaZipVoiceModel(wrapper: wrapper)
            }
        }
    }
}

private final class SherpaZipVoiceModel: ZipVoiceModel {
    private let wrapper: SherpaOnnxOfflineTtsWrapper

    init(wrapper: SherpaOnnxOfflineTtsWrapper) { self.wrapper = wrapper }

    var sampleRate: Int { Int(wrapper.sampleRate) }

    func generate(text: String, referenceAudio: [Float], referenceSampleRate: Int, referenceText: String, numSteps: Int) -> [Float] {
        autoreleasepool {
            let config = SherpaOnnxGenerationConfigSwift(referenceAudio: referenceAudio, referenceSampleRate: referenceSampleRate,
                                                         referenceText: referenceText, numSteps: numSteps)
            return wrapper.generateWithConfig(text: text, config: config, callback: nil, arg: nil).samples
        }
    }
}
