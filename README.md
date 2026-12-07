# 阿古闹钟（aguclock）

一个**会说话的 iPhone 闹钟**。到点了，它不是只响铃，而是用你选的声音把要做的事说出来，比如「七点了，该起床健身了」。声音可以选内置的四个预设，也可以录一句你自己的话，让闹钟用「你的声音」说话。闹钟走苹果的 AlarmKit，手机静音、锁屏时也会响。所有语音合成和语音识别都在手机上完成，不联网、不上传。

> 这是个人自用起步的开源项目，没有上架 App Store。要用它，需要一台 Mac 自己编译装到手机上。下面一步步写清楚了。

## 能做什么

- **到点说话**：闹钟响时，用你选的声音念出提醒（称呼 + 时间 + 要做的事）。
- **静音也响**：用的是 iOS 26 的 AlarmKit（系统级闹钟），静音模式、锁屏都会响，和系统自带闹钟一样全屏提醒。
- **三种闹钟**：只响一次（指定日期）、每周重复、倒计时。
- **按住说一句就设好**：按住首页的按钮说「明早7点叫我起床」，它听懂后给你一张确认卡，确认就设好。识别在手机本地完成。
- **也能手动建**：右上角「＋」手动新建闹钟或倒计时。
- **能改**：列表里的闹钟点进去可以编辑。
- **五种声音**：四个预设声音（御姐、萝莉、青年、中年）+「我的声音」（照着屏幕念一句约 4 秒的话，就能克隆你的声音）。另外也能选 iOS 系统自带的中文声音。
- **全部离线**：语音合成用 sherpa-onnx + ZipVoice 模型在手机上跑；App 代码里没有任何联网请求。

> 还没做的：Siri/快捷指令、云端克隆。设计文档（`docs/MVP设计_fable.md`）里提到的这些，目前代码里都没有。

## 你需要准备

| 东西 | 要求 |
|---|---|
| iPhone | **iOS 26.1 或更新**（设置 → 通用 → 关于本机 看版本）。AlarmKit 只有 iOS 26 起才有 |
| Mac | 能装 Xcode 26 以上的 macOS。**作者用的是 macOS 26 + Xcode 27.2**；更老的 Xcode（最低理论上 26.1）没测过 |
| Apple ID | **免费的就行**，不用付 99 美元开发者会员（免费的有限制，见后文） |
| Homebrew + XcodeGen | 工程文件由 XcodeGen 生成。没装 Homebrew 先去 <https://brew.sh> 装，然后 `brew install xcodegen` |
| 数据线 | 第一次装要把手机连到 Mac |
| （可选）Apple Silicon 的 Mac + Python | 只有自己生成四个预设声音时才需要，见第 3 步 |

## 安装步骤

### 第 1 步：下载代码

```bash
git clone https://github.com/Gzonq/aguclock.git
cd aguclock
```

### 第 2 步：填你自己的签名信息

```bash
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

用文本编辑器打开 `Config/Local.xcconfig`，改两处：

1. `DEVELOPMENT_TEAM`：你的团队 ID（10 位字母数字）。
2. `APP_BUNDLE_ID`：把 `com.yourname.aguclock.app` 里的 `yourname` 换成你自己的（免费账号要求包名全世界唯一）。

**团队 ID 怎么找：**

- 先打开 Xcode → 设置（Settings）→ Accounts，点左下角 ＋ 登录你的 Apple ID。
- 然后任选一种：
  - **终端查**（前提是 Xcode 已经给你建过开发证书；没建过就先在 Accounts 里选中你的账号 → Manage Certificates → ＋ → Apple Development）：
    ```bash
    security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
    ```
    输出里 `OU=` 后面那 10 位就是团队 ID。
  - **Xcode 里查**：做完第 4 步打开工程后，在 Signing & Capabilities 的 Team 下拉里选你的账号（Personal Team），再到 Build Settings 搜 `Development Team`，能看到那串 ID。把它抄进 `Local.xcconfig`，以后重新生成工程也不会丢。

`Local.xcconfig` 已被 git 忽略，不会被提交。

### 第 3 步：准备语音模型（可选，但强烈建议）

模型文件太大，不放在仓库里。**不放模型也能编译、能用**，只是只剩 iOS 系统自带的声音，没有四个预设声音和「我的声音」。

一共两组文件：

#### 3a. ZipVoice 模型（5 个文件，约 190MB）→ `App/ModelAssets/zipvoice/`

「我的声音」和四个预设声音都靠它。从 sherpa-onnx 的 GitHub Releases 下载：

```bash
mkdir -p App/ModelAssets/zipvoice
cd App/ModelAssets/zipvoice

