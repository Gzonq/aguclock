import SwiftUI

/// 设置 → 开源许可与致谢（7.7「许可」）。仓库的 MIT 只管代码；模型权重各有各的许可。
struct LicensesView: View {
    var body: some View {
        List {
            Section {
                Text("本 App 的代码以 MIT 许可开源。下面这些模型和库各有自己的许可，MIT 管不到它们。")
            }
            Section("sherpa-onnx") {
                Text("端侧语音合成的运行库（k2-fsa）。Apache-2.0 许可。")
            }
            Section("四个预设声音") {
                Text("四个预设声音的参考音是用 Breeze TTS 2（BreezeBlue）按文字描述合成的。Breeze TTS 2 仅限研究与非商用。")
                Text("再由 ZipVoice 在手机上照着参考音念出闹钟的话，所以同样**不能商用**。")
            }
            Section("ZipVoice（「我的声音」和四个预设声音）") {
                Text("ZipVoice distill 中文模型（k2-fsa）。")
                Text("Vocos 24kHz 声码器：MIT 许可。")
                Text("ZipVoice 的模型权重是 CC BY-NC 4.0 许可：可以使用、可以转给别人，但**不能商用**，并要注明出处。带着这份权重的 App 不能售卖。")
            }
        }
        .navigationTitle("开源许可与致谢")
    }
}