# 1）ZipVoice 模型压缩包，解压后取其中 4 个文件
curl -L -C - -O https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2
tar xjf sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2
cp sherpa-onnx-zipvoice-distill-int8-zh-en-emilia/{encoder.int8.onnx,decoder.int8.onnx,lexicon.txt,tokens.txt} .

# 2）声码器
curl -L -C - -O https://github.com/k2-fsa/sherpa-onnx/releases/download/vocoder-models/vocos_24khz.onnx

# 删掉压缩包和解压出来的文件夹（不删的话也会被打进 App 包，白白变大）
rm -rf sherpa-onnx-zipvoice-distill-int8-zh-en-emilia sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2
cd ../../..
```

最后这个文件夹里应该正好是：`encoder.int8.onnx`、`decoder.int8.onnx`、`lexicon.txt`、`tokens.txt`、`vocos_24khz.onnx`。

> 国内下 GitHub 很慢：`curl -C -` 可以断点续传，断了重跑同一条命令接着下。

#### 3b. 四个预设声音的参考音（4 个 wav）→ `App/ModelAssets/presets/`

文件名：`yujie.wav`、`loli.wav`、`qingnian.wav`、`zhongnian.wav`。仓库不提供这 4 个文件，要你自己用 `scripts/make-preset-voices.py` 生成。它用 Breeze TTS 2 按文字描述「设计」出四个声音，各念一句固定的话当参考音；App 再用 ZipVoice 照着参考音说话。

要求：**Apple Silicon（M 系列芯片）的 Mac**（用的是苹果的 MLX 框架），以及一个能装 `mlx-audio` 的 Python（建议 3.10 或更新；macOS 自带的老版本 Python 可能装不上）。

```bash
# 建一个独立的 Python 环境，装 mlx-audio
python3 -m venv .venv
.venv/bin/pip install mlx-audio

# 先下载一次模型 mlx-community/Breeze-TTS-2-mlx（脚本默认离线运行，不会自己下）
.venv/bin/pip install -U "huggingface_hub[cli]"
.venv/bin/huggingface-cli download mlx-community/Breeze-TTS-2-mlx
#   国内访问 Hugging Face 慢，可以走镜像：
#   HF_ENDPOINT=https://hf-mirror.com .venv/bin/huggingface-cli download mlx-community/Breeze-TTS-2-mlx

# 生成 4 个参考音到 App/ModelAssets/presets/
.venv/bin/python scripts/make-preset-voices.py
```

想先试听再决定：`.venv/bin/python scripts/make-preset-voices.py <别的目录>`。

**不想折腾这一步也行**：缺哪个参考音，App 里那个预设就显示「不可用」，其余照常；只要 3a 的 ZipVoice 在，「我的声音」照样能用。

#### 3c. 校验

```bash
scripts/fetch-models.sh
```

这个脚本**只校验、不下载**：检查 ZipVoice 5 个文件的 SHA-256 对不对、4 个参考音在不在，缺了会打印下载地址。缺东西不算失败。

### 第 4 步：生成 Xcode 工程

```bash
cd App
xcodegen generate
cd ..
```

会生成 `App/AguClock.xcodeproj`（被 git 忽略）。以后改了 `Config/Local.xcconfig` 或拉了新代码，重跑一次这条命令就行。

### 第 5 步：装到手机

**用 Xcode（推荐新手）：**

1. 手机用数据线连 Mac，手机上点「信任这台电脑」。
2. 双击打开 `App/AguClock.xcodeproj`。
3. 第一次打开 Xcode 会去 GitHub 下载 sherpa-onnx 依赖（二进制约 55MB），国内可能很慢，耐心等左侧 Package Dependencies 转完。
4. 顶部设备选你的 iPhone，scheme 选 `AguClock`，点 ▶︎ 运行。
5. 如果提示签名问题：确认第 2 步的团队 ID 和包名填对了、重跑了第 4 步。

**用命令行（会用终端的话）：**

```bash
# 查手机的 UDID（括号里那串）
xcrun xctrace list devices

# 编译（第一次会下载 sherpa-onnx，存到 App/.spm-cache，之后复用）
xcodebuild -project App/AguClock.xcodeproj -scheme AguClock -configuration Debug \
  -destination 'id=<你的UDID>' -allowProvisioningUpdates \
  -clonedSourcePackagesDirPath App/.spm-cache -derivedDataPath build build

# 安装
xcrun devicectl device install app --device <你的UDID> build/Build/Products/Debug-iphoneos/AguClock.app
```

### 第 6 步：手机上的设置（第一次装才需要）

1. **打开开发者模式**：设置 → 隐私与安全性 → 开发者模式 → 打开（会重启）。这个开关要手机先连过一次 Xcode 才会出现。
2. **信任开发者**：第一次点开 App 会提示「不受信任的开发者」。去 设置 → 通用 → VPN与设备管理，点你的 Apple ID → 信任。
3. **允许闹钟权限**：打开 App，按提示允许「闹钟」权限。没允许的话所有闹钟都不会响（设置页能看到状态，也能跳去系统设置打开）。
4. 用按住说话时，按提示允许**麦克风**和**语音识别**；录「我的声音」时也要麦克风。

## 免费 Apple ID 的限制

- **7 天过期**：用免费账号签名的 App，7 天后就打不开了。到时候手机连上 Mac，在 Xcode 里再点一次 ▶︎（或重跑第 5 步的命令）就行，覆盖安装，App 里的闹钟和声音会保留。
- **签名过期后已经设好的闹钟还响不响**：作者还没验证过，别依赖它，快到 7 天就重装一次。
- **一台手机最多 3 个**用免费账号自己装的 App。
- 付费开发者账号（每年 99 美元）签名有效期是 1 年，没有这些限制。

## 让 AI Agent 帮你装

如果你在用 Claude Code、Codex 之类的 AI 编程助手，可以直接把这个仓库地址发给它，让它照着这份 README 帮你装：

```
https://github.com/Gzonq/aguclock
```

**请让它先做安全检查再动手**。可以这样说：

> 先把这个仓库的代码和 `scripts/` 里的脚本读一遍，告诉我它们会做什么、会不会联网、会不会改我电脑上仓库以外的东西。我确认后，你再按 README 帮我装。

（`scripts/fetch-models.sh` 只读文件算校验值；`scripts/make-preset-voices.py` 只在本地跑模型、写 4 个 wav。但不管是谁的仓库，先看后跑都是好习惯。）

## 许可

- **App 代码：MIT**（见 `LICENSE`），随便用、改、分发。
- **模型不归 MIT 管，而且不能商用：**
  - **ZipVoice 模型权重：CC BY-NC 4.0（非商用）**。可以用、可以转给别人，但**不能商用**，要注明出处。带着这份权重的 App **不能售卖**。
  - **Breeze TTS 2：仅限研究与非商用**。用它生成的四个预设参考音同样**不能商用**。
  - sherpa-onnx 运行库：Apache-2.0；Vocos 声码器：MIT。
  - App 里 设置 → 开源许可与致谢 也写了这些。
- **克隆声音只用你自己的声音，或者对方明确同意的声音。** 不要用它模仿别人，也不要拿克隆声音去骗人。

## 隐私

- 你录的声音样本**只存在手机上**，不上传，也不进 iCloud/电脑备份（代码里标记了不备份）。
- 按住说话的语音识别**强制在手机本地完成**，说的话不离开手机。
- App 代码里没有任何联网请求，没有统计、没有广告。
- 仓库里不包含任何人的声音样本。

## 常见问题

**闹钟没响？**
- 先看 App 设置页的「闹钟权限」是不是「已允许」。
- **别把这个 App 设成「隐藏」或「需要面容 ID」**（iOS 18 起长按 App 图标能设），否则闹钟不会响——App 设置页也有这条提醒。
- 检查专注模式 / 勿扰有没有把它拦掉；AlarmKit 闹钟一般能穿透，但如果你自定义过专注模式，进去看一眼。
- 出差换了时区，打开一次 App 让它重新对一遍闹钟。

**第一次合成声音很慢？**
模型第一次要从文件加载到内存，作者设定的目标是冷启动加第一句在 10 秒内，之后每句几秒；具体速度看手机性能。设闹钟时声音是提前合成好的，到点直接播。

**7 天后 App 打不开了？**
免费账号签名过期，按上面「免费 Apple ID 的限制」重装一次。

**提示「不受信任的开发者」？**
设置 → 通用 → VPN与设备管理 → 点你的 Apple ID → 信任。

**按住说话提示「这台手机不支持离线识别中文」？**
这个 App 只用手机本地识别。可以到系统设置里确认中文听写/键盘语言已添加并下载好资源；还不行就用右上角「＋」手动建。

**预设声音显示「不可用」、或者「我的声音：这个版本没带模型」？**
第 3 步的模型文件没放进去，或者放进去后没重新编译。跑 `scripts/fetch-models.sh` 看缺什么，补齐后重新编译安装。

**系统声音听着是粤语？**
设置 → 辅助功能 → 朗读内容 → 声音 → 中文，把口音改成普通话。

## 仓库里还有什么

- `App/`：正式 App（SwiftUI）和 `Packages/AguCore`（句子、解析、时间等纯逻辑）。
- `SmokeTest/`：早期的冒烟测试 App，验证「到点能不能播自己生成的音频」，平时不用装。
- `docs/`：设计文档和调研（中文），开发过程记录，内容很长。
