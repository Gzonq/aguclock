# 阿古闹钟 MVP 实现级设计（Fable 版）

> 写于 2026-12-04，2026-12-05 修订。**第 6 版**（在第 5 版上增补：M1 内置 5 个预设声音、批次顺序调整）：已处理三轮设计审查（第一轮 20 条、第二轮 39 条、第三轮 B1a 服务层 23 条）和 B0 代码审查提出的 17 组规格缺口，并纳入期间的三项决定（审查改由 Fable 负责、UI 风格与动效、倒计时）。逐条结论见文末「审查记录」。
> 角色：方案设计。读者：Opus（实现）、Fable 审查（全新的 Fable 5.2 会话，负责设计与代码审查）。只出设计，不含实现代码（接口签名和伪代码除外）。
> 对应里程碑：`NORTH_STAR.md` 的 **M1 MVP 自用**。上游：总方案 `方案_fable.md`（作者本地文档，未入库）、冒烟测试 `SmokeTest/`、`docs/端侧语音引擎调研.md`、`docs/UI竞品与动效调研.md`。可交互样张：（作者私有链接，未公开）（Flow 画板）。
> 标注：**【已验证】**= 冒烟测试真机跑通；**【SDK】**= 在本机 Xcode 27.2 的 iOS 27.2 SDK 接口文件里查到；**【已核实】/【部分核实】/【未核实】**= 联网核实程度，未核实的都列进了第 11 节的真机验证点。
> 示例称呼一律用「小王」。代码和测试夹具里不许出现任何真人称呼。
> 现状：B0（AguCore 包）已按第 3 版实现，需要按第 4 版的解析规则补一轮（见第 10 节 B0）。B1a 已合入并在真机上通过 A2（到点响、内容对、系统声音）。第 6 版新增的内容（7.6、7.7、9.9、第 10 节的新批次）还没有经过审查。

---

## 0. 给作者：你要做的事

1. 这份文档你只需要看本节、第 1 节（做什么、怎么算做完）和第 10 节每批的「要你亲自做的事」。
2. 每一批做完，你在手机上照着勾一遍验收点，顺手截图或录屏存进素材文件夹。
3. 下一批（B3'a）要做四个预设声音。开工前你要在 Mac 上跑两条下载命令（模型约 176MB；另有一个约 55MB 的库从 GitHub 下，很慢，可能要挂一阵），具体见第 10 节 B3'a。

### 0.1 需要你拍板的 16 件事

每条我都先按「默认」写进了设计。你不回复就按默认做；想改，告诉我编号和你的选择。

| # | 问题 | 默认 |
|---|---|---|
| 1 | 半夜 0 点到 5 点之间说「明天早上7点」，指哪天？ | 指**今天这个日历日**的早上（你还没睡，心里的「明天」就是几小时后）。确认卡上日期标黄让你核对 |
| 2 | 首页问候下面那行字。样张写的是「今天和明天，我会叫你」，但列表里显示的是全部闹钟，对不上 | 改成「下一个：明天 07:00」；一个闹钟都没有时显示「按住下面的按钮，说一句话试试」 |
| 3 | 问候语几点换？ | 05:00–11:59 早上好；12:00–17:59 下午好；其余晚上好。不加「中午好」 |
| 4 | 倒计时响过以后还留不留记录？ | 不留，直接从首页消失 |
| 5 | 响过的一次性闹钟能不能重新打开再用？ | 不能。「已结束」里只能看和删，要再用就新建一个 |
| 6 | 对 Siri 设闹钟没设成（比如超时）时，要不要留一条记录等打开 App 再补上？ | 不留。Siri 直接说「没设成，请再说一次」，过后不会突然多出一个闹钟。只有「没开闹钟权限」这一种情况会留记录，开了权限自动排上 |
| 7 | 说「这周末上午10点去爬山」算哪天？ | 算这周六，只响一次，日期标黄 |
| 8 | 浅色模式下主按钮是珊瑚橙底配白字，对比度 3.27，低于常规文字的 4.5 标准，但达到大号粗体字的 3.0 标准 | 保留橙底白字，按钮文字用 17pt 以上粗体。深色模式改用深色字（那边白字只有 2.47，不达标） |
| 9 | 四个预设声音的模型文件（约 176MB）怎么到手机上？之前定的是「首次使用时下载」 | 改成**打进 App 里**：编译前跑一个脚本把模型下到电脑上（不进 git），装到手机就自带。好处是装上就能用、断网也能用、不用做下载界面；代价是 App 大约多 176MB、每次装到手机多等一会儿 |
| 10 | 第一次打开 App，默认用哪个声音？ | 四个预设里排第一的「御姐」。引导第 2 步可以当场换，也可以以后录「我的声音」再换 |
| 11 | 「我的声音」确定用 ZipVoice 这个模型（Mac 上实测效果好、速度快），它的许可证是「仅限非商用」 | 接受。本项目不收费；README 写明带这个模型的 App 不能售卖。**提醒**：如果拿这个克隆声音给带货或广告视频配音算不算「商用」说不清，属于灰色地带。默认做法：演示这个 App 时出现克隆声音没问题；不要用它给带货或广告视频配音 |
| 12 | 录「我的声音」时念多长？素材文件夹里有两份对比样本：一份用你 3.9 秒的口播做参考，一份用 7.5 秒的。短的合成快四成，文字都念对了，但像不像要你自己听 | 用短的：屏幕上给一句固定的话（「今天天气真不错，吃完早饭我想到楼下的公园里走走。」22 个字），你照着念一遍，约 4.5 到 6.5 秒。**请听一下两份样本**，如果明显是长的更像，告诉我，改成长句。你现有的口播片段用不上，要在 App 里重新录这一句 |
| 13 | 加上「我的声音」的模型后，App 大约 400MB（四个预设 176MB + 克隆模型 190MB + 库）。免费账号每 7 天要重装一次 | 先都打进 App。做「我的声音」那一批时先量一下「重装一次要多久」：很快就维持；每次都要等一分钟以上，就改成把模型单独拷进手机一次、以后重装不再传 |
| 14 | 「我的声音」的模型只能从 GitHub 下，国内很慢（190MB 要一两个小时）。要不要把它转存到国内的模型站，方便别人下载？ | 现在不做。你自己这份协调者已经下好了。等开源发布（M3）时再决定 |
| 15 | 你的声音样本和每个闹钟的原声录音，要不要跟着 iCloud 或电脑备份走？ | 不跟。人声原件只留在这台手机上。代价：换手机或从备份恢复以后，「我的声音」和原声闹钟要重录一次（已经设好的闹钟照样响） |
| 16 | 句子里有英文时，「我的声音」只能把字母一个一个念出来（PPT 念「屁屁踢」，Tony 念「踢欧恩歪」）；四个预设和系统声音能正常念英文 | 接受。事项尽量说中文；真有英文单词又在意读法的那条闹钟，单独给它选一个预设声音 |

---

## 1. 范围与验收

### 1.1 做什么

| # | 功能 | 说明 |
|---|---|---|
| F1 | 称呼 | 首次启动问「我该怎么称呼你？」，可留空；设置里可改；每个闹钟可单独改称呼或手写整句 |
| F2 | 两种闹钟 | 指定某一天只响一次（`Alarm.Schedule.fixed`）/ 每周重复（`.relative` + `.weekly`） |
| F3 | 倒计时 | 「15分钟后提醒我关火」：落成一个 `.fixed(现在 + 时长)` 的闹钟，到点说「15分钟到啦，小王该关火了」。首页置顶显示圆环和剩余时间 |
| F4 | 说一句话设闹钟或倒计时 | App 内按住说话 → 系统语音识别（只在手机本地识别）→ 规则解析 → 确认卡片 → 保存 |
| F5 | 手动新建 | 首页右上角「＋」打开新建面板，顶部切换「闹钟 / 倒计时」 |
| F6 | 声音 | **5 个预设**：御姐、萝莉、青年、中年（手机本地合成，离线可用）和「我的声音」（录一段自己的声音克隆出来）；系统中文声音作兜底；录一句真人原声当某个闹钟的铃声；阿里云百炼克隆（自填 key，排在最后做） |
| F7 | 全局默认声音 | App、Siri、快捷指令建的闹钟都用同一个默认声音；改默认声音后，「跟随默认」的闹钟自动换声 |
| F8 | Siri / 快捷指令 | 「阿古闹钟叫我健身」只追问时间；「阿古闹钟倒计时15分钟」；结果卡片做成闹钟样式；一键唤起直接进入聆听 |
| F9 | 对账 | 每次打开 App，把自己的记录和系统里实际预约的闹钟对一遍：缺的补；多的只清理有记录证明该回收的，其余保留并报告 |
| F10 | 外观与动效 | 温暖生活风；浅色深色跟随系统；12 条动效，遵守「减弱动态效果」 |
| F11 | 合规 | 克隆前必须勾选「本人或已获同意」；API key 只存 Keychain |

F6 的录音和云克隆、F8 的 Siri 与快捷指令都是 `NORTH_STAR.md` 列明的 M1 交付。任何一项要延期，必须同步改 `NORTH_STAR.md` 的里程碑表，不能只改本文。

### 1.2 不做（MVP 之外）

- 稍后提醒。
- **锁屏和灵动岛上的倒计时显示**。它要用 AlarmKit 的 `countdownDuration`，而系统规定带倒计时就必须提供 Live Activity，也就是必须加一个 Widget 扩展：多占 1 个 App ID、多一个每 7 天重签的二进制、多一套锁屏和灵动岛界面。MVP 的倒计时只在 App 内显示剩余时间，到点照样全屏响。这一项排在 B6 之后的可选项（10.8）。
- 秒级倒计时。倒计时按整分钟设，最短 1 分钟，最长 24 小时（理由见 5.2）。
- 倒计时的暂停、继续、修改。要改就取消重设。
- 已结束的闹钟重新启用。
- 通用的模型管理：运行时下载模型、下载进度界面、让用户自己换模型或加音色。M1 只为这 5 个声音设计。
- 多个克隆声音（「妈妈的声音」等）。M1 只有一个「我的声音」槽位；更多的等 B5 的云端克隆或 M2。
- 导入音频文件当铃声、第二家云、局域网自建服务。
- 快捷指令里选声音、用一句话文本直接建闹钟的后台动作、Siri 设每周重复闹钟、卡片上的撤销按钮。
- 开头提示音、音量渐强、多语言、iPad、iCloud 同步、导出分享音频、App 内手动切换浅色深色、调语速。
- 原生控制中心控件扩展：放在可选批次 B6，不算 MVP 验收（理由见 2.3）。

### 1.3 验收清单（真机逐条勾）

| # | 怎么测 | 过关标准 |
|---|---|---|
| A1 | 删 App 重装，首次打开 | 问称呼，留空也能继续；之后不再问 |
| A2 | 手动建一个 2 分钟后的一次性闹钟，锁屏、开静音 | 到点全屏提醒，标题是那句话，用默认声音说出来，循环到滑动停止 |
| A3 | 手动建每周一三五 7:00 | 列表显示「每周一三五 07:00」；调试页里系统闹钟多了一条 |
| A4 | 按住说「明早7点叫我健身」 | 卡片：明天 07:00、事项健身、句子「7点了，小王该健身了」；点「好，就这样」即保存 |
| A5 | 按住说「12月9号晚上7点提醒我参加活动」 | 卡片：12月9日 19:00 一次性；句子「晚上7点了，小王该参加活动了」 |
| A6 | 开飞行模式重做 A4 | 照样能识别、能合成、能保存。识别只在手机本地做，所以有没有网都一样。**前提是 V11 通过**；V11 不过则这台手机上按住说话不可用，回评审（5.1） |
| A7 | 按住说「提醒我喝水」 | 卡片的时间栏高亮待填，主按钮不可点，不会误存 |
| A8 | 称呼清空后新建；某个闹钟单独改称呼；某个闹钟手写整句 | 三种句子都正确，见第 6 节 |
| A9 | 声音页逐个试听；换全局默认声音 | 试听是普通话；已有「跟随默认」的闹钟自动重新合成，到点是新声音 |
| A10 | 新建闹钟时选「录一句」，录「该起床啦」；之后重录一次 | 到点播的是最新那次录音 |
| A11 | 对 Siri 说「阿古闹钟叫我健身」 | 只追问时间；回复是闹钟样式卡片；到点是全局默认声音，不是另一种机械音 |
| A12 | 快捷指令 App 里搜「新建会说话的闹钟」并运行 | 能填时间和事项，运行后 App 列表里出现该闹钟 |
| A13 | 用轻点背面或控制中心的快捷指令控件触发「说一句设闹钟」 | 直接进入聆听界面并开始录音 |
| A14 | 设置里填百炼 key，克隆一个声音 | 不勾同意不能继续；克隆后能试听；设为默认后 A2 用克隆声 |
| A15 | 删除一个闹钟 | 调试页里对应系统闹钟和音频文件都没了 |
| A16 | 建好闹钟后划掉 App、重启手机（**重启后先不解锁**，等一个闹钟响）；调试页「制造缺失」后重开 App；调试页「塞一个未知系统闹钟」后重开 App | 不解锁时响的也是自定义声音；缺失的自动补回；未知的**不被删除**，设置页显示「有 1 个不认识的闹钟」和手动清理按钮 |
| A17 | 系统设置里关掉本 App 的闹钟权限 | App 顶部红条说明「闹钟不会响」，有「去设置」按钮 |
| A18 | 一次性闹钟响过后打开 App | 它进了「已结束」并标「已响过」，不在待响列表 |
| A19 | 建一个明天的一次性闹钟，把系统时区改成东京，打开 App | 提示已按当地时间重排；调试页里绝对时间提前了 1 小时 |
| A20 | 建一个 30 分钟后的一次性闹钟，把时区往东调 1 小时（钟面时间变成已过），打开 App | 不被归档、不被取消；卡片注明「仍按原时间响」；到原绝对时刻照响 |
| A21 | 闹钟正在响时解锁并打开 App（一次性和每周各测一次）；再测一次响的时候在 App 里把它删掉 | 打开 App 不会让响铃中断；主动删除时响铃停止，之后不再响 |
| A22 | 连续 7 天只用它起床健身（M1 的验证问题） | 没有漏响、错响 |
| A23 | 按住说「15分钟后提醒我关火」 | 确认卡显示「倒计时 · 15分钟后（约 HH:mm）响一次」；保存后首页出现这条倒计时，那一行的剩余时间在走（B2 是首页列表行里的计时文本，圆环卡到 B1b 才有）；到点说「15分钟到啦，小王该关火了」，静音也响。声音：模型已经加载着时是默认声音；**刚打开 App 第一次设（冷启动）允许先用系统声音** |
| A24 | 点右上角「＋」，手动建一个闹钟、一个 5 分钟倒计时 | 两个都出现在首页并按时响；倒计时期间改系统时区，它的响铃时刻不变 |
| A25 | 系统切换深色模式；分别在早上、下午、晚上打开 App；把系统字号调到最大 | 颜色整体切到暖调深色，没有刺眼的纯白或看不清的字；问候语随时间变；称呼为空时只显示问候；大字号下时间和句子不被截断 |
| A26 | 系统打开「减弱动态效果」后走一遍 A4 | 功能都正常，没有大幅位移和循环动画 |
| A27 | 开飞行模式，在声音页逐个试听御姐、萝莉、青年、中年 | 都是普通话；四个听得出是不同的人；第一个等几秒内出声，后面的每个 3 秒内出声 |
| A28 | 把默认声音设成其中一个预设，手动建一个 2 分钟后的闹钟，锁屏、开静音 | 到点是这个预设的声音；之前建的「跟随默认」的闹钟也自动换成了它 |
| A29 | 开飞行模式，录「我的声音」 | 不勾「这是我本人的声音」不能继续；照着屏幕念一句话，几秒内能听到试听，听起来像本人；**试听句里的字母词念得出来（逐个字母）**；点「用这个声音」之前退出，声音页里没有多出东西；设为默认后新建的闹钟到点是我的声音；再试听一次御姐、再建一个用我的声音的闹钟，都正常（两个模型来回切换）；重录一次，之前用它的闹钟自动换成新录的 |
| A30 | 把默认声音设成一个预设，连续新建 5 个闹钟 | 都成功，App 没有闪退；调试页记下模型加载时间、单句合成时间、内存峰值 |
| A31 | 默认声音是一个预设（先在调试页点「立即释放模型」）。新建一个 3 分钟后的闹钟，点保存后 1 秒内按电源键锁屏 | 闹钟照样排上，到点用这个预设的声音响。解锁后列表里有它 |

---

## 2. 工程结构

### 2.1 目录

```
aguclock/
  Config/                      # 已存在：Base.xcconfig（公开）、Local.xcconfig（不入库）、Local.xcconfig.example
  SmokeTest/                   # 保留，不动
  App/
    project.yml                # XcodeGen
    Packages/AguCore/          # 本地 Swift 包：纯逻辑，Mac 上 swift test（已实现）
      Sources/AguCore/
        Parsing/               # UtteranceParser、ChineseNumber、ParsedAlarm
        Sentence/              # SentenceTemplate、TimeSpeech、DurationSpeech、SpokenTextNormalizer
        Schedule/              # DraftSchedule（once/weekly/timer）、ClockFace（钟面时间→Date、下次响铃）
        Tasks/                 # TaskPreset（纯枚举，不依赖 AppIntents）
        Greeting.swift
      Tests/AguCoreTests/      # 表驱动测试：第 5.4、5.5、6.2、6.3、6.4 节的表原样落成夹具
    AguClock/
      AguClockApp.swift  AppContainer.swift  AppRouter.swift
      Models/                  # AlarmItem、Voice、UserProfile、RetiredResource（SwiftData）
      Services/                # AlarmService、AlarmKitGateway、SoundStore、AudioFinalizer、KeychainStore、AppLog
      Voice/                   # VoiceEngine 协议、VoiceEngineRegistry、SystemVoiceEngine、PresetVoiceEngine（第 7 版，替代 Kokoro）、ZipVoiceEngine、LocalModelQueue（B3'b）、BailianCosyVoiceEngine、Recorder
      Speech/                  # SpeechToText 协议、SFSpeechToText、ListeningSession
      Intents/                 # TaskPresetEnum、TimerDurationEnum、四个 Intent、AguShortcuts、AlarmSnippetView
      UI/                      # Theme、Onboarding、Home、Listening、ConfirmCard、NewSheet、Editor、Voices、Settings、Debug、Components
      Resources/Assets.xcassets   # 颜色 token（Any/Dark 两套）、图标
    ModelAssets/               # 模型文件，**被 git 忽略**（只提交一个 .gitkeep 占位），由 scripts/fetch-models.sh 下载；以文件夹形式打进 App 包
      kokoro/                  # 四个预设用的 Kokoro v1.1-zh int8（8 个文件，约 176MB）
      zipvoice/                # 「我的声音」用的 ZipVoice distill int8 和声码器（5 个文件，约 190MB，B3'b）
    AguClockTests/             # 服务层单测：假 AlarmKitGateway + 内存 SwiftData，模拟器上跑
  scripts/fetch-models.sh      # 下载并校验模型文件
  docs/
```

- `AguCore`：解析器和句子模板是 bug 最多的地方，放进不依赖 UIKit/AlarmKit/SwiftData 的包里，Mac 上 `swift test` 秒级验证。排程只有一个类型 `DraftSchedule`，解析结果、草稿、服务层都用它，不另设 `ScheduleSpec`。
- `AguClockTests`：`AlarmService` 的失败路径（预约失败、取消失败、保存失败、正在响铃）在真机上造不出来，只能用假 gateway 测。测试 target 只在模拟器上跑，不占 App ID。

### 2.2 project.yml 要点

沿用冒烟测试已验证的写法【已验证】和已落地的 xcconfig 机制：

```yaml
name: AguClock
options:
  deploymentTarget: { iOS: "26.1" }      # AlarmPresentation.Alert(title:) 需要 26.1
  developmentLanguage: zh-Hans
settings:
  base: { SWIFT_VERSION: "5.0", CODE_SIGN_STYLE: Automatic }   # 暂不开 Swift 6 严格并发
packages:
  AguCore: { path: Packages/AguCore }
targets:
  AguClock:
    type: application
    platform: iOS
    configFiles: { Debug: ../Config/Base.xcconfig, Release: ../Config/Base.xcconfig }
    sources: [AguClock]
    dependencies: [{ package: AguCore }]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(APP_BUNDLE_ID)
        TARGETED_DEVICE_FAMILY: "1"
        GENERATE_INFOPLIST_FILE: YES
    info:
      path: AguClock/Info.plist
      properties:
        CFBundleDisplayName: $(APP_DISPLAY_NAME)
        CFBundleDevelopmentRegion: zh-Hans
        NSAlarmKitUsageDescription: 到点用你选的声音把要做的事说出来
        NSMicrophoneUsageDescription: 按住说一句话设闹钟，或录一句话当铃声
        NSSpeechRecognitionUsageDescription: 把你说的话转成文字来设闹钟，只在手机本地识别
        UILaunchScreen: {}
        UISupportedInterfaceOrientations: [UIInterfaceOrientationPortrait]
  AguClockTests:
    type: bundle.unit-test
    platform: iOS
    sources: [AguClockTests]
    dependencies: [{ target: AguClock }]
```

**端侧模型的工程配置（第 6 版新增）：**

- `packages` 里加 sherpa-onnx（官方仓库根目录的 `Package.swift`，锁定 `exactVersion: 2.0.3`），只给 App target 用，AguCore 不碰它。tag 里是否带可用的包定义、Swift 包装层从哪来，是 B3'a 的第一件事（V21）；不行就手动引预编译的 xcframework 和 onnxruntime。
- **二进制要单独先下好。** sherpa-onnx 和 onnxruntime 的 iOS 静态库合计约 55MB，是从 GitHub Releases 下的，实测只有约 55KB/s，让 Xcode 在编译时顺带去拉基本会超时。做法：
  - 开工前单独跑一次 `xcodebuild -resolvePackageDependencies`，用 `-clonedSourcePackagesDirPath` 指到仓库里一个被 git 忽略的固定目录（如 `App/.spm/`），以后每次编译都带同一个参数，不重复下载。
  - 还是下不动：用 `curl -C -` 断点续传把压缩包手动下到本地，工程改成引用本地的 xcframework。
  - 这一步要写进 README 和 B3'a「作者要做的」。
- App target 的 `sources` 里加一项：`{ path: ModelAssets, type: folder, buildPhase: resources }`。`type: folder` 保住目录结构。**不用 `optional: true`**：实测它和 `type: folder` 配在一起不起作用，目录不存在时拷贝资源那一步照样失败。
- 改为**提交一个占位文件** `App/ModelAssets/.gitkeep`，让这个目录永远存在。`.gitignore` 写成 `App/ModelAssets/*` 加 `!App/ModelAssets/.gitkeep`。没下载模型的人照样能编译，包里是个空文件夹。
- 预设声音可不可用，**运行时按具体文件是否存在来判断**（7.6），不看文件夹在不在。
- 模型文件、作者的参考音频都不进 git。

**个人资料不进 git（开源红线）：**

- `Config/Base.xcconfig` 只新增当前用得到的两个公开默认值：`APP_BUNDLE_ID = com.example.aguclock.app`、`APP_DISPLAY_NAME = 阿古闹钟`（产品名可以出现在公开配置里）。
- `Config/Local.xcconfig.example` 新增一行 `APP_BUNDLE_ID = com.yourname.aguclock.app`。团队 ID 和个人包名只写在被忽略的 `Local.xcconfig`。
- 规矩：`project.yml` 里不出现团队 ID、个人包名；将来新增的任何标识符（扩展包名、App Group）都必须走 xcconfig 变量。**现在不预先加用不到的变量**，B6 要加扩展时再加。
- 不建 `.entitlements` 文件。AlarmKit 不需要 entitlement【已验证】，Keychain 默认访问组也不需要。谁加 `com.apple.developer.alarmkit` 谁删。
- 仓库里不放任何人声样本和模型文件（`*.wav/*.caf/*.m4a/*.mp3` 和 `App/ModelAssets/*` 已忽略）。模型文件在编译前由脚本下载、打进 App 包（7.6），不入库。
- README（B7 写）必须有这一步：「复制 `Config/Local.xcconfig.example` 为 `Local.xcconfig`，填自己的团队 ID 和包名，再 `xcodegen generate`」。

构建和安装沿用已验证命令：`xcodegen generate` → `xcodebuild -allowProvisioningUpdates -destination 'id=<UDID>' build` → `xcrun devicectl device install app`。

### 2.3 要不要 Widget/Control 扩展：MVP 不要

**推荐：MVP 只有一个 App target，一键唤起用 App Shortcut 实现，零扩展。**

- 一键唤起只需要一个「打开 App 并直接开始听」的 Intent（`SpeakToSetIntent`，见第 8 节）。它是 App Shortcut，装上就出现在快捷指令里，可以挂到：轻点背面（设置 → 辅助功能 → 触控 → 轻点背面，iPhone 13 Pro Max 可用）、操作按钮（iPhone 15 Pro 起才有，作者的手机没有）、控制中心和锁屏底部的系统「快捷指令」控件。
- 系统「快捷指令」控件能不能直接选到 App Shortcut，还是要用户先建一个只含这一步的快捷指令【未核实】，B4 真机验证；最差情况是用户多花 30 秒建一个单步快捷指令。
- 原生控件（自己的图标、不用配置）需要 Widget 扩展：多占 1 个 App ID，多一个每 7 天要重签的二进制，多一套「Intent 同时编进两个 target」的配置。收益只是少一步配置。所以放到可选批次 B6。届时一个扩展里的一个 `ControlWidgetButton`【SDK】同时覆盖控制中心、锁屏、操作按钮，且因为只负责打开 App，不需要 App Group。
- 倒计时不用 AlarmKit 的 `countdownDuration`，原因同上（它强制要求 Live Activity 扩展）。倒计时就是一个 `.fixed` 闹钟，和一次性闹钟共用全部管线。
- App ID 额度（7 天 10 个）：SmokeTest 1 + App 1 + B6 扩展 1 = 3，够用。纪律：包名定了就不改，每改一次烧一个。
- 每机 3 个自签 App 的上限：现在是 SmokeTest 和 App 两个。原计划的独立实验工程 TTSLab 已取消（10.9），不占名额。冒烟测试剩下的「7 天过期后还响不响」改用正式 App 验，见 B7。

---

## 3. 数据模型（SwiftData）

模型名避开 AlarmKit 的 `Alarm`，叫 `AlarmItem`。库放 App 自己的容器（默认位置），不用 App Group。所有写操作只经 `AlarmService`（见 4.1）。

### 3.1 AlarmItem

| 字段 | 类型 | 说明 |
|---|---|---|
| id | UUID，唯一 | 稳定业务 id，由发起方（表单或 Intent）在创建草稿时生成，永不变。重试用同一个 id，不会重复建 |
| kindRaw | String | `once`（某一天）/ `weekly`（每周重复）/ `timer`（倒计时） |
| year, month, day | Int? | 仅 once：钟面日期 |
| hour, minute | Int? | 仅 once 和 weekly：钟面时间 |
| weekdayMask | Int | 仅 weekly：bit0=周一 … bit6=周日。不能为 0 |
| timerMinutes | Int? | 仅 timer：时长，整分钟，1 到 1440 |
| timerStartedAt | Date? | 仅 timer：开始计时的时刻（保存那一刻）。响铃时刻 = timerStartedAt + timerMinutes，是绝对时刻 |
| task | String? | 事项，如「健身」；可空 |
| nicknameModeRaw | String | `inherit`（跟随全局）/ `custom` |
| nicknameCustom | String? | custom 时的称呼，可为空串 |
| sentenceModeRaw | String | `template` / `custom` |
| customSentence | String? | 手写整句（≤ 60 字） |
| displayText | String | 显示文本，也是锁屏标题，如「7点了，小王该健身了」 |
| spokenText | String | 送进引擎的文本，数字已转汉字，如「七点了，小王该健身了」 |
| soundKindRaw | String | `voice`（合成）/ `recording`（原声） |
| voiceID | UUID? | 合成用哪个声音；**nil = 跟随全局默认** |
| recordingFile | String? | 原声母带文件名，位于 `Application Support/Recordings/`。每次录音都是新文件名，文件写入后不再修改 |
| soundFileName | String? | 当前铃声文件，`Library/Sounds/<uuid>.caf`。**nil = 系统默认铃声**（只在所有合成都失败时出现，此时 voiceFallback 必为 true） |
| renderKey | String? | 当前铃声文件是用什么生成的，**存明文，不做哈希**。合成：`<实际使用的 Voice.id>` + 竖线 + `<engineVoiceRef>` + 竖线 + `<spokenText>`；原声：`rec` + 竖线 + `<recordingFile>`。不能用 Swift 的 `Hasher`：它每次进程启动随机播种，会让每次冷启动都以为所有铃声过期，全部重排 |
| voiceFallback | Bool | 当前铃声不是用户要的那个声音（临时用了系统声音或默认铃声） |
| systemAlarmID | UUID? | 当前在 AlarmKit 里登记的 id。**每次调用预约都换新的**，旧的进待回收 |
| scheduledFireDate | Date? | once 和 timer：**上次成功预约**时登记给系统的绝对时刻。只在预约成功后更新 |
| isEnabled | Bool | 开关。timer 恒为 true（没有开关，只能取消） |
| statusRaw | String | `pending`（没有确认排上）/ `active`（已成功预约）/ `ended`（仅 once：已结束）。**只有预约成功返回之后才写 `active`** |
| endReasonRaw | String? | 仅 ended：`fired`（有证据表明已响）/ `expired`（时间过了，但无法证明响过） |
| issueRaw | String? | 需要让用户知道的一件事，用代码表示，界面负责翻成大白话：`notAuthorized`（没有闹钟权限）/ `notScheduled`（补排没成功，下次打开 App 再试）/ `recordingMissing`（录音丢了）/ `keepsOldTime`（时区变了，仍按原定时刻响）/ `voiceCannotSpeak`（这句话用「我的声音」念不了，用的是系统声音，见 7.7）。没有就是 nil。任何一次预约成功都会清掉 `notAuthorized`、`notScheduled`、`keepsOldTime` |
| createdAt | Date | |

- 三个 id 为什么分开：`id` 是用户眼里的那个闹钟；`systemAlarmID` 和 `soundFileName` 会换。这样改闹钟可以「新的排好了再撤旧的」，中途失败时旧闹钟原封不动。
- 下文说「一次性的」同时指 `once` 和 `timer`：两者都用 `.fixed`。区别有两处：`once` 的时刻由钟面时间按当前时区换算，时区变了可能重排，结束后进「已结束」；`timer` 的时刻是创建时定死的绝对时刻，永不重排，结束后记录直接删除。
- `pending` 的记录只在四种情况下存在：没有闹钟权限；开关关着；保存中途崩溃；**已有的闹钟补排或重排没成功，等下次对账再试**（issue=`notScheduled`）。新建时的其他失败不留记录（4.2）。启用中却是 `pending` 的闹钟，列表里必须有看得见的「没排上」标记。
- 来源（App、Siri、快捷指令）不存在记录上，只在新建时记一条 AppLog。

### 3.2 RetiredResource（待回收）

全项目唯一的「可恢复提交」机制。每一行的含义是：**这些资源已经不属于任何闹钟，等确认安全后回收**。

| 字段 | 类型 | 说明 |
|---|---|---|
| id | UUID | |
| systemAlarmID | UUID? | 要取消的系统闹钟 |
| soundFileName | String? | 要删的铃声文件 |
| recordingFile | String? | 要删的母带文件 |
| createdAt | Date | |

**处理一行的固定步骤（`processRetired(row, userInitiated:)`）：**

0. 没有闹钟权限 → 本行跳过（没权限时系统闹钟列表读到什么不可信，见 V19）。
1. 若有 systemAlarmID：重新查询系统闹钟列表（读失败 → 本行跳过）。
   - 不在 → 继续第 2 步。
   - 在且正在响（`alerting`）→ 自动流程：本行跳过，下次再来。**用户亲手删除时**：先调 `stop(id:)`【SDK】让它停，再重新查询后往下走。
   - 在 → 调 `cancel`，**无论它是否抛错都重新查询一次**；仍在 → 本行跳过（保留记录）。
2. 确认系统闹钟不在之后才删文件；删之前再查一遍库，**仍被某个 AlarmItem 引用的文件不删，而且本行保留、不进第 3 步**（等引用解除后的下一轮再删，否则这个文件就再也没人管了）。
3. 文件都删掉之后，删本行并保存。

`AlarmManager.AlarmError` 公开的只有 `maximumLimitReached`【SDK】，取消和预约抛出的其他错误没法分类，所以一律「抛错后重新查询，以查询结果为准」。

### 3.3 Voice

| 字段 | 类型 | 说明 |
|---|---|---|
| id | UUID，唯一 | |
| name | String | 显示名，如「婷婷」「我的声音」 |
| engineKindRaw | String | `system`（系统声音）/ `localModel`（四个端侧预设）/ `localClone`（「我的声音」，端侧 ZipVoice）/ `cloudClone`（B5 的百炼克隆） |
| engineVoiceRef | String | 引擎侧 id：系统声音 identifier；端侧预设的说话人编号（sid）；端侧克隆的样本文件名；百炼 voice_id |
| stateRaw | String | `ready` / `unavailable`（系统声音被用户删了）/ `deploying`（云端音色还在生成）/ `pendingDeletion`（已对用户隐藏，等云端删除成功） |
| consentAt | Date? | 克隆声音必填：勾选「本人或已获同意」的时间 |
| sampleFile | String? | 克隆样本本地副本，`Application Support/VoiceSamples/`，用户可删 |
| createdAt | Date | |

系统声音行由 `VoiceCatalog.sync()` 在启动和回到前台时按设备实际情况维护（见 7.3），不是写死的种子数据。规则：**按（engineKindRaw，engineVoiceRef）匹配**；已有的行保留原来的 `id`（闹钟和默认声音都靠这个 id 引用它）；设备上没有了的只把 state 标成 `unavailable`，**不删行**；再次出现就标回 `ready`；新出现的才插入新行。

B5 接百炼时给 Voice 加一个可选字段存引擎参数（target_model），现在不加。

**四个端侧预设也由 `VoiceCatalog.sync()` 登记**，但匹配方式不同：它们**按显示名匹配**（御姐、萝莉、青年、中年这四个名字是固定的槽位；**以后要给槽位改名，必须写迁移把旧行的名字一起改掉**，否则会多出四行新的、旧的全部失效）。某个槽位换了说话人编号时，更新这一行的 `engineVoiceRef`，`id` 不变。这样用户选的「御姐」不会因为我们换了音色而失效；而 renderKey 里带着 engineVoiceRef，旧铃声会在下一次对账时自动重新合成。模型文件不全时，引擎的 `builtinVoices()` 返回空，这四行就按已有规则被标成 `unavailable`，不需要另写分支。

`VoiceCatalog.sync()` 的三处改动：不再写死只处理系统声音，而是对注册表里每个引擎各做一遍；**所有引擎的声音在同一次闸门内登记完，之后才决定默认声音**（否则首次启动时预设还没登记，默认会先落到系统声音上）；已经有 `defaultVoiceID` 的不动。作者手机上现在的默认是系统声音，不做自动迁移，他在声音页自己换。

「我的声音」最多一行，用户录了样本才有（7.7）。

### 3.4 UserProfile（单行）

| 字段 | 类型 | 说明 |
|---|---|---|
| nickname | String | 可为空串。代码里没有任何默认称呼 |
| hasOnboarded | Bool | |
| defaultVoiceID | UUID? | 全局默认声音。首次启动：模型在包里就设为排第一的预设（御姐），不在就设为设备上质量最高的系统普通话声音（0.1 第 10 条） |
| bailianWorkspaceID | String? | 百炼业务空间 ID（不算密钥） |

**API key 不在这张表里**，只在 Keychain（`KeychainStore`，service = 包名，account = `bailian.apikey`），不进 SwiftData、UserDefaults、日志。

### 3.5 文件规则

**三类文件各自的规矩：**

| 文件 | 位置 | 谁能删 |
|---|---|---|
| 铃声 | `Library/Sounds/<uuid>.caf` | 只能经 RetiredResource 删除（3.2） |
| 母带 | `Application Support/Recordings/<uuid>.caf` | 只能经 RetiredResource 删除 |
| 临时文件（引擎产出、试听、Finalizer 中间文件） | `tmp/agu/` 和 `Library/Sounds/.tmp-*` | 创建者用完即删；启动时整目录清空。它们永远不被任何记录引用 |

不做「按时间扫描孤儿文件」。任何进入铃声或母带目录的文件，要么已被某个 AlarmItem 引用，要么已在 RetiredResource 里登记（先登记、再落盘）。

**铃声文件规格（不变量）**：CAF、16-bit PCM、单声道、44.1kHz、文件名带 `.caf` 传给 `.named()`【已验证】。`AudioFinalizer` 负责把任何来源规整成这个规格：

1. 读入并用 `AVAudioConverter` 转成单声道 44.1kHz 浮点。
2. 切掉首尾静音（阈值约 -45 dBFS，各留 80ms）。
3. 峰值归一到 -1 dBFS（增益上限 +12 dB），首尾各 10ms 淡入淡出。
4. 末尾补 2 秒静音（系统循环播放时两遍不粘连）【已验证】。
5. 总长超过 29 秒则报错 `tooLong`。
6. 先写 `Library/Sounds/.tmp-<uuid>`，成功后改名为目标文件名。
7. **把文件保护级别设为 `FileProtectionType.none`**（`Library/Sounds` 目录本身也设一次）。iOS 默认的保护级别在重启后、第一次解锁前读不了文件；闹钟要在手机重启后没解锁时也能播自定义声音（V16）。铃声内容不算敏感数据。母带和克隆样本保持默认保护级别。

**各时机发生什么：**

| 时机 | 动作 |
|---|---|
| 新建闹钟或倒计时 | 4.2 |
| 试听 | 只在 `tmp/agu/` 里生成和播放 |
| 改了启用中闹钟的句子、称呼、时间、声音、重录了原声 | 4.3 替换流程：新文件、新 systemAlarmID |
| 只改日期或星期几 | 4.3 替换流程，复用铃声文件，只换 systemAlarmID |
| 改关闭中的闹钟 | 只更新配置字段，不合成、不预约 |
| 打开开关 | 4.4：统一走 `ensureScheduled`，先校验文件和指纹 |
| 关闭开关 | 取消系统闹钟（经待回收），**保留**铃声文件 |
| 删除闹钟、取消倒计时 | 记录删除，系统闹钟、铃声、母带进待回收 |
| `once` 结束 | **同一次保存里**：status=ended、写 endReason、把记录上的 soundFileName、renderKey、systemAlarmID 清空、把原来的铃声文件名写进一条待回收。保留母带和记录。「已结束」只读，从 scheduledFireDate（没有就用钟面时间换算的时刻）起满 30 天后删除，母带那时进待回收 |
| `timer` 结束 | 记录直接删除，铃声文件进待回收 |
| 改全局默认声音 / 全局称呼 | 对所有「跟随」的启用中闹钟逐个走替换流程；关闭中的不动，打开时再合成 |

---

## 4. 核心流程

### 4.1 唯一入口：AppContainer 与 AlarmService

UI、Siri、快捷指令建闹钟**只能**调 `AlarmService`。这是「Siri 设的闹钟变成机械音」的根治办法：声音解析只有一处。

```swift
@MainActor final class AppContainer {
    static let shared = AppContainer()      // 首次访问时建好 ModelContainer、AlarmService、引擎注册表
    let modelContainer: ModelContainer
    let alarms: AlarmService
}

struct AlarmDraft {
    var id: UUID                        // 稳定业务 id，发起方生成一次，重试沿用
    var schedule: DraftSchedule         // .once(y,m,d,h,min) | .weekly(mask,h,min) | .timer(minutes)
    var task: String?
    var nickname: NicknameChoice        // .inherit | .custom(String)
    var sentence: SentenceChoice        // .template | .custom(String)
    var sound: SoundChoice              // .defaultVoice | .voice(UUID) | .recording(tmpURL)
    var origin: Origin                  // .app | .siri | .shortcut。只用于记日志，不落库
}

@MainActor final class AlarmService {
    func save(_ draft: AlarmDraft, deadline: Deadline) async throws -> AlarmSummary   // 新建和编辑同一个入口，按 draft.id 判断
    func setEnabled(id: UUID, _ on: Bool, deadline: Deadline) async throws
    func delete(id: UUID) async throws                                                 // 也用于取消倒计时
    func requestReconcile()                                                            // 见 4.5。改了默认声音或全局称呼之后也是调它
    func setDefaultVoice(id: UUID) async throws        // 和改称呼的做法一样：进闸门、改 UserProfile、保存、requestReconcile()
    func preview(voiceID: UUID, text: String) async throws -> URL
    func previewCandidate(sampleURL: URL, text: String, consentAt: Date) async throws -> URL
                                                       // 试听还没落盘的「我的声音」候选；同样不进闸门、15 秒。consentAt 必填：候选还不是一行 Voice，同意的第二道检查靠这个参数
    func saveMyVoice(candidate: URL, consentAt: Date) async throws           // 7.7；进闸门
    func deleteMyVoice() async throws                                        // 7.7；进闸门
                                                       // 试听。**不进闸门**；和定时器赛跑，固定时限 15 秒；产物在 tmp/agu/，播完即删
}
```

约定：

- **冷启动**：`AppContainer.shared` 不依赖任何 Scene 或 View。`App.init` 和每个 Intent 的 `perform()` 都通过它拿服务；Siri 在后台冷启动进程、没有界面时也能用。`WindowGroup` 用 `.modelContainer(AppContainer.shared.modelContainer)`，界面和 Intent 是同一个容器、同一个服务实例。
- **串行闸门**：所有会改库或改系统闹钟的操作都要先进同一个串行闸门（任务链）。只靠 `@MainActor` 不够，因为 `await` 处可重入。**闸门按「一个闹钟的一次操作」为单位进出**：对账每处理完一个闹钟就出闸门、再进，用户的保存和删除可以插在中间，不会被一长串后台工作堵住。
- **模型不跨 actor**：`AlarmItem`、`Voice` 这些模型对象只在主 actor 上读写。交给引擎和 `AudioFinalizer` 的是值类型快照（`SynthesisRequest`），返回的也是值（临时文件 URL）。
- **界面发起的操作要撑过锁屏**：用户点了保存马上锁屏，App 几秒内就会被挂起；合成还没做完，回到前台时早已过了截止时间，这次新建会按失败处理、记录被删，闹钟悄悄没设上。所以**界面发起的闸门操作（保存、开关、删除、改默认声音）外面包一层 `UIApplication.beginBackgroundTask` / `endBackgroundTask`**，向系统要大约 30 秒的后台时间把它做完。包在界面调用服务的那一层（或闸门入口处按「来自界面」判断），Intent 发起的不需要。系统提前收回时间时照常 `endBackgroundTask`，操作按截止时间的规则自己收场；回到前台后，界面必须把「没设成」明确显示出来。
- **闸门里的操作不随调用方取消**：每个进闸门的操作跑在服务自己起的任务里，调用方只是等它的结果。调用方被取消（Siri 超时、界面关闭）不会让操作停在半路。
- **数据库**：服务用 `modelContainer.mainContext`，**关掉自动保存**（`autosaveEnabled = false`）；界面只读模型、编辑的是草稿，不直接改模型。服务里「改模型」到「保存」之间不能有 `await`，保证每次保存都是一个完整的状态。保存经过一个可替换的薄封装，单测能注入「保存失败」。**建库或开库失败时禁止删库重建**：显示一个错误页说明情况，闹钟数据原样留着。
- **幂等**：`save` 收到的草稿如果和库里同 id 的记录配置完全相同，且该记录已经是 `active`，直接返回现有摘要，什么都不做。
- **gateway 是协议**：`AlarmKitGateway` 的真实实现从冒烟测试的 `AlarmScheduler` 搬过来；测试用假实现。它提供 `alarms() throws`、`schedule(...) async throws`、`cancel(id:) throws`、`stop(id:) throws`。**预约抛错一律当失败**，不去猜它是不是其实成功了：每次预约用的都是新 id，失败后这个 id 交给待回收去查、去撤。
- **造合成请求只有一处**：从一行 Voice 造出 `SynthesisRequest` 的代码抽成 `makeRequest(voice)`，保存、对账、试听都经过它。克隆类的声音（`localClone`、`cloudClone`）没有 `consentAt` 时，它直接抛错。
- **校验**：`save` 拒绝星期集合为空的每周闹钟、时长不在 1 到 1440 的倒计时、时刻已过的一次性闹钟。界面上同样禁用保存按钮。
- **响铃保护（全局规则）**：任何会取消、替换、结束一个系统闹钟的动作，执行前都重新查询它的当前状态；正在响（`alerting`）就不动。唯一的例外是用户亲手删除（3.2）。不使用更早时刻读到的列表快照来做破坏性决定。
- **维护窗口（只管换声音）**：对账触发的**换声音**，对「10 分钟内就要响」的闹钟一律跳过。「几分钟内要响」按系统里那条预约的时刻算（一次性的看 scheduledFireDate，每周的看按记录算出的下次响铃）。后果是：剩余不足 10 分钟的倒计时如果先用了系统声音，就不会再换回目标声音，界面和回复里不承诺「稍后自动换」（8.3）。**时区引起的时刻纠正不受这个窗口限制**，它只受 4.3 第 3 步的 30 秒复查约束。用户亲手发起的修改同样只受 30 秒复查约束。

### 4.2 新建

`save(draft)` 发现库里没有 draft.id 时：

0. 界面发起时：闹钟权限还没问过（`notDetermined`）就先在**闸门外、截止时间起算之前**调 `requestAuthorization()`，等用户点完再继续（4.7）。
1. 进闸门。校验（4.1）。
2. **先写库**：插入 AlarmItem，填配置、status=`pending`、isEnabled=true。倒计时在这一步写入 `timerStartedAt = 现在`。原声闹钟：分配新的母带文件名写进记录，保存，然后把临时录音复制到该文件名。保存。
3. 调 `ensureScheduled(item, deadline)`（4.4）。
4. 成功 → 返回摘要，带上实际用了什么声音（目标声音 / 系统声音 / 默认铃声）。
5. **失败**：
   - 原因是没有闹钟权限，且不是倒计时 → 记录保留（`pending`，issue=`notAuthorized`），抛 `notAuthorized`。拿到权限后对账会自动排上。
   - 其他任何原因（到上限、超时、预约抛错），以及倒计时的任何失败 → **立刻删掉刚插入的记录**（资源进待回收），抛错。界面上草稿还在，用户重试用同一个 draft.id，等于重新新建；倒计时重试时 `timerStartedAt` 自然是新的时刻。

用的不是目标声音时不额外做什么：下一次对账（回到前台、启动等）会试着换回来。

崩溃后的状态是「库里有一条 `pending`」，下次对账补排（4.5）。不会出现系统里有、库里没有的闹钟。

倒计时从「保存那一刻」开始算，不是从说话那一刻。确认卡上写的是「15分钟后（约 10:15）」，用户点了保存才开始走。

### 4.3 编辑（替换流程）

倒计时和已结束的闹钟不可编辑。`save(draft)` 发现库里已有 draft.id 时：

- 该闹钟关闭中：只更新配置字段并保存。结束。
- 该闹钟是 `pending`（没权限、崩溃残留、或上次补排没成功）：更新配置，调 `ensureScheduled`。结束。
- 该闹钟是 `active`：走下面的 `replace`。

```
replace(item, 新配置, deadline, auto):          // auto = 由对账触发
0. 查询旧预约 S1。正在响 → 放弃（用户操作提示「正在响，先停掉再改」）。
1. 分配新预约 id S2；若句子/声音/母带变了，分配新文件名 F2（和新母带名 M2）。
   插入一条待回收 R = { S2, F2, M2 } 并保存。        ← 回滚凭据先落盘
2. 需要的话合成新铃声到 F2。
     用户操作：规则同 4.4 第 2 步，含兜底。
     auto：只试目标声音；失败就沿用现有铃声文件（现有文件缺失时才退到系统声音）。
           如果最后得到的「铃声 + 排程」和现状完全一样 → 放弃：processRetired(R)，结束。系统闹钟一下都没碰。
3. **预约前复查**（紧挨着第 4 步，中间没有别的等待）：重新查询 S1。正在响，或离它下次响铃不足 30 秒 → 放弃：processRetired(R)，结束。
   新的一次性时刻不晚于「现在 + 5 秒」→ 同样放弃。已经过了截止时间的 end → 同样放弃。
4. 预约 S2，**等它返回，期间不出闸门**。抛错 → processRetired(R)（S2 万一其实落地了，也由它查出来撤掉）→ 抛错。旧闹钟原样。
5. 在同一次保存里完成交换：
     item ← 新配置、S2、F2、M2、renderKey、scheduledFireDate、status=active
     R    ← { S1, F1（若换了文件）, M1（若换了母带） }
   保存失败 → 回滚上下文（R 仍是 { S2, F2, M2 }）→ processRetired(R) → 抛错。旧闹钟原样。
6. processRetired(R)：取消 S1、确认不在、删旧文件、删 R。
   任何一步没完成：R 留着，对账时重试。期间卡片提示「旧的还没撤掉，可能会响两次」。
```

要点：

- 任意时刻崩溃，库里都同时记着新旧两边：一边在 AlarmItem 上，另一边在 R 上。第 5 步之前崩溃，R 指向新的一边，恢复就是撤掉新的；之后崩溃，R 指向旧的一边，恢复就是撤掉旧的。不需要单独的「阶段」字段。
- 旧文件只在「新记录保存成功」且「旧预约确认不在」之后才删（3.2 的固定步骤保证）。
- 系统闹钟数量到上限时，第 4 步会抛 `maximumLimitReached`：旧闹钟保留，提示「系统里的闹钟到上限了，删掉一个再改」。不退化成「先撤旧的」。
- **auto 模式「没有进展就零改动」**：目标声音合成不出来、又没有别的事要做时，这次替换在第 2 步就放弃，不预约、不取消。这是对账不会空转的根基（4.5）。
- auto 模式用固定的 30 秒截止时间（8.3 的「维护」一行）。
- 两个故障叠加时（比如第 5 步提交后进程崩溃，同时系统又拒绝取消旧预约），新旧两个闹钟会并存到某一次对账成功撤掉旧的为止，期间可能响两次。这是已知限制，不再加机制。

### 4.4 ensureScheduled、开关、删除

所有「让一个闹钟进入已预约状态」的路径（新建、补排、打开开关、pending 重试）都走这一个函数：

```
ensureScheduled(item, deadline):
0. 未授权 → issue=notAuthorized，抛 notAuthorized（记录保持 pending）。
   一次性的且时刻不晚于「现在 + 5 秒」→ 抛 pastTime。
1. 铃声可用 = soundFileName 对应文件存在 且 renderKey 等于按当前配置算出的值。
2. **先登记，再动手**。在同一次保存里：
     status = pending                                  ← 从这一刻起它就不算「已排上」
     systemAlarmID = 新分配的 id
     铃声不可用时：soundFileName = 新分配的文件名（文件此时还不存在），renderKey 清空
     记录上原有的旧 id、被换掉的旧文件名 → 写进一条待回收 R
3. 铃声不可用则合成到那个新文件名（截止时间规则见 8.3）：
     目标声音引擎 → 成功则 voiceFallback=false
     失败或超时   → 系统声音，voiceFallback=true
     再失败       → soundFileName=nil（系统默认铃声），voiceFallback=true
   原声闹钟：从母带经 AudioFinalizer 生成；母带缺失 → 默认铃声，issue=recordingMissing。
   写 renderKey，保存。
4. **预约紧前再查一次时间**：一次性的时刻不晚于「现在 + 5 秒」→ 抛 pastTime；已经过了截止时间的 end → 抛 timeout。
   用新 id 预约，**等它返回，期间不出闸门**。抛错 → 抛出（上限错误单独标出）。记录停在 pending。
5. status=active，scheduledFireDate（一次性的），issue 清空（recordingMissing 除外），保存。
6. 处理第 2 步那条待回收 R。
```

- 第 2 步先把状态写成 `pending`、第 5 步才写回 `active`，是为了堵住这个漏洞：补排失败的闹钟如果还挂着 `active`，过点以后会被对账当成「已响过」。
- 每次预约都用新 id 的理由：上一次用旧 id 的尝试到底成没成功，有时无从确认；换新 id 后，旧 id 不管当时是什么结果，都交给待回收去查、去撤。
- 第 4 步检查两次时间（第 0 步和预约紧前）：合成可能花掉十几秒，进来时还来得及的闹钟，到预约那一刻可能已经过点。
- 失败之后，调用方按自己的场景善后：新建 → 删记录（4.2）；对账补排 → 记录留着，issue=`notScheduled`，下轮再试（4.5）；打开开关 → 见下。

**开关和删除：**

- **打开开关**：isEnabled=true，保存，调 `ensureScheduled`。失败且原因不是没权限 → **把 isEnabled 改回 false 并保存，再抛错**（开关弹回去，提示原因；时间已过的提示「时间已经过了，先改时间」）。没权限 → 开关保持打开，记录是 `pending` + `notAuthorized`，拿到权限后自动排上。
- **关闭开关**：同一次保存里 isEnabled=false、systemAlarmID 清空、status=pending、插入待回收 { 旧 systemAlarmID }；然后 `processRetired(userInitiated: true)`（用户关掉一个正在响的闹钟，就是要它停，所以先 `stop`）。铃声文件保留。
- **删除 / 取消倒计时**：同一次保存里删除 AlarmItem、插入待回收 { systemAlarmID, soundFileName, recordingFile }；然后 `processRetired(userInitiated: true)`。取消没成功时记录留在待回收里重试，设置页会显示「有 N 个旧闹钟还没撤掉」。

### 4.5 对账

**触发**：App 启动、回到前台（`scenePhase == .active`）、`UIApplication.significantTimeChangeNotification`、`NSSystemTimeZoneDidChange`、闹钟权限变为已授权（`authorizationUpdates`【SDK】）、前台期间 `alarmUpdates`【SDK】有变化、用户改了默认声音或全局称呼。全部通过 `requestReconcile()`。

**合并与不空转：**

- 同一时刻只跑一轮对账。运行中再被触发，只记下「还有一次待办」；本轮结束后若有待办，再跑一轮，然后清掉待办。无论中间被触发多少次，最多补跑一轮。
- 对账自己改动系统闹钟会引起 `alarmUpdates`，从而触发下一轮。这不会形成循环，因为：一轮对账如果没有任何进展，它对系统闹钟的改动是零（4.3 的 auto 规则），不会引起新的 `alarmUpdates`；有进展的一轮之后，下一轮无事可做，同样零改动。

```
未授权 → 只显示提示，不改任何状态，结束。
任何一步读系统闹钟列表失败 → 中止本轮并提示。绝不把「读不到」当成「0 个」。

第 1 步：逐条处理待回收（3.2）。每条单独进出闸门。

第 2 步：取出所有 status != ended 的 AlarmItem 的 id，**按目标声音的引擎种类分组排好**（同一种引擎的挨在一起，少换端侧模型）。逐个：
  进闸门 → 重新读这条记录 → 重新查询它的系统预约 s → 处理 → 出闸门。

  关着的（isEnabled=false）：只做一件事——once 且钟面时间换算的时刻 D <= now → 归档为「已过期」。其余不管。
  s 正在响 → 跳过。

  一次性的（once、timer）先判断是否已结束。
  D = once：按当前时区把钟面时间换算成的时刻；timer：timerStartedAt + timerMinutes（与时区无关）。
    status=active 且 s 不在 且 scheduledFireDate <= now      → 已响过。
    s 不在 且 D <= now（其余情况，包括 pending 的）            → 已过期，无法证明响过。
    s 在 且 scheduledFireDate <= now                         → 不动，记一条日志。
    s 在 且 D != scheduledFireDate 且 D <= now（只有 once）    → 不动；issue=keepsOldTime。
    「已响过 / 已过期」的后续：once → 按 3.5 归档（同一次保存里清空铃声和预约字段）；timer → 删除记录，铃声进待回收。
    以上命中任何一条都不再往下走。

  status=pending，或 s 不在 → ensureScheduled(item, 维护截止时间)。   // 缺的补，立刻做，不受维护窗口限制
      失败且不是没权限 → 记录留着（pending），issue=notScheduled，下一轮再试。
  否则（active 且 s 在）：
    once 且 D != scheduledFireDate 且 D > now → replace(item, 当前配置, 维护截止时间, auto: true)。   // 时区纠正，不看 10 分钟窗口
    否则，若 10 分钟内要响 → 跳过。
    否则，若 铃声文件缺失 或 renderKey 过期 或 voiceFallback → replace(item, 当前配置, 维护截止时间, auto: true)。

第 3 步：统计「未知预约」= 系统里有、但既不是任何 AlarmItem 的 systemAlarmID、也不在待回收里的闹钟。
        不取消。数量写进报告，设置页显示并提供手动清理按钮。

第 4 步：删除 30 天前结束的记录（母带进待回收）。写一条 AppLog。
```

- 判断「已响过」的依据是两条证据同时成立：上次**成功预约**的时刻已过，且系统列表里已经没有它。Apple 文档说一次性闹钟响完并停止后会从 `alarms` 里移除（V2 真机确认）。钟面时间在当前时区下「已过」本身不是证据。
- 排程信息（scheduledFireDate）只在该闹钟自己预约成功后更新。没有全局的「上次时区」字段：是否需要重排，只看按当前时区算出的 D 和 scheduledFireDate 是否相等。倒计时的 D 永远等于 scheduledFireDate，所以永远不会因为时区重排。
- 自动清理只针对待回收里登记过的预约。未知预约可能是崩溃残留，也可能是我们没想到的情况，留给用户决定。
- 对账有实际改动时，首页顶部出一条可关闭的提示，如「时区变了，已按当地时间重新排好 2 个闹钟」「之前没排上的 1 个闹钟已经排好」。
- `pending` 的记录一律走 `ensureScheduled`，不去判断它上次是不是其实已经排上了：它会换一个新 id 重新预约，旧 id 进待回收，如果旧 id 当时确实落地了，会在那里被撤掉。
- 改默认声音、改全局称呼之后没有单独的批量流程：调一次 `requestReconcile()`。受影响的闹钟 renderKey 对不上了，对账会逐个替换；没换成的保持原样，等下一轮。
- `keepsOldTime` 在这条闹钟下一次预约成功、被编辑或结束时清掉。

### 4.6 时区

- 每周重复用 `.relative`，系统自己跟随时区【已核实】，App 不管。
- 倒计时用 `.fixed(绝对时刻)`，与时区无关，不重排（A24）。
- 某一天的一次性闹钟用 `.fixed(Date)`，是绝对时刻，不跟随时区【已核实】。库里存钟面时间，换算规则见 5.5。时区变化后的三种情况（对账第 2 步）：
  - 新时区下钟面时间还在将来 → 按新时区重排（A19）。
  - 新时区下钟面时间已过，但原预约还没响 → 保留原预约，注明「仍按原定时刻响」（A20）。例：上海 06:30 设了 07:00 的闹钟，切到东京后当地是 07:30，它会在东京 08:00 响。不归档、不取消。
  - 原预约 30 秒内就要响 → 不动。
- App 没被打开期间不会重排，一次性闹钟按旧时区的绝对时刻响。已知限制，设置页写一句「出差换时区后请打开一次 App」。

### 4.7 闹钟权限被拒

- 引导第 3 步先用一屏大白话解释「需要允许闹钟，不然到点不会响」，再触发系统弹窗。
- **还没问过权限时**（`notDetermined`）：界面发起的保存，先在闸门外、截止时间起算之前调 `requestAuthorization()`，用户点完再往下走。B1a 的最简界面和调试页也要有一个「申请闹钟权限」的入口。Siri 和快捷指令在后台弹不出系统授权框，`notDetermined` 一律按没权限处理。
- 被拒后：首页顶部常驻红条「闹钟权限没开，所有闹钟都不会响」+「去设置」（`UIApplication.openSettingsURLString`）。仍允许新建和编辑闹钟，记录停在 `pending`。倒计时在没权限时不能建（建了也没意义），直接提示去开权限。
- 监听 `authorizationUpdates`，一旦变为已授权立即对账，把所有 `pending` 的排上。
- Intent 里遇到未授权（含后台里的 `notDetermined`）：闹钟的记录照存，回复「还没设成：请先打开阿古闹钟，允许闹钟权限。开了以后会自动排上」。
- 设置页固定一行提示：别把本 App 设成「隐藏」或「需要面容 ID」，否则闹钟会静默失败【已核实，Apple FAQ】。

### 4.8 日志

`AppLog` 是持久化的本地日志（沿用冒烟测试 `TestLog` 的做法），只在调试页可见。**字段白名单**，只允许记：

- 时间戳、事件名、闹钟 id 和系统闹钟 id 的前 8 位、引擎种类、耗时、数量、错误的 domain 和 code、云端 request_id。

不在白名单里的一律不记。特别是：识别到的原话、句子文本、称呼、事项、声音样本、云端完整响应、任何 URL、API key。

---

## 5. 中文语音设闹钟

### 5.1 识别：只在手机本地识别

**MVP 用 `SFSpeechRecognizer(locale: zh-CN)`，强制端侧识别；用 `SpeechToText` 协议隔开，以后可换。**

核实结果：

- `SFSpeechRecognizer` 在 iOS 27.2 SDK 里没有弃用标记【SDK】。在 Mac 上实测：zh-CN 的 `supportsOnDeviceRecognition` 为 true【一手核实，仅 macOS】。手机上以 V11 为准。
- iOS 26 的新接口（`SpeechAnalyzer` 体系里的 `SpeechTranscriber` 和 `DictationTranscriber`）在 Mac 上实测都支持 zh-CN【一手核实，仅 macOS】。`DictationTranscriber` 是这套新接口里照顾旧机型的那个模块，不是 `SFSpeechRecognizer` 的替身。手机上哪些机型可用，Apple 不公布。

选 `SFSpeechRecognizer` 的理由：我们只识别一句十来个字的话，新接口的长音频优势用不上；实现量最小。

**强制端侧，不走服务器（A6 和 V11 的统一口径）**

- 请求上恒设 `requiresOnDeviceRecognition = true`。用户说的话不离开手机。
- `supportsOnDeviceRecognition == false` 的手机：**不开始聆听**，提示原因（见下面「不可用时说什么」），并给「手动设」。
- 所以不需要「联网识别的首次说明」、不需要「已读」标记、也没有「没有网络」这种错误。Info.plist 里语音识别的用途说明改成只说本地识别（2.2）。
- V11 通过 → A6 必须通过。V11 不过 → 这台手机上按住说话整个不可用，B2 无法验收，回评审改用 `SpeechAnalyzer` 体系再测。

**权限：第一次按下只申请，不聆听**

- 麦克风和语音识别两个权限里有任何一个还没问过：这一次按下**只做申请**，不录音、不聆听。两个都申请完以后提示「好了，再按住说一次」。（边弹系统授权框边录音，录到的是用户点「允许」的那几秒。）
- 麦克风权限复用已有的 `MicAccess`（B3'b）。
- `SFSpeechRecognizer.requestAuthorization` 是回调式的，用 continuation 包成 `async`，回调可能不在主线程。
- 任何一个被拒绝或受限：说明原因 +「去设置」+「手动设」。

**不可用时说什么**

`isAvailable == false` 或不支持端侧时，按原因给具体指引，不笼统地说「不可用」：

| 情况 | 提示 |
|---|---|
| 听写或 Siri 被关掉了 | 「请到 设置 → 通用 → 键盘 打开『启用听写』」 |
| 中文的听写资源还没下载 | 「请到 设置 → 通用 → 键盘 → 听写语言 里勾上『普通话』，连着 Wi-Fi 等它下载完」 |
| 这台手机不支持本地识别中文 | 「这台手机不支持离线识别中文，请用右上角的＋手动设」 |

分不清是哪一种时，把前两条都列出来。

**协议**

```swift
protocol SpeechToText {
    func start() -> AsyncThrowingStream<SpeechEvent, Error>   // 出错时以错误结束
    func stop() async throws -> String                          // 结束录音，返回最终文本
    func cancel()                                               // 丢弃这次录音
}
enum SpeechEvent {
    case started                 // 引擎真的跑起来了，可以说话了
    case text(String)            // 当前识别到的整句（中间结果）
    case level(Float)            // 输入音量，0 到 1，给界面画音量条
}
```

- `shouldReportPartialResults = true`，`addsPunctuation = false`，`taskHint = .dictation`。不设 `contextualStrings`。
- 音量从同一个 tap 里算，随 `level` 事件给出。

**音频链路：启动顺序写死**

启动（任何一步失败都按「流错误」处理，走 5.3 的兜底）：

1. 停掉正在播的任何试听。
2. `AVAudioSession` 设类别（`.record`；并打开 `setAllowHapticsAndSystemSoundsDuringRecording(true)`，否则录音期间震动出不来）。**不加蓝牙免提（HFP）选项**。
3. `setActive(true)`。
4. **新建**一个 `AVAudioEngine`（每次聆听都新建，不复用）。
5. 读输入节点的格式，**校验采样率和声道数都大于 0**（音频路由异常时会拿到全 0 的格式，装 tap 会直接崩）。
6. 装 tap（iOS 27 上用带 error 返回的新接口）。
7. 启动引擎。成功后才发出 `started`：**「可以说了」的震动和「我在听…」的文案都等这一刻才给**。

结束（按这个顺序）：拆 tap → 停引擎 → 对识别请求调 `endAudio` → `setActive(false, options: .notifyOthersOnDeactivation)`。

**`ListeningSession`：按住说（B2 只做这一种）**

状态：空闲 → 申请权限中 → 启动中 → 聆听中 → 收尾中 → 空闲。

- 按下 → 启动。松手 → 进入「收尾中」，调 `stop()`。
- **松手后的判定**：
  - 最多等 1.5 秒拿最终结果，这段时间界面显示「正在识别…」。
  - **只要松手前出现过非空的中间结果，之后不管最终结果是空、还是来了任何错误、还是等超时了，都用最后那次中间结果出卡片。**
  - 没有任何非空结果 → 「没听清」。「没听清」包括两种：识别器报没检测到语音（错误码 1110）；结果去掉空白和标点后是空的。
  - 我们自己调 `cancel()` 引起的「请求被取消」错误（错误码 301）直接吞掉，不显示。
- 按住不足 0.3 秒 → 当作误触，提示「按住说话」，不出卡片。
- **手指上滑超过阈值（80pt）进入取消态**，此时松手 → `cancel()`，什么都不发生；滑回来恢复。
- **按住期间识别流自己正常结束了**（识别器认为说完了）→ 按松手处理，立刻收尾出结果。不把最终结果存着干等用户松手。
- **以下情况一律 `cancel()`**：手势被系统取消或失败；App 离开前台活跃状态；音频被打断（来电、闹钟响）；收到音频引擎配置变化的通知（插拔耳机）。
- **硬上限 30 秒**：按住满 30 秒自动按松手处理。
- **上一轮没收尾完之前，主按钮不可按**（否则识别器会报「上一个请求还在进行」，错误码 1100）。
- 自动听模式（由 `SpeakToSetIntent` 唤起、靠停顿判断说完）B2 不做，留到 B4。

**手势：不依赖 SwiftUI 的 `onEnded`**

SwiftUI 的按住手势在被系统打断时不保证回调结束，会出现「松手了还在录」。做法：

- 用 `UIGestureRecognizerRepresentable` 包一个 `UILongPressGestureRecognizer(minimumPressDuration: 0)`。
- `.began` → 按下；`.changed` → 按位移更新是否处于取消态；`.ended` → 按松手时的位移判「确认」还是「取消」；**`.cancelled` 和 `.failed` → 一律 `cancel()`**。
- 主按钮全程是同一个视图，放在首页的 `safeAreaInset(edge: .bottom)` 里，**不放进 `List`**（列表会抢手势、会重建单元格）。
- 聆听层是盖在首页上的一层，**不拦触摸**（`allowsHitTesting(false)`），手指始终按在主按钮上。

**B2 的范围（界面）**

- 聆听时只显示**纯文字**的转写和一个**音量条**。时间和事项的实时高亮、波形动画留到 B1b。
- 不在按下时加载端侧模型。等真机上量出冷加载的时间（V22、V27）再定：**如果冷加载加首句超过 5 秒，就改成在松手出卡片的时候预加载**（用户核对卡片的那几秒正好用来加载）。
- 无障碍：主按钮的标签是「按住说话设闹钟」，提示里说明「也可以用右上角的加号手动设」。打开「减弱动态效果」时，音量条换成一个不动的「我在听…」，取消态只变色和文案。

### 5.2 解析策略：纯规则，不用 NSDataDetector

**推荐：自己写规则解析器 `UtteranceParser`，放在 AguCore。**

不用 `NSDataDetector` 的原因：它只返回一个 Date，不告诉你哪部分是用户明说的、哪部分是它猜的；不认「每周一三五」「工作日」；行为随系统版本变，没法写确定的测试。

**取舍原则：解析器只覆盖常见说法。** 认不出的说法落到确认卡让用户手动改，这是设计的一部分，不是缺陷。新增规则的门槛是「不加就会悄悄排错」；只是「认不出」的，列进本节末尾的「不处理」。

```swift
struct ParseContext { var now: Date; var timeZone: TimeZone }   // 只注入这两样。解析器不读系统时钟，
                                                                // 日历在内部自建：公历，一周从周一开始

struct ParsedAlarm {
    var schedule: DraftSchedule?         // 只有完整且合法时才非空
    var parts: ParsedParts               // 已经认出的分量，schedule 为空时也保留，给确认卡预填
    var task: String?
    var flags: Set<ParseFlag>            // .ampmGuessed .timeGuessed .dateGuessed .noTime .pastTime
                                         // .invalidDateTime .durationOutOfRange .unrecognized
    var spans: [ParsedSpan]              // 被认出的片段位置和种类（time / task），给界面高亮用
}

struct ParsedParts {
    var year: Int?, month: Int?, day: Int?    // 认出的日期
    var dateIsExplicit: Bool                  // 日期是用户明说的，还是按「下一个该钟点」推的
    var weekdayMask: Int?                     // 认出的重复规则
    var hour: Int?, minute: Int?              // 认出的钟点（换算后）
    var timerMinutes: Int?                    // 认出的时长（可能超出范围）
}
func parse(_ utterance: String, context: ParseContext) -> ParsedAlarm
```

`spans` 的位置用**原句的字符（Character）下标**。预处理只做逐字一对一的替换，不增删字符，所以下标不变。

**总原则：不改写句子。** 解析器只在原句里「认出并吃掉」时间片段，数字换算只发生在被吃掉的片段内部。事项取自没被吃掉的**原始字符**（转半角之前的），一个字都不改，全角标点也保留。

**五条通则：**

1. **忽略空白**：片段内部和片段之间的空白不影响匹配（「明早 7 点」等于「明早7点」）。事项里的空白原样保留。
2. **最前、最长**：同一步里有多个模式能匹配时，取起点最靠前的；起点相同取最长的（「三点一刻」不会只吃到「三点」）。第 2 步的重复规则例外，它按列出的先后顺序试。
3. **每类只吃第一个**：重复规则、日期、时段、钟点各只吃第一个。后面再出现的留在事项里（「明天早上8点提醒我晚上给妈妈打电话」的事项是「晚上给妈妈打电话」）。
4. **数字的左边界**：片段开头的那个数，左边不能紧挨数字、中文数字、「百」「千」、小数点、「点」。否则这个片段不成立。
5. **连接残字一并吃掉**：两个时间片段之间的「的」（「明天的早上8点」）、钟点后面紧跟的「左右」「的时候」、时间片段前面紧挨的「在」「请在」，都算进片段里，不留给事项。「在」的前一个字是「现」时不吃（「现在8点」的「现在」留在事项里，不拆成半个词）。

记号：

- `N`：一个数。阿拉伯数字串（最多 4 位），或中文数字（由 `零一二两三四五六七八九十` 组成，值 0 到 99，「两」= 2）。
- `W`：一个星期几。`(周|星期|礼拜)` 后面紧跟 `一二三四五六日天` 之一。单个的 `W` **不认阿拉伯数字**；阿拉伯数字只在「每周 + 一串」的序列写法里认（见第 2 步）。「周报」「周年」「周末」都不是 `W`。
- `后`：`后`、`以后`、`之后` 三种写法等价。
- 时段词：`凌晨` | `半夜 夜里 深夜 午夜` | `早上 早晨 清晨 一早 上午` | `中午` | `下午 傍晚` | `晚上 夜晚 晚间`。另有两个单字时段 `早`、`晚`，**只在紧贴钟点前面时才算**（「早7点」「晚8点」），分别等于早上、晚上。两个例外：前一个字是「最」时不算（「最晚9点」的「晚」不是时段）；后面是**不带分钟的中文「一点」**时不算，而且这个「一点」也不算钟点（「晚一点提醒我」「早一点叫我」说的是「晚一些」「早一些」）。带了分钟的照常算（「早一点半」「晚一点十分」）；写成阿拉伯数字的「晚1点」也照常算。这个例外只针对单字的「早」「晚」：前一个字是「夜」「傍」时，那是完整的时段词「夜晚」「傍晚」，后面的「一点」照常算钟点（「夜晚一点」是 1 点）。

**处理顺序（顺序本身是规格；每一步只在还没被吃掉的文字上匹配）：**

0. **预处理**（全句只做这三件）：全角字符转半角（逐字替换，只用于匹配）；首尾空白不参与匹配；**超过 100 个字符的句子直接判 `.unrecognized`**（正常说一句话到不了这个长度，也免得规则在超长文本上耗时）。
1. **时长（倒计时）**。最先匹配。**命中则结果是倒计时，第 2 到 7 步全部跳过**，句子里其余文字都归事项。
   - 单位词：`分钟`、`小时`、`刻钟`、`秒`。时长表达式由一到两段组成：`N(个)?小时`、`N个半小时`、`半(个)?小时`、`N分钟?`（跟在小时后面时「钟」可省）、`一刻钟`（15 分钟）、`三刻钟`（45 分钟）、`N秒`。
   - 四种触发形式：`时长 + 后`（「15分钟后」）；`再?过 + 时长`（「过10分钟」「再过10分钟」）；`(倒计时|计时|定时) + 时长`（「倒计时5分钟」）；`时长 + 的? + (倒计时|计时)`（「5分钟倒计时」「十分钟的倒计时」）。光有时长没有这四种触发的不算。
   - **和钟点的区分**：时长一定带单位词「分钟 / 小时 / 刻钟」并带触发形式；钟点一定带「点」或冒号。「半小时后」是时长，「7点半」是钟点，两个模式没有交集。
   - **时长里的数字写法放宽识别、从严接受**：数字位置上出现小数（「1.5小时后」「一点五小时后」）、带「百」「千」的中文数（「一百二十分钟后」）、超过 4 位的数字串，整个片段**照样按时长吃掉**，但结果一律 `.durationOutOfRange`。这样既不会被别的规则截成「5 小时」「20 分钟」，也不会数值溢出。想说一个半小时，说「一个半小时后」。
   - **范围**：换算成分钟后必须是 1 到 1440 的整数。出现「秒」的一律不接受。超出范围、带秒、或上一条的写法 → `schedule = nil`，置 `.durationOutOfRange`。
   - 结论：**不支持秒级，最短 1 分钟。** 原因：合成加预约本身要几秒；朗读模板按分钟说；一分钟以内的事不值得设闹钟。
2. **重复规则**。按下面的先后顺序试，前面的命中了就不再试后面的（范围窄的在前，「每天」垫底，所以「工作日每天」是工作日）。命中之后，句子里剩下的「每天」「天天」一并吃掉，不改变集合。
   - 区间：`(每个?)?W(到|至)(W|单个星期字)`（「周一到周五」「每周一到五」「每周一到周五」）。
   - 序列和并列（这两条都试，取吃得更长的那个）：
     - 序列：`每个?` + `(周|星期|礼拜)` + 一串星期。星期可以写成汉字（`一二三四五六日天`），也可以写成阿拉伯数字 1 到 7（语音识别有时把「一三五」写成「135」；不认的话这句会悄悄排成明天的一次性闹钟）。**数字既可能是星期也可能是钟点，按下面三条分清：**
       - **汉字星期串**：最后一个字如果紧跟「点」或冒号，把它还给钟点（「每周一三五六点起床」= 一三五，六点）；还完至少要剩一个字。
       - **汉字星期串后面跟着的阿拉伯数字**：这串数字后面（中间可以再隔着别的数字）连着「点」或冒号，就**整串留给钟点**，一个都不算星期（「每周一10点」= 周一，10 点；「每周五18点」= 周五，18 点；「每周二14:30」= 周二，14:30；「每周一3点」= 周一，3 点）。后面没有「点」和冒号时才算星期。
       - **纯阿拉伯数字的星期串**（「每周」后面直接是数字）：末位紧跟「点」或冒号时还给钟点（「每周1357点」= 一三五，7 点）；**取到的串后面如果紧跟 0、8、9，这一条不成立**（「每周18点」「每周10点」「每周20点」里的数字是钟点，不是星期）。
       - 参考实现（审查方已在代码副本上验证，180 个用例全过）：`每个?(?:周|星期|礼拜)(?:[一二三四五六日天]+(?![点:])(?:[1-7]+(?![0-9]*[点:]))?|[1-7]+(?![点:089]))`
       - 认出来的星期集合里只要有阿拉伯数字，就置 `.dateGuessed`，卡片上星期一栏标黄。
       - 「每周18点叫我」这种**只说了每周、没说星期几**的：不算重复，按没说日期处理，排成一次性，「每周」两个字留在事项里（见本节末尾「不处理」）。
     - 并列：`每个?W((和|跟|、|,)?W)*`（「每周二和周四」「每周一周三周五」，分隔词可省）。
   - `(每个?)?工作日` → 一到五。
   - `(每个?)?周末` → 六日。**匹配起点前面那个字是「这」「本」「下」「个」时不算重复**（「这周末」「下个周末」），交给第 3 步。「每个周末」是从「每」开始匹配的，不受影响。
   - `每天`、`每日` → 七天。`每晚`、`每早` → 七天，并带出时段晚上、早上。`天天` → 七天，但**前一个字是「今」「明」「后」时不算**（「今天天气」里的「天天」不是重复）。
3. **日期**（仅当第 2 步没命中）
   - `(N年)?N月N[号日]`；`(下个?月|这个?月|本月)N[号日]`；`每个?月N[号日]`；`N[号日]`。补全和合法性见第 5 步。
   - **单独的 `N[号日]` 有右边界**：后面必须紧跟时段词、钟点、「的」、触发词，或者已到句末，才算日期。「3号线」「一日游」不是日期。带「月」的写法没有这个限制。
   - `今天 明天 后天 大后天`；`N天后`、`N(个)?(周|星期|礼拜)后`（今天加 N 天或 7N 天，是日期不是时长）；复合词 `今早 今晚 明早 明晚`（后面可多一个「上」：今晚上、明早上）拆成日期 + 时段。
   - `(下下?|这|本)个?W`、单独的 `W`。`下W` = 下一个周一到周日里的那天；`下下W` 再加 7 天；`这W`、`本W` = 本周那天；单独的 `W` = 最近的将来那天（恰好是今天时见第 6 步）。
   - `(这|本|下)个?周末` → 那一周的周六，置 `.dateGuessed`。
   - **深夜规则**（待作者确认，0.1 第 1 条）：`now` 的钟点在 00:00 到 04:59 之间时，「明天、明早、明晚」指**今天这个日历日**，「后天」指日历上的明天，「大后天」指日历上的后天，并置 `.dateGuessed`。「今天、今早、今晚」不受影响，仍指日历上的今天。这条是 M1 的核心场景：半夜 12 点半说「明早7点叫我」，要的是几小时后那个早晨，不能排到后天。
     - 日期是靠这条规则换来的时，第 6 步猜上午下午**按「说了别的日子」那一条**（1 到 5 点下午，6 到 11 点上午），不按「日期恰好是今天」那一条。用户嘴上说的是「明天」，不是「今天」。
     - 换算之后算出的时刻如果已经过了（凌晨 3 点说「明天凌晨2点」），**退回日历上的明天**（后天、大后天同理各退回日历本义），仍然置 `.dateGuessed`。不报过期。
4. **钟点和时段**
   - 钟点：`N点(钟)?`、`N点半`、`N点N分`、`N点一刻`、`N点三刻`、`N:NN`（冒号两边都是数字才算，`19:30` 整体是一个片段）。
   - **省略「分」时，分钟只接受三种写法**：两位阿拉伯数字（「8点05」「9点45」）、「零X」（「8点零五」）、不小于十的中文数（「8点十五」）。其他情况「点」后面的数字不算分钟（「7点一起吃饭」是 7 点，「8点三个人开会」是 8 点）。
   - `N点整`：「整」只在后面紧跟触发词、「的」、或句末时才一起吃掉（「7点整叫我」吃掉；「3点整理材料」「3点整个团队开会」不吃）。
   - **区间**：一个钟点后面紧跟 `(到|至|-|~)` 再跟另一个钟点（可带时段），整段吃掉，**只用起点排程**。
   - 时段取哪个，按这个优先顺序：紧贴在钟点前面的时段词（含单字「早」「晚」，和钟点一起吃掉）；第 2、3 步带出的时段（每晚、每早、今早、今晚、明早、明晚）；句子里第一个时段词。只吃这一个。
5. **合法性**（不合法 → `schedule = nil`，置 `.invalidDateTime`，不自动改成别的日子或时间）
   - 小时必须 0 到 23，分钟必须 0 到 59。「25点」「7点60分」不合法。
   - 年份只认四位阿拉伯数字。两位数年份（「26年12月9号」）、中文数字年份都判不合法。
   - 年月日用 `DateComponents.isValidDate(in:)` 校验（只验年月日，时分按上面的范围另查）。写了年份的日期必须真实存在。「2月30号」「2027年2月29号」不合法。
   - 没写年份的 `N月N号`：取从今天起**最近的一个真实存在**的该月该日（今天也算）。落到今年以外的年份时置 `.dateGuessed`（「12月3号」在 12 月 4 日说，排到明年，卡片上年份标黄）。任何年份都不存在的（2月30号）不合法。
   - 只有 `N号`：取从今天起最近的一个真实存在的该日（今天也算）。`下个月N号`、`这个月N号` 取指定的那个月；该月没有这一天则不合法。
   - `每个月N号`：我们没有每月重复。按单独的 `N号` 处理成一次性，并置 `.dateGuessed`，让用户在卡片上看到「只响一次」。
6. **小时换算**
   - 带时段时：

     | 时段 | 小时 H | 结果 |
     |---|---|---|
     | 早上、上午一组 | 任意 | 原样 |
     | 中午 | 12 → 12 点；1、2 → 13、14 点 | 其余原样 |
     | 下午、傍晚 | 1 到 11 → 加 12 | 12 → 12 点 |
     | 凌晨 | 12 或 0 → 当天 0 点 | 其余原样 |
     | 晚上一组（含夜晚、晚间、单字「晚」） | 5 到 11 → 加 12 | 12、0、1 到 4 → 0 点或 1 到 4 点，**跨日** |
     | 半夜一组（含夜里、深夜、午夜） | 6 到 11 → 加 12 | 12、0、1 到 5 → 0 点或 1 到 5 点，**跨日** |
     | 任意 | 13 及以上 | 按 24 小时制原样，忽略时段词 |

   - **跨日**的含义：明说了日期（含今晚、明晚、周X）→ 日期加一天（「今晚12点」「今晚0点」「今晚1点」都是明天凌晨）；每周重复 → **星期集合整体后移一天**（每周一晚上 12 点 = 每周二 00:00；每周日晚上 12 点 = 每周一 00:00）；没说日期 → 不加，按「下一个该钟点」算。
   - 没有时段且小时 ≥ 13 或等于 0：按 24 小时制原样。
   - 没有时段且小时 = 12：**一律按中午 12 点**，置 `.ampmGuessed`。要半夜必须说「晚上/半夜/凌晨 12 点」。
   - 没有时段且小时 1 到 11：置 `.ampmGuessed`，按下面顺序猜：
     - 事项提示优先：含 `起床 早饭 早餐 晨跑` → 上午；含 `睡觉 晚饭 晚餐` → 下午或晚上。
     - 每周重复：1 到 5 点 → 下午；6 到 11 点 → 上午。
     - 没说日期：在今天和明天的「H 点」「H+12 点」四个候选里（有事项提示时只剩两个）取**最早的将来时刻**。
     - 解析出的日期恰好是今天（不管是怎么说的：「今天」「12月4号」「这周五」，或单独的 `W`；**靠深夜规则换来的不算**）：在今天的两个候选里取最早的将来时刻。都过了：单独的 `W` → 改到下周同一天，按下一条；其余说法 → 过期。
     - 说了别的日子：1 到 5 点 → 下午；6 到 11 点 → 上午。
   - 单独的 `W` 恰好是今天、且带了时段：时间没过就是今天，过了就是下周同一天。
7. **缺项与过期**
   - 有时段没钟点（「明天早上叫我起床」）：按时段给默认值（早上 7:00、中午 12:00、下午 15:00、晚上 20:00、凌晨 5:00），置 `.timeGuessed`。没说日期且这个默认时间今天已过 → 明天。**半夜、夜里没有默认值，按 `.noTime` 处理。**
   - 时段、钟点都没有：`schedule = nil`，置 `.noTime`。
   - 有钟点没日期也没重复：取下一个该钟点（今天没过就今天，过了就明天）。
   - 算出的一次性时刻不晚于 now：`schedule = nil`，置 `.pastTime`。只有「没说日期」和「单独的 W」会自动往后顺延；用户明说了日期的（今天、12月4号、这周三）一律不顺延。
8. **事项**：把没被吃掉的**原始字符**按原顺序拼起来，然后依次——
   - 记号。套话动词 `V` = `设置|设定|添加|新建|设|定|订|建|加|来`。触发词 = `再?` + （`提醒(我|一下我|我一下)?`、`(叫|喊|通知)(我|一下我|我一下)`、`叫醒我?` 三者之一）+ `(一下|一次)?(去|要|该|记得)?`。「叫、喊、通知」必须带「我」才算（「叫外卖」「通知大家开会」里的不算）。
   - 剥开头的设闹钟套话：`^(请|麻烦)?(帮我|给我)?V(一?个)?的?(闹钟|提醒|倒计时)`。**末尾的名词必须有**（所以「加班」「订票」「帮我妈买药」不会被动到）。
   - **首尾成对的套话**：结尾是「的闹钟 / 的提醒 / 的倒计时」时，把它剥掉；开头的 `(请|麻烦)?(帮我|给我)?V(一?个)?` **只有在原句里紧挨在一个时间片段前面时**才一并剥掉（判断方法：这段套话最后一个字的下一个字，是被吃掉的时间片段的第一个字）。「帮我设一个明早7点起床的闹钟」里「帮我设一个」后面就是「明早7点」，剥掉，事项是「起床」；「明天8点加班的闹钟」里「加」后面是「班」，不剥，事项是「加班」。这一步在剥触发词之前做。
   - 剥**第一处**触发词（连同它前面紧挨的 `(请|麻烦)?(帮我|给我)?`），不管它在句首、句中还是句尾（「开会提醒我一下」的事项是「开会」）。只剥一处。
   - 清理首尾，**反复做到不再变化为止**：去掉首尾的空白和标点；剥开头的「的时候 / 我要 / 我得 / 要 / 该」；剥结尾的「的闹钟 / 的提醒 / 了 / 吧 / 啊」。
   - 剩下的如果只是套话残渣（整体匹配 `(请|麻烦)?(帮我|给我)?V(一?个)?的?`）→ 置空。
   - 剩下为空则 `task = nil`。
9. **完全没听懂**：第 1 到 4 步一个片段都没命中，没有触发词，也没有「闹钟 / 提醒 / 倒计时」这几个词 → 置 `.unrecognized`，并且 **`schedule = nil`、`task = nil`**。
   - 只命中了日期词的（如「今天天气怎么样」）按 `.noTime` 处理，出卡片让用户自己取消，不去猜意图。
   - 「帮我定个闹钟」这种没有时间、但明说了要设闹钟的，按 `.noTime` 处理，出卡片并展开时间选择。

**不处理（落到确认卡手动改）：**

- 「差五分八点」这类口语。「早一点叫我」「晚一点提醒我」不会被误排成 1 点，但也排不出时间，落到卡片选时间；其他位置上「一点」作「一些」解的歧义不处理。
- 「现在8点」里的「现在」会留在事项里。
- 农历和节日；「月底」「下旬」；「一会儿」「等下」这类没有数字的时长。
- 每月重复、每年重复。「每个月1号」会排成一次性并标黄。
- 只说「每周」没说星期几（「每周18点叫我」）：排成一次性，事项里会留着「每周」两个字，卡片上一眼能看出来，用户自己切到「每周重复」选星期。
- 时长里的小数和超过 99 的中文数（「1.5小时后」「一百二十分钟后」）：卡片切到倒计时样式让用户自己选时长。说成「一个半小时后」「两小时后」可以认。
- 省略「分」的个位分钟（「8点5」「8点五」）：只认到 8 点。
- 「晚上5点」按下午 5 点算。想说凌晨 5 点请说「凌晨5点」或「早上5点」。
- 「7点整开会」这类「整」后面直接跟事项的：「整」会留在事项里。
- 一句话里设多个闹钟；同一句里有两个日期或两个钟点（只用第一个）。
- 「明天8点提醒我晚上给妈妈打电话」这类钟点没带时段、事项里又有时段词的：会取到事项里的那个时段。说成「明天早上8点…」就对了。

### 5.3 确认卡片与兜底

在 App 里，语音结果**永远先出卡片**，不自动保存。卡片用 `parts` 预填已经认出的分量，所以即使没法直接保存，用户也只需要补缺的那一项。

**B2 的卡片复用已有的表单**（`AlarmFormView`），加四样：预填、顶部一行「你说：……」、黄色和红色的标注、倒计时分支。9.5 画的专用版式、卡片上的试听、改称呼和手写整句留到 B1b。

| 解析结果 | 卡片表现 |
|---|---|
| 完整 | 所有字段填好，主按钮可点，一下保存 |
| `.ampmGuessed` | 时间栏标黄：「我猜是下午，点时间可改」；主按钮可点 |
| `.timeGuessed` | 时间栏标黄，提示「没听到几点，先填了 7:00」；主按钮可点 |
| `.dateGuessed` | 日期栏标黄，写出完整日期（不在今年的带年份）；主按钮可点 |
| `.noTime` | 时间栏标红并自动展开时间选择；已认出的日期和事项照填；主按钮不可点，直到选了时间 |
| `.pastTime` | 时间栏标红「这个时间已经过了」；主按钮不可点 |
| `.invalidDateTime` | 出问题的那一栏标红「没有这个日期或时间」；主按钮不可点 |
| `.durationOutOfRange` | 切到倒计时分支，时长栏标红「倒计时按分钟设，最短 1 分钟，最长 24 小时」并展开时长选择；主按钮不可点 |
| `.unrecognized` | 不出卡片：显示听到的原话 +「没听出要设闹钟」+ 三个按钮「再说一次 / 手动设 / 取消」 |
| 没听清（5.1） | 提示「没听清，再按住说一次」 |
| 流错误（引擎起不来、被打断等） | 显示对应的大白话原因 +「再说一次 / 手动设」 |
| 权限被拒、识别不可用 | 按 5.1 的提示 +「去设置」（适用时）+「手动设」 |

**卡片上的状态规则**

1. **日期跟不跟着钟点走**，看 `parts.dateIsExplicit`：
   - 用户没明说日期：日期始终等于「下一个该钟点」所在的那天。用户切上午/下午、改小时或分钟，日期都跟着重算（把 7 点改成已经过去的钟点，日期自动变成明天）。
   - 用户明说了日期：日期不动。改完时间如果已经过了，时间栏标红，不自动改日期。
   - 用户在卡片上亲手选过日期之后，按「明说了」处理。
2. **`.invalidDateTime`**：空着的那一栏标红，**必须用户亲手选过才解禁**。不许因为「日期是空的」就按第 1 条的「没说日期」自动补一个。
3. **`.pastTime` 的预填**：`parts` 里是一个已经过去的时刻。日期选择器限定了不能早于今天，直接塞一个过去的日期会显示错乱。做法：选择器照常限定范围，过去的日期不塞进选择器，在这一栏用文字显示「原来说的是 12月4日 09:00，已经过了」，让用户重新选。
4. **主按钮能不能点，由一个纯函数决定**，和服务的校验一致：
   - 每周重复：星期集合不为空。
   - 一次性：时刻晚于「现在 + 5 秒」（和 `AlarmService` 的校验用同一个数）。
   - 倒计时：时长在 1 到 1440 分钟。
   - 另外：没有任何一栏处于「红」的状态。
5. **标注的规矩**：同一栏既该标红又该标黄时显示红的；用户亲手改过的栏去掉标注。
6. **倒计时的「约 HH:mm 响」随时间刷新**（卡片开着的时候，每过一分钟这个时刻就往后挪一分钟）。
7. **保存**：沿用已有的 `withBackgroundTask { saveFromApp }`。保存返回「没有闹钟权限」时，**卡片照样关掉**（记录已经留在库里，首页会显示「没排上：没有闹钟权限」和去设置的入口），不让用户停在卡片上反复点。其他失败留在卡片上显示原因。

卡片顶部始终显示听到的原话（灰色小字），方便用户看出是听错还是解析错。

### 5.4 解析测试用例

这几张表原样落成 AguCore 的表驱动测试。倒计时的期望值是时长（解析器不算响铃时刻）。

**表一：now = 2026-12-04（周五）10:00，时区 Asia/Shanghai。**

| # | 输入 | 期望时间 | 期望事项 | 标记 |
|---|---|---|---|---|
| 1 | 明早7点叫我健身 | 一次性 2026-12-05 07:00 | 健身 | |
| 2 | 12月9号晚上7点提醒我参加活动 | 一次性 2026-12-09 19:00 | 参加活动 | |
| 3 | 后天下午3点半开会 | 一次性 2026-12-06 15:30 | 开会 | |
| 4 | 下周三晚上8点提醒我给妈妈打电话 | 一次性 2026-12-09 20:00 | 给妈妈打电话 | |
| 5 | 今晚11点叫我睡觉 | 一次性 2026-12-04 23:00 | 睡觉 | |
| 6 | 每天早上6点半叫我起床 | 每周 一二三四五六日 06:30 | 起床 | |
| 7 | 每周一三五早上7点健身 | 每周 一三五 07:00 | 健身 | |
| 8 | 工作日早上8点提醒我打卡 | 每周 一二三四五 08:00 | 打卡 | |
| 9 | 每个周末上午10点叫我去跑步 | 每周 六日 10:00 | 跑步 | |
| 10 | 半小时后叫我关火 | 倒计时 30 分钟 | 关火 | |
| 11 | 20分钟后提醒我收衣服 | 倒计时 20 分钟 | 收衣服 | |
| 12 | 两个小时后叫我吃药 | 倒计时 120 分钟 | 吃药 | |
| 13 | 一个半小时后叫我 | 倒计时 90 分钟 | 无 | |
| 14 | 3点叫我开会 | 一次性 2026-12-04 15:00 | 开会 | ampmGuessed |
| 15 | 7点半叫我起床 | 一次性 2026-12-05 07:30 | 起床 | ampmGuessed |
| 16 | 明天3点开会 | 一次性 2026-12-05 15:00 | 开会 | ampmGuessed |
| 17 | 明天7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| 18 | 12月25号早上8点提醒我交报告 | 一次性 2026-12-25 08:00 | 交报告 | |
| 19 | 1月3号下午2点提醒我取快递 | 一次性 2027-01-03 14:00 | 取快递 | dateGuessed |
| 20 | 9号上午9点开会 | 一次性 2026-12-09 09:00 | 开会 | |
| 21 | 3号上午9点体检 | 一次性 2027-01-03 09:00 | 体检 | |
| 22 | 大后天中午12点提醒我订票 | 一次性 2026-12-07 12:00 | 订票 | |
| 23 | 今晚12点提醒我抢票 | 一次性 2026-12-05 00:00 | 抢票 | |
| 24 | 明天凌晨4点叫我看球 | 一次性 2026-12-05 04:00 | 看球 | |
| 25 | 周日下午4点提醒我洗车 | 一次性 2026-12-06 16:00 | 洗车 | |
| 26 | 下周五下午3点15分提醒我接孩子 | 一次性 2026-12-11 15:15 | 接孩子 | |
| 27 | 周五下午3点提醒我交周报 | 一次性 2026-12-04 15:00 | 交周报 | |
| 28 | 下下周一上午10点提醒我续签 | 一次性 2026-12-14 10:00 | 续签 | |
| 29 | 晚上9点45叫我洗澡 | 一次性 2026-12-04 21:45 | 洗澡 | |
| 30 | 下午三点一刻提醒我吃药 | 一次性 2026-12-04 15:15 | 吃药 | |
| 31 | 19:30提醒我看比赛 | 一次性 2026-12-04 19:30 | 看比赛 | |
| 32 | 明晚8点提醒我看直播 | 一次性 2026-12-05 20:00 | 看直播 | |
| 33 | 2027年2月14号晚上6点提醒我订餐厅 | 一次性 2027-02-14 18:00 | 订餐厅 | |
| 34 | 每周二和周四晚上七点半上英语课 | 每周 二四 19:30 | 上英语课 | |
| 35 | 周一到周五早上七点叫我起床 | 每周 一二三四五 07:00 | 起床 | |
| 36 | 每天晚上十点半提醒我睡觉 | 每周 一二三四五六日 22:30 | 睡觉 | |
| 37 | 明天下午两点半到三点开会 | 一次性 2026-12-05 14:30 | 开会 | |
| 38 | 帮我定个明天早上8点的闹钟 | 一次性 2026-12-05 08:00 | 无 | |
| 39 | 明天早上叫我起床 | 一次性 2026-12-05 07:00 | 起床 | timeGuessed |
| 40 | 中午叫我吃饭 | 一次性 2026-12-04 12:00 | 吃饭 | timeGuessed |
| 41 | 提醒我喝水 | 无 | 喝水 | noTime |
| 42 | 12月4号上午9点开会 | 无 | 开会 | pastTime |
| 43 | 这周三上午10点开会 | 无 | 开会 | pastTime |
| 44 | 放一首歌 | 无 | 无 | unrecognized |
| 45 | 给三姨打电话明天下午4点 | 一次性 2026-12-05 16:00 | 给三姨打电话 | |
| 46 | 今天天气怎么样 | 无 | 天气怎么样 | noTime |
| 47 | 明天下午3点整理材料 | 一次性 2026-12-05 15:00 | 整理材料 | |
| 48 | 明天7点整叫我起床 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| 49 | 每周日晚上12点提醒我关机 | 每周 一 00:00 | 关机 | |
| 50 | 每天晚上12点提醒我睡觉 | 每周 一二三四五六日 00:00 | 睡觉 | |
| 51 | 工作日晚上12点提醒我打卡 | 每周 二三四五六 00:00 | 打卡 | |
| 52 | 周一晚上12点提醒我交作业 | 一次性 2026-12-08 00:00 | 交作业 | |
| 53 | 12点叫我吃饭 | 一次性 2026-12-04 12:00 | 吃饭 | ampmGuessed |
| 54 | 明天25点叫我 | 无 | 无 | invalidDateTime |
| 55 | 明早7点60分叫我起床 | 无 | 起床 | invalidDateTime |
| 56 | 2月30号上午9点开会 | 无 | 开会 | invalidDateTime |
| 57 | 2027年2月29号上午9点开会 | 无 | 开会 | invalidDateTime |
| 58 | 2月29号早上8点叫我起床 | 一次性 2028-02-29 08:00 | 起床 | dateGuessed |
| 59 | 31号上午9点对账 | 一次性 2026-12-31 09:00 | 对账 | |
| 60 | 15分钟后提醒我关火 | 倒计时 15 分钟 | 关火 | |
| 61 | 15分钟以后提醒我关火 | 倒计时 15 分钟 | 关火 | |
| 62 | 过10分钟叫我 | 倒计时 10 分钟 | 无 | |
| 63 | 一刻钟后提醒我翻面 | 倒计时 15 分钟 | 翻面 | |
| 64 | 90分钟后叫我 | 倒计时 90 分钟 | 无 | |
| 65 | 2小时后提醒我吃药 | 倒计时 120 分钟 | 吃药 | |
| 66 | 1小时20分钟后提醒我接人 | 倒计时 80 分钟 | 接人 | |
| 67 | 一个半小时后提醒我拿外卖 | 倒计时 90 分钟 | 拿外卖 | |
| 68 | 倒计时5分钟 | 倒计时 5 分钟 | 无 | |
| 69 | 半小时后叫我收衣服 | 倒计时 30 分钟 | 收衣服 | |
| 70 | 10秒后提醒我 | 无 | 无 | durationOutOfRange |
| 71 | 0分钟后叫我 | 无 | 无 | durationOutOfRange |
| 72 | 25小时后叫我 | 无 | 无 | durationOutOfRange |
| 73 | 3天后上午9点提醒我复查 | 一次性 2026-12-07 09:00 | 复查 | |
| 74 | 明天早上8点提醒我晚上给妈妈打电话 | 一次性 2026-12-05 08:00 | 晚上给妈妈打电话 | |
| 75 | 明天9点加班 | 一次性 2026-12-05 09:00 | 加班 | ampmGuessed |
| 76 | 明天下午3点帮我妈买药 | 一次性 2026-12-05 15:00 | 帮我妈买药 | |
| 77 | 明天上午9点通知大家开会 | 一次性 2026-12-05 09:00 | 通知大家开会 | |
| 78 | 后天上午10点订票 | 一次性 2026-12-06 10:00 | 订票 | |
| 79 | 每周一到五早上7点叫我起床 | 每周 一二三四五 07:00 | 起床 | |
| 80 | 下个周三下午3点开会 | 一次性 2026-12-09 15:00 | 开会 | |
| 81 | 下个月3号上午9点体检 | 一次性 2027-01-03 09:00 | 体检 | |
| 82 | 这周末上午10点去爬山 | 一次性 2026-12-05 10:00 | 去爬山 | dateGuessed |
| 83 | 明早 7 点叫我健身 | 一次性 2026-12-05 07:00 | 健身 | |
| 84 | 5分钟倒计时 | 倒计时 5 分钟 | 无 | |
| 85 | 定个5分钟的倒计时 | 倒计时 5 分钟 | 无 | |
| 86 | 再过10分钟叫我一下 | 倒计时 10 分钟 | 无 | |
| 87 | 一百二十分钟后叫我 | 无 | 无 | durationOutOfRange |
| 88 | 1.5小时后叫我 | 无 | 无 | durationOutOfRange |
| 89 | 每周一三五六点起床 | 每周 一三五 06:00 | 起床 | ampmGuessed |
| 90 | 帮我定个闹钟 | 无 | 无 | noTime |
| 91 | 12月3号上午9点开会 | 一次性 2027-12-03 09:00 | 开会 | dateGuessed |
| 92 | 天天早上7点叫我起床 | 每周 一二三四五六日 07:00 | 起床 | |
| 93 | 明天3点整个团队开会 | 一次性 2026-12-05 15:00 | 整个团队开会 | ampmGuessed |
| 94 | 晚上1点叫我看球 | 一次性 2026-12-05 01:00 | 看球 | |
| 95 | 夜里11点提醒我睡觉 | 一次性 2026-12-04 23:00 | 睡觉 | |
| 96 | 今晚0点提醒我抢票 | 一次性 2026-12-05 00:00 | 抢票 | |
| 97 | 半夜叫我 | 无 | 无 | noTime |
| 98 | 每周三3点开会 | 每周 三 15:00 | 开会 | ampmGuessed |
| 99 | 早7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | |
| 100 | 晚8点提醒我吃药 | 一次性 2026-12-04 20:00 | 吃药 | |
| 101 | 深夜11点提醒我睡觉 | 一次性 2026-12-04 23:00 | 睡觉 | |
| 102 | 晚间9点看新闻 | 一次性 2026-12-04 21:00 | 看新闻 | |
| 103 | 今晚上8点提醒我看直播 | 一次性 2026-12-04 20:00 | 看直播 | |
| 104 | 明早上7点叫我 | 一次性 2026-12-05 07:00 | 无 | |
| 105 | 设个闹钟 | 无 | 无 | noTime |
| 106 | 来个闹钟 | 无 | 无 | noTime |
| 107 | 十分钟倒计时 | 倒计时 10 分钟 | 无 | |
| 108 | 设个10分钟倒计时 | 倒计时 10 分钟 | 无 | |
| 109 | 帮我设一个十分钟的倒计时 | 倒计时 10 分钟 | 无 | |
| 110 | 7点一起吃饭 | 一次性 2026-12-04 19:00 | 一起吃饭 | ampmGuessed |
| 111 | 8点三个人开会 | 一次性 2026-12-04 20:00 | 三个人开会 | ampmGuessed |
| 112 | 明天8点05开会 | 一次性 2026-12-05 08:05 | 开会 | ampmGuessed |
| 113 | 明天上午8点零五开会 | 一次性 2026-12-05 08:05 | 开会 | |
| 114 | 明天上午8点十五开会 | 一次性 2026-12-05 08:15 | 开会 | |
| 115 | 每周一到周五早上7点叫我起床 | 每周 一二三四五 07:00 | 起床 | |
| 116 | 周一到五早上7点叫我起床 | 每周 一二三四五 07:00 | 起床 | |
| 117 | 周一到周五每天早上7点叫我起床 | 每周 一二三四五 07:00 | 起床 | |
| 118 | 工作日每天早上8点打卡 | 每周 一二三四五 08:00 | 打卡 | |
| 119 | 每周一周三周五早上7点健身 | 每周 一三五 07:00 | 健身 | |
| 120 | 每晚10点提醒我睡觉 | 每周 一二三四五六日 22:00 | 睡觉 | |
| 121 | 每早7点叫我起床 | 每周 一二三四五六日 07:00 | 起床 | |
| 122 | 每日中午12点提醒我吃药 | 每周 一二三四五六日 12:00 | 吃药 | |
| 123 | 12月4号8点开会 | 一次性 2026-12-04 20:00 | 开会 | ampmGuessed |
| 124 | 这周五8点开会 | 一次性 2026-12-04 20:00 | 开会 | ampmGuessed |
| 125 | 一点五小时后叫我 | 无 | 无 | durationOutOfRange |
| 126 | 99999999999分钟后叫我 | 无 | 无 | durationOutOfRange |
| 127 | 明天的早上8点叫我起床 | 一次性 2026-12-05 08:00 | 起床 | |
| 128 | 8点的时候叫我 | 一次性 2026-12-04 20:00 | 无 | ampmGuessed |
| 129 | 明天7点左右叫我起床 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| 130 | 请在明天上午9点提醒我开会 | 一次性 2026-12-05 09:00 | 开会 | |
| 131 | 帮我设置一个明天早上8点的闹钟 | 一次性 2026-12-05 08:00 | 无 | |
| 132 | 明早7点叫醒我 | 一次性 2026-12-05 07:00 | 无 | |
| 133 | 明天下午3点开会提醒我一下 | 一次性 2026-12-05 15:00 | 开会 | |
| 134 | 上午9点去坐3号线 | 一次性 2026-12-05 09:00 | 去坐3号线 | |
| 135 | 上午9点一日游集合 | 一次性 2026-12-05 09:00 | 一日游集合 | |
| 136 | 下月5号上午9点交房租 | 一次性 2027-01-05 09:00 | 交房租 | |
| 137 | 一周后上午9点复查 | 一次性 2026-12-11 09:00 | 复查 | |
| 138 | 每个月1号上午9点交房租 | 一次性 2027-01-01 09:00 | 交房租 | dateGuessed |
| 139 | 26年12月9号上午9点开会 | 无 | 开会 | invalidDateTime |
| 140 | 明天上午9点提醒我买菜，做饭 | 一次性 2026-12-05 09:00 | 买菜，做饭 | |
| 141 | （任意 101 个字符的句子，如「明天上午9点提醒我」后面接 92 个「啊」） | 无 | 无 | unrecognized |
| 142 | 晚一点提醒我吃药 | 无 | 晚一点吃药 | noTime |
| 143 | 早一点叫我起床 | 无 | 早一点起床 | noTime |
| 144 | 明天晚一点提醒我开会 | 无（parts 里有日期 2026-12-05） | 晚一点开会 | noTime |
| 145 | 明天早一点半叫我 | 一次性 2026-12-05 01:30 | 无 | |
| 146 | 明天晚一点十分叫我看球 | 一次性 2026-12-06 01:10 | 看球 | |
| 147 | 帮我设一个明早7点起床的闹钟 | 一次性 2026-12-05 07:00 | 起床 | |
| 148 | 定一个明天早上七点起床的闹钟 | 一次性 2026-12-05 07:00 | 起床 | |
| 149 | 给我定个明天7点叫我起床的闹钟 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| 150 | 最晚9点提醒我交报告 | 一次性 2026-12-04 21:00 | 最晚交报告 | ampmGuessed |
| 151 | 明天8点加班的闹钟 | 一次性 2026-12-05 08:00 | 加班 | ampmGuessed |
| 152 | 设个明天下午3点订票的提醒 | 一次性 2026-12-05 15:00 | 订票 | |
| 153 | 20分钟后加水的提醒 | 倒计时 20 分钟 | 加水 | |
| 154 | 夜晚一点叫我看球 | 一次性 2026-12-05 01:00 | 看球 | |
| 155 | 每周135早上7点叫我起床 | 每周 一三五 07:00 | 起床 | dateGuessed |
| 156 | 每周1357点起床 | 每周 一三五 07:00 | 起床 | ampmGuessed、dateGuessed |
| 157 | 每周13点开会 | 每周 一 15:00 | 开会 | ampmGuessed、dateGuessed |
| 158 | 每周一3点开会 | 每周 一 15:00 | 开会 | ampmGuessed |
| 159 | 每周一10点开会 | 每周 一 10:00 | 开会 | ampmGuessed |
| 160 | 每周五18点聚餐 | 每周 五 18:00 | 聚餐 | |
| 161 | 每周日20点给妈妈打电话 | 每周 日 20:00 | 给妈妈打电话 | |
| 162 | 每周二14:30开会 | 每周 二 14:30 | 开会 | |
| 163 | 每周一三五19点30健身 | 每周 一三五 19:30 | 健身 | |
| 164 | 每周五23:00睡觉 | 每周 五 23:00 | 睡觉 | |
| 165 | 每周18点叫我 | 一次性 2026-12-04 18:00 | 每周 | |
| 166 | 每周10点开会 | 一次性 2026-12-04 22:00 | 每周开会 | ampmGuessed |
| 167 | 每周20点叫我 | 一次性 2026-12-04 20:00 | 每周 | |

**表二：now = 2026-12-04（周五）22:30。**

| # | 输入 | 期望时间 | 期望事项 | 标记 |
|---|---|---|---|---|
| B1 | 7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| B2 | 11点叫我睡觉 | 一次性 2026-12-04 23:00 | 睡觉 | ampmGuessed |
| B3 | 3点叫我 | 一次性 2026-12-05 03:00 | 无 | ampmGuessed |
| B4 | 今晚12点提醒我抢票 | 一次性 2026-12-05 00:00 | 抢票 | |
| B5 | 中午叫我吃饭 | 一次性 2026-12-05 12:00 | 吃饭 | timeGuessed |
| B6 | 今晚1点叫我看球 | 一次性 2026-12-05 01:00 | 看球 | |
| B7 | 周五下午3点开会 | 一次性 2026-12-11 15:00 | 开会 | |
| B8 | 今天下午3点开会 | 无 | 开会 | pastTime |

**表三：now = 2026-12-05（周六）00:30。深夜规则。**

| # | 输入 | 期望时间 | 期望事项 | 标记 |
|---|---|---|---|---|
| C1 | 明天早上7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | dateGuessed |
| C2 | 明早7点叫我健身 | 一次性 2026-12-05 07:00 | 健身 | dateGuessed |
| C3 | 7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | ampmGuessed |
| C4 | 今晚11点提醒我 | 一次性 2026-12-05 23:00 | 无 | |
| C5 | 后天上午9点开会 | 一次性 2026-12-06 09:00 | 开会 | dateGuessed |
| C6 | 半夜3点叫我 | 一次性 2026-12-05 03:00 | 无 | |
| C7 | 今天下午3点开会 | 一次性 2026-12-05 15:00 | 开会 | |
| C8 | 明天1点吃饭 | 一次性 2026-12-05 13:00 | 吃饭 | dateGuessed、ampmGuessed |

**表三续：同一天，now 换成别的时刻。深夜规则换算后已过期的情况。**

| # | now | 输入 | 期望时间 | 期望事项 | 标记 |
|---|---|---|---|---|---|
| C9 | 2026-12-05 03:00 | 明天凌晨2点叫我 | 一次性 2026-12-06 02:00 | 无 | dateGuessed |
| C10 | 2026-12-05 04:59 | 明天凌晨4点叫我赶飞机 | 一次性 2026-12-06 04:00 | 赶飞机 | dateGuessed |
| C11 | 2026-12-05 03:00 | 明早7点叫我起床 | 一次性 2026-12-05 07:00 | 起床 | dateGuessed |

**表四：now = 2026-12-31（周四）22:30。跨年。**

| # | 输入 | 期望时间 | 期望事项 | 标记 |
|---|---|---|---|---|
| D1 | 今晚12点提醒我跨年 | 一次性 2027-01-01 00:00 | 跨年 | |
| D2 | 明早7点叫我 | 一次性 2027-01-01 07:00 | 无 | |
| D3 | 3号上午9点体检 | 一次性 2027-01-03 09:00 | 体检 | |

说明：

- #14 没说日期，四个候选里今天 15:00 是最早的将来时刻；#15 靠「起床」只看上午，今天 7:30 已过所以是明天；#16 说了别的日子且 1 到 5 点，判下午；B3 在 22:30 说「3点」，最早的将来时刻是明天凌晨 3:00，标黄让用户核对。
- #10 和 #15 是「半小时后」对「7点半」：前者有单位词和「后」，是时长；后者有「点」，是钟点。
- #19、#58、#91 没写年份的日期落到了今年以外，标 dateGuessed；#21「3号」只是落到下个月，不标。
- #23、#96、B4、D1「今晚 12 点 / 0 点」是次日 0 点；#94 没说日期的「晚上 1 点」取下一个 01:00；B6「今晚 1 点」明说了今晚，日期加一天。
- #27「交周报」里的「周」不是星期几；#45「三姨」不是时间片段；#75 到 #78 是事项首字像套话动词或触发词的情况，事项原样保留。
- #31 `19:30` 是一个完整片段。#37 区间只用起点。#74 第二个时段词留在事项里。
- #44 没听懂时 schedule 和 task 都清空；#46 只有日期词；#90 明说了要设闹钟但没时间：这两条都落到卡片。
- #47、#48、#93「整」的三种情况。
- #49 到 #52 每周晚上 12 点，星期集合后移一天。#53 没说时段的 12 点一律按中午。
- #54 到 #57 不合法的时间和日期不自动改成别的。
- #70 到 #72 倒计时的范围；#73、#137「N天后」「一周后」是日期；#87、#88、#125、#126 时长里的小数、带「百」的中文数、超长数字串：整段按时长吃掉，结果是超出范围，卡片切到倒计时样式让用户选。
- #99 到 #104 单字时段和新增的时段词；#101「深夜 11 点」是 23 点。
- #105、#106 和 #90 一样，明说了要设闹钟但没时间，出卡片。
- #110、#111 省略「分」时，「点」后面的个位中文数不算分钟；#112 到 #114 是算分钟的三种写法。
- #115 到 #122 重复规则：区间的各种说法、「每天」不覆盖更窄的集合、并列的分隔词可省、每晚每早每日。
- #123、#124 日期恰好是今天，不管怎么说的，都在今天的两个候选里取最早的将来时刻。
- #127 到 #130 连接残字（的、的时候、左右、请在）不留给事项；#131 到 #133 新增的套话动词、「叫醒」、句尾的触发词。
- #134、#135「3号线」「一日游」不是日期；#136「下月」；#138 每月重复不支持，排成一次性并标黄；#139 两位数年份不合法。
- #140 事项取原始字符，全角逗号保留；#141 超长句子直接判没听懂。
- #142 到 #146「早 / 晚 + 一点」：不带分钟时是「早一些、晚一些」，不排时间；带了分钟才是钟点。#146「晚上 1 点 10 分」明说了明天，按跨日算到后天凌晨。
- #147 到 #149 首尾成对的套话一起剥掉。#150「最晚」的「晚」不是时段。
- #151 到 #153 开头的套话动词只有紧挨在时间片段前面才剥：#151「加班」、#153「加水」的「加」后面不是时间片段，原样保留；#152「设个」后面是「明天」，剥掉，同时「订票」的「订」不受影响。#154「夜晚一点」是完整时段词加钟点，照常算 1 点。
- #155 到 #158 星期写成阿拉伯数字的情况：#155 识别器把「一三五」写成了「135」，照样认，星期一栏标黄；#156、#157 数字串和钟点连在一起，最后一位还给钟点，剩下的仍是阿拉伯数字所以标黄；#158 和 #98 一样，还完以后星期里没有阿拉伯数字，不标。
- #159 到 #164 汉字星期后面紧跟两位数的钟点：数字整串留给钟点，不能把钟点的第一位吃成星期（这六句是「每周135」规则第一版造成的回归，现已恢复）。
- #165 到 #167 只说了「每周」没说星期几：纯数字串后面紧跟 0、8、9 时不算星期，这句不成重复，排成一次性，「每周」留在事项里。#166 没说时段的 10 点，在 10:00 整说，今天 10:00 不算将来，取今天 22:00。
- C8 深夜里说「明天1点」，日期换成了今天，但上午下午仍按「说了别的日子」猜，得到 13:00，而不是一小时后的凌晨 1 点。C9、C10 换算后已经过点，退回日历上的明天。C11 是对照：没过点的仍然取即将到来的早晨。
- #89 星期序列的最后一个字还给钟点；#98 每周重复且没说时段，1 到 5 点判下午。
- B7 单独的「周五」恰好是今天且时间已过，取下周五；B8 明说了「今天」，不顺延。
- 表三是深夜规则（0.1 第 1 条，待作者确认）。作者若选「按日历算」，C1、C2、C11 的期望改成 12-06 07:00 且不带标记，C5 改成 12-07，C8 改成 12-06 13:00，C9、C10 去掉 dateGuessed。

### 5.5 钟面时间换算成绝对时刻

`once` 换算成 `Date` 的规则（也用于每周闹钟的「下次响铃」显示）。倒计时不走这里，它的时刻是 `timerStartedAt + timerMinutes × 60 秒`。

- 用公历 `Calendar` 和注入的时区。
- 先单独校验：年月日用 `DateComponents(year:month:day:).isValidDate(in:)`；小时 0 到 23、分钟 0 到 59 用范围判断。**不要把时分一起交给 `isValidDate`**：夏令时跳过的钟面时间（如纽约 02:30）会被它判成不合法。
- 换算：取当天零点前一秒为起点，调 `calendar.nextDate(after:matching: 时分秒, matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)`。**不要用 `calendar.date(from:)`**：它对不存在的钟面时间给的是顺延一小时的结果（纽约 02:30 得到 03:30）。
- 效果：钟面时间在夏令时切换时不存在（被跳过）→ 取跳过之后的第一个时刻；出现两次（时钟回拨）→ 取第一次。
- 中国没有夏令时，这两条是给海外用户和将来的测试用的。每周重复闹钟到点时的夏令时行为由系统的 `.relative` 决定，我们只保证显示的「下次响铃」用同一套规则。

测试表（落成 `ScheduleTests`）：

| 时区 | 钟面时间 | 期望绝对时刻（UTC） | 说明 |
|---|---|---|---|
| Asia/Shanghai | 2026-12-05 07:00 | 2026-12-04 23:00 | 常规 |
| Asia/Tokyo | 2026-12-05 07:00 | 2026-12-04 22:00 | 同一钟面时间换时区 |
| America/New_York | 2027-03-14 02:30 | 2027-03-14 07:00 | 不存在的时间，取跳过后的 03:00 |
| America/New_York | 2027-11-07 01:30 | 2027-11-07 05:30 | 重复的时间，取第一次 |
| Asia/Shanghai | 2028-02-29 08:00 | 2028-02-29 00:00 | 闰日 |
| Asia/Shanghai | 2027-02-29 08:00 | 无（不合法） | 非闰年 |
| Asia/Shanghai | 2026-12-05 24:00 | 无（不合法） | 小时越界 |

---

## 6. 句子模板

### 6.1 模板

**闹钟（某一天、每周重复）：**

| 情况 | 句子 |
|---|---|
| 有称呼、有事项 | `{时间}了，{称呼}该{事项}了` |
| 没称呼、有事项 | `{时间}了，该{事项}了` |
| 有称呼、没事项 | `{时间}了，{称呼}，时间到了` |
| 都没有 | `{时间}了，时间到了` |

**倒计时：**

| 情况 | 句子 |
|---|---|
| 有称呼、有事项 | `{时长}到啦，{称呼}该{事项}了` |
| 没称呼、有事项 | `{时长}到啦，该{事项}了` |
| 没事项（不管有没有称呼） | `{时长}到啦` |

两种都可以手写整句（如「快关火啦！」），手写时原样使用，不拼模板。

事项清洗：去掉开头的「该」和结尾的「了」，避免「该该健身了了」。事项是名词（如「会议」）会拼出不通顺的「该会议了」，规则判断不了，靠确认卡片上的句子预览让用户自己改。

称呼解析：闹钟 `inherit` → 取 `UserProfile.nickname`；`custom` → 取闹钟自己的（可为空串，表示这个闹钟不叫称呼）。

### 6.2 闹钟的时间：从结构化时间生成

模板句里的 `{时间}` 由 `TimeSpeech.phrase(hour:minute:)` 从两个整数直接生成，**不经过任何字符串解析**。它同时返回显示写法和朗读写法。

- **永远用 12 小时口语读法**，不随系统 12/24 小时设置变。卡片上的时间显示才跟随系统设置。
- 时段前缀：

| 钟面时间 | 前缀 | 例 |
|---|---|---|
| 00:00–00:59 | 半夜 | 半夜12点半 |
| 01:00–04:59 | 凌晨 | 凌晨4点 |
| 05:00–11:59 | **不加** | 7点 |
| 12:00–12:59 | 中午 | 中午12点 |
| 13:00–17:59 | 下午 | 下午3点15分 |
| 18:00–23:59 | 晚上 | 晚上7点 |

  上午不加前缀，是为了保住拍板的默认句式「7点了，{称呼}该{事项}了」；下午和晚上加前缀，避免「3点了」听不出是凌晨还是下午。样张里的示例句若与本表不一致（如 22:30 写成「10点半了」），以本表为准。
- 小时：按 12 小时取数（13 → 1，0 → 12）。
- 分钟：0 → 不读；30 → 「半」；1 到 9 → 「零X分」；其余 → 「X分」。不用「一刻」「三刻」。
- 朗读写法用汉字：小时的 2 写「两」（两点），分钟的 2 写「二」（零二分、十二分）；其余按「十、十一 … 二十 … 五十九」。

测试表一，整句（称呼「小王」）：

| 钟面时间 | 称呼 | 事项 | displayText | spokenText |
|---|---|---|---|---|
| 07:00 | 小王 | 健身 | 7点了，小王该健身了 | 七点了，小王该健身了 |
| 07:30 | 小王 | 起床 | 7点半了，小王该起床了 | 七点半了，小王该起床了 |
| 07:05 | 小王 | 出门 | 7点零5分了，小王该出门了 | 七点零五分了，小王该出门了 |
| 15:15 | 小王 | 吃药 | 下午3点15分了，小王该吃药了 | 下午三点十五分了，小王该吃药了 |
| 14:00 | 小王 | 开会 | 下午2点了，小王该开会了 | 下午两点了，小王该开会了 |
| 19:00 | （空） | 参加活动 | 晚上7点了，该参加活动了 | 晚上七点了，该参加活动了 |
| 12:00 | 小王 | 吃饭 | 中午12点了，小王该吃饭了 | 中午十二点了，小王该吃饭了 |
| 22:10 | 小王 | 睡觉 | 晚上10点10分了，小王该睡觉了 | 晚上十点十分了，小王该睡觉了 |
| 00:00 | 小王 | 抢票 | 半夜12点了，小王该抢票了 | 半夜十二点了，小王该抢票了 |
| 04:00 | 小王 | 看球 | 凌晨4点了，小王该看球了 | 凌晨四点了，小王该看球了 |
| 08:00 | 小王 | （空） | 8点了，小王，时间到了 | 八点了，小王，时间到了 |
| 08:00 | （空） | （空） | 8点了，时间到了 | 八点了，时间到了 |
| 12:02 | （空） | 该出发了 | 中午12点零2分了，该出发了 | 中午十二点零二分了，该出发了 |

测试表二，只看 `{时间}` 的分界：

| 钟面时间 | 显示 | 朗读 |
|---|---|---|
| 00:30 | 半夜12点半 | 半夜十二点半 |
| 00:59 | 半夜12点59分 | 半夜十二点五十九分 |
| 01:00 | 凌晨1点 | 凌晨一点 |
| 02:02 | 凌晨2点零2分 | 凌晨两点零二分 |
| 04:59 | 凌晨4点59分 | 凌晨四点五十九分 |
| 05:00 | 5点 | 五点 |
| 11:59 | 11点59分 | 十一点五十九分 |
| 12:30 | 中午12点半 | 中午十二点半 |
| 12:59 | 中午12点59分 | 中午十二点五十九分 |
| 13:00 | 下午1点 | 下午一点 |
| 17:59 | 下午5点59分 | 下午五点五十九分 |
| 18:00 | 晚上6点 | 晚上六点 |
| 22:22 | 晚上10点22分 | 晚上十点二十二分 |
| 23:59 | 晚上11点59分 | 晚上十一点五十九分 |

### 6.3 倒计时的时长：从分钟数生成

`{时长}` 由 `DurationSpeech.phrase(minutes:)` 从一个整数生成，同样返回显示和朗读两种写法。

| 分钟数 | 规则 | 显示 | 朗读 |
|---|---|---|---|
| 小于 60，且不是 30 | `N分钟` | 15分钟 | 十五分钟 |
| 30 | `半小时` | 半小时 | 半小时 |
| 整小时 | `N小时` | 1小时、2小时 | 一小时、两小时 |
| 整小时加 30 分 | `N个半小时` | 1个半小时 | 一个半小时 |
| 其余 | `N小时M分钟` | 1小时20分钟 | 一小时二十分钟 |

朗读写法里单独的 2 写「两」（两分钟、两小时、两个半小时），复合数里的 2 写「二」（十二分钟、二十分钟）。

测试表（称呼「小王」）：

| 分钟数 | 称呼 | 事项 | displayText | spokenText |
|---|---|---|---|---|
| 15 | 小王 | 关火 | 15分钟到啦，小王该关火了 | 十五分钟到啦，小王该关火了 |
| 15 | （空） | 关火 | 15分钟到啦，该关火了 | 十五分钟到啦，该关火了 |
| 15 | 小王 | （空） | 15分钟到啦 | 十五分钟到啦 |
| 30 | 小王 | 收衣服 | 半小时到啦，小王该收衣服了 | 半小时到啦，小王该收衣服了 |
| 60 | 小王 | 吃药 | 1小时到啦，小王该吃药了 | 一小时到啦，小王该吃药了 |
| 90 | 小王 | 拿外卖 | 1个半小时到啦，小王该拿外卖了 | 一个半小时到啦，小王该拿外卖了 |
| 80 | 小王 | 接人 | 1小时20分钟到啦，小王该接人了 | 一小时二十分钟到啦，小王该接人了 |
| 120 | （空） | 吃药 | 2小时到啦，该吃药了 | 两小时到啦，该吃药了 |
| 2 | 小王 | 翻面 | 2分钟到啦，小王该翻面了 | 两分钟到啦，小王该翻面了 |
| 150 | 小王 | （空） | 2个半小时到啦 | 两个半小时到啦 |

### 6.4 手写整句：只做数字转写

为什么要转：不同引擎读数字的水平不一，「2点」读成「二点」是典型错误；端侧引擎调研也要求数字先转汉字再合成。

手写整句的 displayText 是用户原样；spokenText 由 `SpokenTextNormalizer` 生成。它**只把下面白名单里的写法逐字转成汉字**：

- 不加、不删、不改任何时段词。用户写了「下午」就是「下午」，没写就不补。
- 不把 24 小时制改成 12 小时制。
- 白名单之外的数字一律原样留给引擎，不猜读法。

| 写法 | 转写规则 |
|---|---|
| `H点`、`H点半` | 小时转汉字，2 写「两」 |
| `H点M分`、`H点0M分` | 分钟 1 到 9（含写成 05 的）读「零X分」 |
| `H:MM` | 读成「H点M分」；`:00` 读成「H点」 |
| `M月D号`、`M月D日` | 月和日转汉字，2 写「二」 |
| `N分钟`、`N小时`、`N个半小时` | 数字转汉字，单独的 2 写「两」 |

测试表：

| 手写原句（displayText） | spokenText |
|---|---|
| 下午2点开会 | 下午两点开会 |
| 晚上12点睡觉 | 晚上十二点睡觉 |
| 19:30看比赛 | 十九点三十分看比赛 |
| 7点05分出门 | 七点零五分出门 |
| 12月2号交报告 | 十二月二号交报告 |
| 2点半起床啦 | 两点半起床啦 |
| 煮了15分钟，快关火啦！ | 煮了十五分钟，快关火啦！ |
| 记得买3瓶水 | 记得买3瓶水 |

---

## 7. 语音引擎

### 7.1 协议

对 App 来说，引擎就是「给文字，还一段音频」。引擎不关心闹钟规格，产出任意 `AVAudioFile` 能读的格式即可，规整交给 `AudioFinalizer`。

```swift
struct SynthesisRequest { var text: String; var voiceRef: String }   // 值类型快照
struct RawAudio { var fileURL: URL }                                 // tmp/agu/ 下的临时文件

protocol VoiceEngine {
    var kindRaw: String { get }                                 // "system"、"localModel"、"localClone"、"cloudClone"
    func builtinVoices() async -> [EngineVoice]
    func synthesize(_ request: SynthesisRequest) async throws -> RawAudio   // 必须响应任务取消
}
```

引擎的三条纪律：

1. **只写自己的临时文件，只通过返回值交付结果。** 引擎不碰 `Library/Sounds`、不碰 AlarmKit、不碰数据库。
2. **响应取消，而且立刻返回。** 任务被取消时：**直接让等待的 continuation 抛出 `CancellationError`**（用一把锁保证只 resume 一次），同时停掉底层工作（取消网络请求、`stopSpeaking`）、删掉自己的临时文件。不能指望底层在被叫停之后还会送来一个「结束」回调再返回。
3. **只收值、只还值。** 不接触模型对象。

「可插拔」指的是这个协议本身：`VoiceEngineRegistry` 按 `Voice.engineKindRaw` 字符串取引擎，`AlarmService` 只认协议。接一个新引擎，是新增一个遵循协议的类型并注册一行，数据库存的是字符串所以不用迁移。**不为还没做的引擎写占位代码。** 克隆相关的创建、查询、删除音色是具体引擎自己的方法，不单独抽协议；等真有两个能克隆的引擎时再抽。协议里现在没有「引擎是否已配置好」的查询和额外参数：系统声音和 Kokoro 都用不上；接百炼时按需要加。调试用的指标和按钮（加载时间、手动释放模型）也不进协议：`AppContainer` 直接持有 `KokoroVoiceEngine` 这个具体类型，交给调试页用。

### 7.2 M1 的引擎

| 引擎 | kindRaw | 批次 | 离线 | 说明 |
|---|---|---|---|---|
| `SystemVoiceEngine` | `system` | B1a（已完成） | 是 | 兜底，永远可用 |
| `KokoroVoiceEngine` | `localModel` | B3'a | 是 | 四个预设：御姐、萝莉、青年、中年（7.6） |
| `ZipVoiceEngine`（「我的声音」） | `localClone` | B3'b | 是 | 端侧零样本克隆，和 Kokoro 同一个库（7.7） |
| `BailianCosyVoiceEngine` | `cloudClone` | B5 | 否 | 用户自填 key，可克隆多个声音 |

### 7.3 SystemVoiceEngine

合成沿用冒烟测试 `SpeechFile.synthesizeSystemVoice` 的写法【已验证】：`AVSpeechSynthesizer.write` 回调收 buffer，第一个 buffer 定格式，长度为 0 的 buffer 表示结束，continuation 只 resume 一次，合成器要强引用到回调结束。改动：补静音挪到 `AudioFinalizer`；不再要求输入是单声道；语速用系统默认值，MVP 不提供调节。取消的处理：用 `withTaskCancellationHandler`，取消时**先让 continuation 抛出 `CancellationError`**，再调 `stopSpeaking(at: .immediate)`；不要等那个长度为 0 的结束 buffer，它在被叫停后不保证会来。「只 resume 一次」的保护要同时覆盖正常结束和取消两条路。

**选声音（解决「普通话被念成粤语」）：**

- 不用 `AVSpeechSynthesisVoice(language: "zh-CN")` 让系统替你挑。改为枚举 `AVSpeechSynthesisVoice.speechVoices()`，筛 `language == "zh-CN"`，排除 identifier 含 `eloquence` 的机械音和个人声音（`voiceTraits` 含 `isPersonalVoice`），按质量 premium > enhanced > default 排序。
- `Voice.engineVoiceRef` 存 **identifier**（如 `com.apple.voice.compact.zh-CN.Tingting`），合成时用 `AVSpeechSynthesisVoice(identifier:)`。取不到（用户删了增强音色）→ 该行 state=`unavailable`，用它的闹钟按 `voiceFallback` 处理并退到当前最佳系统声音。
- 不设 `prefersAssistiveTechnologySettings`（保持默认 false）。

**这个坑没有被彻底证明能用代码绕开**【部分核实】：论坛报告 iOS 18 到 iOS 26 上，当 Siri 语言或「朗读内容」里的中文口音设成粤语时，指定 zh-CN 也会被读成粤语，Apple 已确认在查但没给修复版本；有人的日志显示声音确实解析到了婷婷却仍读成粤语。所以再加两道保险：

- 声音页和引导里选声音时必须自动播一句试听，旁边一行小字：「听到的是粤语？到 设置 → 辅助功能 → 朗读内容 → 声音 → 中文，把口音改成普通话」。
- B1a 真机验证点 V4：把 Siri 语言临时改成粤语，确认指定 identifier 后读的是什么。

声音页另加一条提示：系统设置里可以免费下载更自然的「高质量」中文声音，下载后回到 App 就能选。

### 7.4 BailianCosyVoiceEngine（百炼 CosyVoice）

接口形态【部分核实：来自阿里云帮助中心 2026-12 的页面，B5 开工时按当时的官方 HTTP 文档逐字段核对】：

- 基础地址固定为 `https://{WorkspaceId}.cn-beijing.maas.aliyuncs.com/api/v1`。设置里填两样：API Key（进 Keychain）和业务空间 ID（进 UserProfile）。不提供自定义地址。
- 创建音色：`POST /services/audio/tts/customization`，请求头 `Authorization: Bearer <key>`，请求体 `model: "voice-enrollment"`，`input: { action: "create_voice", target_model, prefix, audio }`，返回 `output.voice_id`。`audio` 字段传 **Base64 Data URI**：样本从手机直接发给阿里云，不经任何第三方托管。
- 查询状态：同一接口 `action: "query_voice"`，`output.status` 为 `OK` 才可用（另有 `DEPLOYING`）。
- 合成：`POST /services/audio/tts/SpeechSynthesizer`，`model` 必须等于创建音色时的 `target_model`，`input: { text, voice: <voice_id>, format: "wav", sample_rate: 44100, enable_aigc_tag: true }`，返回 `output.audio.url`（24 小时有效），立即下载到 `tmp/agu/`。
- `target_model` 默认 `cosyvoice-v3-flash`，存在 B5 给 Voice 新加的那个可选字段里。
- 样本要求：WAV 16-bit / MP3 / M4A，≥ 16kHz，≤ 10MB，推荐 10–20 秒。我们录 44.1kHz 单声道 16-bit WAV，20 秒约 1.7MB。
- 计费：创建音色免费，合成按字符计费【已核实】。
- `enable_aigc_tag: true`：在音频里嵌隐性合成标识，零成本。

**克隆音色的创建（不漏掉云端资源）：**

1. 校验 consentAt 已有（UI 层和引擎入口各查一次）。
2. 调创建接口。**一拿到 voice_id 就立刻保存 Voice 行**（state=`deploying`，带 consentAt 和 sampleFile），然后才开始轮询。
3. 轮询状态，上限 60 秒。就绪 → state=`ready`。超时 → 行留着，声音页显示「还在生成」，回到前台时再查。

**删除声音：**

1. 要删的是全局默认声音时，界面先要求用户选一个新的默认，选完才能继续。
2. 该行 state=`pendingDeletion`（对用户隐藏）；单独指定用它的闹钟改为跟随默认；保存。受影响的启用中闹钟走替换流程。
3. 调云端删除。成功 → 删本地样本、删该行。失败 → 行保持 `pendingDeletion`，对账时有网再试。

其他约定：

- 错误翻成大白话：401/403 →「key 不对或没开通」；网络错误 →「没连上网」；其余只把 request_id 和状态码记进日志。
- 设置页有「测试连接」按钮：用当前 key 和一个百炼系统音色合成「测试成功」并播放。

### 7.5 录一句原声（不是引擎）

原声是「每个闹钟自带的一段音频」，不经过文字，不能当全局默认声音。倒计时不提供录原声（要快，不值得多一步）。

- `Recorder`：按住录音，上限 15 秒，44.1kHz 单声道，录到 `tmp/agu/`。松手后可试听、重录。
- 保存时：分配**新的**母带文件名，记录先引用它，再把临时录音**复制**过去（不是移动：保存失败时临时录音还在，重试不用重录）。母带写入后不再修改。
- 重录 = 一次编辑：新母带文件、新铃声文件，走 4.3 的替换流程，提交后旧母带和旧铃声经待回收删除。母带文件名每次都是新的、写入后不再改，所以 renderKey 直接记母带文件名（3.1），不存在「同名覆盖导致 renderKey 不变」的情况。
- 这类闹钟仍有 displayText（按模板生成，用作锁屏标题和卡片显示），但不合成。

### 7.6 KokoroVoiceEngine（四个端侧预设）

已知事实：sherpa-onnx 2.0.3 提供 iOS 预编译库；模型是 kokoro-int8-multi-lang-v1_1，Apache-2.0，输出 24kHz 单声道。**A15 上的加载时间、合成时间、内存都没有实测数据**，下面的时间安排按调研里的估算定，B3'a 第一件事就是用真机数据校正（V22）。

**打包哪些文件（已定论，2026-12-05）**

共 8 个文件，约 176MB，全部放在 `App/ModelAssets/kokoro/` 下：

| 文件 | 大小 | 用途 |
|---|---|---|
| `model.int8.onnx` | 114MB | 模型 |
| `voices.bin` | 54MB | 说话人 |
| `tokens.txt` | 很小 | 音素表 |
| `lexicon-zh.txt` | 2.1MB | 中文词典 |
| `lexicon-us-en.txt` | 6.0MB | 英文词典 |
| `date-zh.fst` | 59KB | 文本规则：日期 |
| `number-zh.fst` | 64KB | 文本规则：数字 |
| `phone-zh.fst` | 89KB | 文本规则：电话号码 |

- **不需要** `dict/` 和 `espeak-ng-data/` 两个目录。协调者在 Mac 上用 sherpa-onnx 2.0.3、sid 13、5 句话对比过：传与不传 `dict_dir` / `data_dir`，输出逐个采样一致。配置里这两项都不传。
- **三个规则文件要带上，并在配置的 `ruleFsts` 里按 date、number、phone 的顺序传入。** 不传时，句子里的阿拉伯数字会被当成不认识的词直接跳过（日志里是 `OOV word skipped`），整句少一截。我们模板句的朗读文本已经转成汉字，用不到它；它是给手写整句里白名单以外的数字兜底的，三个文件加起来才 200 多 KB。
- 预设可不可用 = **这 8 个文件逐个都存在**。缺任何一个都算不可用，不能崩。

**模型文件怎么到手机：打进 App 包，编译前用脚本下载（0.1 第 9 条）**

- `scripts/fetch-models.sh`：把上表 8 个文件**逐个下载**到 `App/ModelAssets/kokoro/`，不下整包、不用在 Mac 上解压。文件清单和各自的 SHA-256 写死在脚本里，和上表保持一致；目录里的 `.gitkeep` 不动。默认从 hf-mirror.com 下（国内约 4MB/s），可用环境变量切到别的源。**下载地址钉住仓库的具体 revision**，不跟着上游的最新版走。每个文件下完核对脚本里写死的 SHA-256；已有且校验通过的跳过。
- 运行时在 `Bundle.main` 的那个文件夹里逐个找这 8 个文件。
- 为什么不做「首次使用时下载」：
  - 现阶段每个用户都是自己从源码编译安装的，编译前多跑一个脚本不增加门槛。
  - 省掉一整套东西：下载管理、进度界面、断点续传、下到一半的文件、手机上访问下载源的问题。
  - 装上就能用，断网也能用；Siri 在后台设闹钟时不会遇到「模型还没下」。
  - 「模型不进 git」这条照样满足。
- 代价：App 包大约多 176MB，每次装到手机要多传一些（V24）。如果开发时每次安装慢得受不了，退路是只在 Debug 构建里改成从 App 容器的 `Application Support/Models/` 读，用 `devicectl` 拷一次进去；这是退路，不是默认。
- README 要写：`scripts/fetch-models.sh` 这一步可以跳过，跳过就只有系统声音。

**四个预设的登记**

```swift
enum KokoroPresets {            // 全项目唯一一处写着说话人编号
    static let all: [(name: String, sid: Int)] = [
        ("御姐", 13), ("萝莉", 43), ("青年", 98), ("中年", 101)
    ]
}
```

编号是 sherpa-onnx 里 kokoro-int8-multi-lang-v1_1 的说话人索引：0 到 2 是英文，3 到 57 是中文女声，58 到 102 是中文男声。2026-12-05 由协调者在 Mac 上用 sherpa-onnx 2.0.3 把 100 个中文音色全部合成一遍，按基频和 Whisper 转写准确率自动选出，女声另外要求把「小王」念清楚。

| 槽位 | 选定的编号 | 基频（约） | 备选编号 |
|---|---|---|---|
| 御姐 | 13 | 167Hz | 33 |
| 萝莉 | 43 | 279Hz | 55 |
| 青年 | 98 | 148Hz | 90 |
| 中年 | 101 | 100Hz | 88 |

作者在真机上听了不满意某一个时（V26），先换成同一行的备选；备选也不行再回到 100 个里重选。

- `builtinVoices()`：8 个文件齐全时按这张表返回四个声音（ref = 编号的字符串，name = 显示名，rank = 表里的顺序）；不齐全时返回空。
- 表里的顺序就是声音页和引导里的显示顺序，也决定了首次启动的默认声音（第一个）。
- 换音色只改这张表里的编号。Voice 行按名字匹配所以不变，旧铃声自动重新合成（3.3）。

**模型句柄归一条专用的串行队列管**

端侧模型吃内存，底层又是阻塞的 C 调用。规矩只有一条：**`KokoroVoiceEngine` 内部有一条专用的串行 `DispatchQueue`，模型句柄只在这条队列上被碰**——加载、生成、释放都在队列上做。不用 actor，也不单独抽一个管理模型的类型；这些都是引擎自己的内部状态。

- 模型在第一次要合成时才加载。队列是串行的，所以同一时刻只会有一次加载或一次生成。
- **释放的时机只有三个**：App 进了后台、而且队列上没有活在跑；收到内存警告；调试页点「立即释放模型」。不做定时的空闲释放。
- B3'a 只有这一个端侧模型，队列是引擎自己的。B3'b 加入 ZipVoice 后，这条队列提出来给两个引擎共用，规则见 7.7。

**一次合成**

`synthesize` 的写法照 `SystemVoiceEngine` 里已经在用的那一套（一个 continuation 加一把锁，保证只 resume 一次）：

1. 建一个任务对象，把活派到专用队列上，然后等 continuation。
2. 活排到队头时，**先看是不是已经被取消**。取消了就什么都不做，直接结束。
3. 没加载就加载。**加载返回的句柄是空的 → 失败。**
4. 调生成接口：文本、说话人编号、语速 1.0。**返回的采样数是 0 → 失败**（不能把一个空文件当成功交出去）。
5. 把 24kHz 采样写成 `tmp/agu/` 下的 WAV，作为 `RawAudio` 交出。转成闹钟规格仍是 `AudioFinalizer` 的事。
6. 成功和失败都记一条 AppLog，带加载耗时和生成耗时（毫秒）。

取消：被取消时**立刻**让等待方抛 `CancellationError`，不等队列上的活。已经开始的那次生成没法中途叫停，就让它在队列上跑完（预计一两秒），结果丢弃、临时文件删掉；期间下一个请求在队列里排着。不去碰底层的进度回调。

文本：模板句的朗读文本已经是汉字数字（6.2、6.3），正合这类模型的要求。手写整句里的阿拉伯数字、英文、怪字符读得怎么样、会不会让底层崩溃，协调者在 Mac 上做一轮怪文本压测，结果并入 V25。**如果压测发现有输入会让底层直接崩**，再加一个「崩溃哨兵」：进原生调用之前在 UserDefaults 记一笔，出来就清掉；启动时发现这一笔还在，说明上次是在里面崩的，这次运行就把端侧引擎当作不可用。没发现崩溃输入就不加。

**截止时间够不够**

合成仍在闸门内，沿用 8.3 的截止时间，不为它另设一套。

| 场景 | 留给目标引擎的时间 | 模型已加载时（估计 1 到 3 秒） | 冷加载时（估计再加几秒） |
|---|---|---|---|
| App 内保存闹钟 | 22 秒 | 够 | 够 |
| Siri / 快捷指令建闹钟 | 12 秒 | 够 | 大概率够（V22、V23） |
| 倒计时 | 5 秒 | 够 | 可能不够，那次就用系统声音 |
| 对账换声 | 22 秒 | 够 | 够 |

- 现在**不做预热**。冷加载到底要几秒还不知道；等 V22 的数字出来、做 B2 的时候再看需不需要。
- 用户点了保存就锁屏的情况，由 4.1 的后台任务兜住。
- 换默认声音后的批量换声：对账逐个闹钟进出闸门，每个一两秒，期间用户的操作可以插进来（4.1）。

**失败兜底**

不新增机制，全部落在已有的链条上（4.4 第 3 步）：模型加载失败、合成失败、超时 → 系统声音，`voiceFallback=true` → 下一次对账再试目标声音；一直不行就一直保持现状，对系统闹钟零改动（4.3 的 auto 规则）。模型文件不全 → 预设是 `unavailable`，选了它的闹钟按「声音不可用」退到系统声音。

### 7.7 「我的声音」（已定：端侧 ZipVoice）

「我的声音」是第五个预设：用户录一小段自己的声音，之后闹钟用这个声音说话。M1 只有这一个槽位。

**为什么是 ZipVoice**

协调者 2026-12-05 在 Mac 上用 sherpa-onnx 2.0.3 实测：ZipVoice distill int8，`num_steps=4`、2 线程，拿作者的真人口播片段加文字稿当参考，合成闹钟话（含称呼、数字时间、倒计时），Whisper 回听全部正确。

| 参考音频 | 三句话的合成耗时（Mac） |
|---|---|
| 7.5 秒 | 0.79、0.83、1.56 秒 |
| 3.9 秒（「大厂后边还有个小商圈，里面好吃的特别多。」） | 0.46、0.50、0.92 秒 |

短参考快约四成，Whisper 同样全对；像不像本人要作者自己听（两份对比样本已放在素材文件夹，0.1 第 12 条）。按 A15 慢 2 到 3 倍估，手机上每句约 1 到 5 秒【估算，V27 实测】。MOSS-TTS-Nano 没测，不走。

它和 Kokoro 用的是同一个库（sherpa-onnx），不多引依赖。权重的许可证是 CC-BY-NC，仅限非商用（见本节末尾「许可」）。

因为它快，三件事不做：对账的维护合成**不挪出闸门**；不做优先级和抢占；不为它另设截止时间。是否要挪出闸门由 V27 的两条线决定。

**模型文件（清单已定，2026-12-05）**

共 5 个文件，约 190MB，放在 `App/ModelAssets/zipvoice/`：

| 文件 | 大小 | 说明 | SHA-256 |
|---|---|---|---|
| `encoder.int8.onnx` | 5.3MB | 编码器 | `f2de9a761a85e5ddd125dee6e05bad1c7ee92c11b83b4d775dab216a6aa41379` |
| `decoder.int8.onnx` | 129MB | 解码器 | `3cc2e08a96610d7ea1b227398e97cdbbe0414499741d3aec0b8113db2a2ab251` |
| `lexicon.txt` | 1.6MB | 词典（纯中文） | `c94b049d970e971acdc2a7e5e7b23ca594222a9d640e417c711f2ad1e7bb7d46` |
| `tokens.txt` | 很小 | 音素表 | `ce98c1afc5f7a20c2484dffdd68a1fff0a4a2cc707328833750c4476c37cdbda` |
| `vocos_24khz.onnx` | 54MB | 声码器 | `bcb3b970e384161c4d634f0bb9e999ff1c471b34c9bc0b1049a5014065ed3cc0` |

- 来源：前 4 个文件来自一个压缩包（109,162,785 字节）<https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-zipvoice-distill-int8-zh-en-emilia.tar.bz2>；声码器是单独一个文件 <https://github.com/k2-fsa/sherpa-onnx/releases/download/vocoder-models/vocos_24khz.onnx>。只在 GitHub Releases 上有，国内约 30KB/s 还会断。
- **不传 `data_dir`**（espeak 数据）：sherpa-onnx 从 2.0.0 起对 ZipVoice 忽略这一项，实测不传也全部念对。**也不要把 Kokoro 的三个规则文件传给 ZipVoice**，它们不是给它用的。
- 「我的声音」可不可用 = **这 5 个文件逐个都存在，并且样本文件存在、样本的版本认得出**（见下）。
- ZipVoice 的输出带随机性，同一句话每次合成出来的音频略有不同。renderKey 只看文本和声音，不看音频内容，所以没有影响。单测不要比对采样是否相等。
- Swift 包装层里 `numSteps` 的默认值是 5，**必须显式传 4**（实测数据都是 4 步的）。
- 底层会按标点把长文本拆成几句分别合成。闹钟的话很短，不指望这个行为；V27 时确认一句普通长度的闹钟话是一次合成出来的，如果被拆开导致句间停顿怪，再调分句的最小词数参数。

**下载脚本（这一批只做最小的）**

`fetch-models.sh` 对 ZipVoice 这一组**不写下载逻辑**：5 个文件都在且 SHA-256 对得上 → 通过；缺了 → 打印上面两个地址和「下好后把这 5 个文件放进 `App/ModelAssets/zipvoice/`」，然后跳过，不算失败。作者的 Mac 上文件已经就位，仓库外另有备份。自动下载、断点续传、代理这些等 M3 面向别人时再做。

**打不打进包：和 Kokoro 用同一种办法，由 V24 的数字决定**

两组模型加起来约 366MB，加上库，App 约 400MB。免费账号至少每 7 天要重装一次，所以要看的是「重装一次要等多久」。

- 两组模型走同一种办法，只维护一条路。**默认都打进 App 包。**
- V24 量两个数（现在两组模型都在，可以直接按 400MB 量）：第一次安装要多久；模型没变、只改了代码再装一次要多久。
  - 再装一次很快 → 维持默认。
  - 每次都要重传几百 MB、超过 1 分钟 → 两组模型一起改成不打进包，用 `devicectl` 拷进 App 容器的 `Application Support/Models/`，引擎从那里读。拷一次就一直在，删除 App 才会没。
- 不做 App 内下载。

**两个端侧模型共用一条队列：`LocalModelQueue`**

B3'a 里，串行队列和模型句柄都在 `KokoroVoiceEngine` 自己身上。B3'b 把「队列 + 当前加载着哪个模型」提出来，成为两个端侧引擎共用的一个小对象。名字叫 `LocalModelQueue`，**不叫 Runtime**：代码里已经有 `KokoroRuntime`，那是包住原生调用的接缝，是另一回事。

```swift
final class LocalModelQueue {                    // 不是 actor
    private let queue = DispatchQueue(label: "aguclock.localmodel", qos: .userInitiated)   // 全 App 唯一一条
    private var loaded: Loaded = .none            // .none | .kokoro(句柄) | .zipvoice(句柄)；只在 queue 上读写
}
```

- **规则只有一条**：队列上轮到一个活时，它要的模型和当前加载的不是同一个 → **先把旧句柄置空（内存先放掉），再加载新的**。任何时刻内存里最多一个模型。
- 从 `KokoroVoiceEngine` 搬过来的：那条队列、句柄的持有、`release` / `releaseIfIdle` / `setInBackground` / `drain` / `dropModel`、进后台和内存警告的处理。
- 留在各引擎自己身上的：模型文件清单和可用性判断、加载用的配置、生成调用（各自的 `KokoroRuntime` / `ZipVoiceRuntime` 接缝）、文本处理、各自的调试指标、各自的任务对象（continuation 加锁、取消立刻抛错、排到队头先查取消、句柄为空或采样数为 0 算失败）。
- 「空闲」按两个引擎合计：队列上没有任何活在跑、也没有在排的，才算空闲。释放的时机不变：进后台且空闲、内存警告、调试页手动。
- **没有优先级，不抢占。** 两个模型都是几秒的活，排队就行。
- 为了少换模型：**对账第 2 步把要合成的闹钟按目标引擎分组，同一种引擎的排在一起处理**（4.5）。
- `VoiceCatalog.builtinKinds` 里**不加** `localClone`：「我的声音」不是引擎自带的声音。

**样本和文字稿：照着屏幕上的固定句子念**

ZipVoice 需要参考音频的文字稿。做法：**屏幕上给一句固定的话，用户照着念**，文字稿就是这句话。不走「录完再识别出文字稿让用户确认」：多一步、多一个出错的地方，不支持离线识别的手机上还做不了。

- 固定句（v1）：「今天天气真不错，吃完早饭我想到楼下的公园里走走。」22 个字，每个字都在 `lexicon.txt` 的单字键里，念完约 4.5 到 6.5 秒。不带任何人名和称呼。
- **样本带版本。** 文件名是 `v1-<uuid>.wav`，代码里有一张「版本 → 固定句」的表。合成时按文件名里的版本取对应的句子当文字稿。
  - **固定句只要改一个字，就必须换新的版本号**，旧版本的句子留在表里（否则旧样本的文字稿对不上，合成质量会变差而且没人知道为什么）。
  - 文件名里的版本在表里找不到（比如装了旧版 App）→ 这个声音标 `unavailable`，提示「请重新录一次我的声音」。
- 样本处理用一个单独的小函数，**不要套 `AudioFinalizer`**（它会补 2 秒尾静音、转成 44.1kHz、把文件保护级别设成 none，都不是样本要的）：切掉首尾静音、音量归一、转成 **24kHz 单声道 16-bit WAV**。
- 把关，不过就让用户重录：处理后的时长在 **3 到 8 秒**之间，短于 3 秒时提示「念得太快或没念完，请稍慢一点念完整句」；峰值不低于 **-30 dBFS**（太小声或没录上）。
- 念错了字不检测。用户会听到自己的录音和一句合成出来的试听，不像就重录。

**录音流程：先试听候选，满意了才落盘**

1. 勾选同意（不勾不能继续）。
2. 进录音这一步之前先看麦克风权限（`AVAudioApplication.shared.recordPermission`）：还没问过 → 先请求，用户同意后才显示录音按钮；被拒 → 显示说明和「去设置」，不显示录音按钮。
3. 按住录音，录到 `tmp/agu/`。**录音中途被打断（来电、切到后台）→ 这次作废**，提示重录。
4. 松手后处理成候选样本，仍放在 `tmp/agu/`。**原始录音立刻删掉**（处理完删；用户取消也删）。
5. 回放候选样本。回放**不能用现有的 `PreviewPlayer`**（它播完会把文件删掉），用一个不删文件的播放方式。
6. 用候选样本合成试听句并播放：`AlarmService.previewCandidate(sampleURL:text:consentAt:)`。`consentAt` 不是可选的：候选还没登记成 Voice，同意的第二道检查就靠调用方把勾选时间传进来。它在闸门外跑，和 15 秒的定时器赛跑。为此 `ZipVoiceEngine` 多一个「按样本文件地址合成」的入口，不要求样本已经登记成 Voice。试听句里带一个字母词，顺便让用户听到字母是怎么念的（见下面的文本兜底）。
7. 用户点「用这个声音」→ `AlarmService.saveMyVoice(candidate:consentAt:)`。点「重录」→ 删掉候选，回到第 3 步。离开页面 → 删掉候选。

**落盘、重录、删除（都进闸门，界面发起的包后台任务）**

```swift
func saveMyVoice(candidate: URL, consentAt: Date) async throws    // 新建或重录
func deleteMyVoice() async throws
```

- `saveMyVoice` 的顺序：
  1. 把候选复制成 `Application Support/VoiceSamples/v1-<新 uuid>.wav`。
  2. **同一次保存里**建或改「我的声音」那一行：`engineKindRaw = localClone`、`engineVoiceRef = sampleFile = 新文件名`、`consentAt`、state=`ready`。
  3. 保存成功后删旧样本文件（重录时）。
  4. `requestReconcile()`：renderKey 里带着 engineVoiceRef，用它的旧铃声会被重新合成。
  - 第 2 步失败 → 删掉第 1 步的新文件，旧的原样。
- `deleteMyVoice` 的顺序：
  1. 它还是全局默认声音 → 抛错（界面要先让用户选好新的默认，再来删）。
  2. **同一次保存里**：删这一行；所有还没结束的闹钟（**包括关着的**）里单独指定用它的，`voiceID` 置空（回到跟随默认）。
  3. 保存成功后删样本文件。
  4. `requestReconcile()`。
- **启动时清一次无主样本**：在闸门内，把 `VoiceSamples/` 里不被任何 Voice 行引用的文件删掉（上面两个流程在第 1 步和第 3 步之间崩溃会留下这种文件）。

**同意的第二道检查放在「造请求」的地方**

界面是第一道（不勾不能录）。第二道不放在引擎里（引擎只收文本和样本，不知道同意不同意），放在服务里：`AlarmService` 把「从一行 Voice 造出合成请求」抽成一个函数 `makeRequest(voice)`，所有合成（保存、对账、试听）都经过它。**`localClone` 和 `cloudClone` 这两种，没有 `consentAt` 就抛错**，写死，不做成可配置的。

**文本兜底：进 ZipVoice 之前，文本里只能有它念得出来的字**

实测：ZipVoice 的词典是纯中文的，遇到它不认识的字符会**整段吞掉，不报错**。「7点了」念成「点了」；「七点了，Tony该做PPT了」念成「七点了该做了」。

- 模板句里的时间和时长不受影响：朗读文本本来就是汉字数字（6.2、6.3）。
- 但**事项和手写整句里什么都可能有**：「该吃2片药了」「该做PPT了」。
- 所以 `ZipVoiceEngine` 在调生成接口之前，一律过一遍 **`ZipVoiceTextFallback`**（AguCore 里的纯函数）。只有 ZipVoice 用它；系统声音和 Kokoro 仍然拿原样的文本自己读，`SpokenTextNormalizer` 的白名单规矩不动。
- 读法不一定最地道，但念出来总比吞掉强。

处理顺序（顺序本身是规格）：

1. **全角折半角**：全角的数字、字母、常见符号先变成半角。
2. **千分位**：数字中间的逗号去掉（`1,000` → `1000`）。
3. **确定读法的符号**：`N%` → 「百分之N」；`℃` 和 `°C` → 「摄氏度」；两段数字之间的 `-` 或 `~` → 「到」（`3-5个` → 「三到五个」）。
4. **小数点**：两段数字之间的每一个点都读「点」，点后面那段数字逐位读（`3.5` → 「三点五」；`3.5.1` → 「三点五点一」）。
5. **数字**（转成汉字）：
   - 4 位数字后面紧跟「年」→ 逐位读（`2026年` → 「二零二六年」）。
   - 以 0 开头（且不止一位）、或超过 4 位 → 逐位读（`05` → 「零五」）。
   - 其余按整数读，范围 0 到 9999：`0` → 零；`10` → 十；`110` → 一百一十；`1000` → 一千；`1010` → 一千零一十；`2000` → 二千。
   - 「2」写「二」还是「两」：**这个数就是单独一个 2、而且后面紧跟常见量词**（个、片、次、杯、瓶、碗、块、斤、天、位、条、张、本、件、颗、粒、包、公里、分钟、小时）→ 写「两」；其余一律「二」。
   - `ChineseNumber` 里现成的转换只支持 0 到 99，**不能直接拿来用**，这里要自己写到 9999。
6. **字母**：逐个换成中文读音，不分大小写。

   | A | B | C | D | E | F | G | H | I | J | K | L | M |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|
   | 诶 | 比 | 西 | 迪 | 伊 | 艾弗 | 吉 | 艾尺 | 艾 | 杰 | 开 | 艾勒 | 艾姆 |

   | N | O | P | Q | R | S | T | U | V | W | X | Y | Z |
   |---|---|---|---|---|---|---|---|---|---|---|---|---|
   | 恩 | 欧 | 屁 | 丘 | 阿尔 | 艾斯 | 踢 | 优 | 维 | 达不溜 | 艾克斯 | 歪 | 贼 |

   所以 `PPT` 念「屁屁踢」，`Tony` 念「踢欧恩歪」。这是逐个字母念，不是念单词，听着怪但听得懂。表里用的每个字都要在 `lexicon.txt` 里（用单测校验）。
7. **剩下的不认识的字符直接去掉**：去掉以后，文本里只剩词典认识的字和几个基本标点（，。！？、）。
8. **如果一个能念的字都不剩**（比如整句是表情符号）→ 抛出「这句话念不了」。

「这句话念不了」的善后：服务照常落到系统声音，但这不是「等会儿就能好」的失败，所以**不显示「稍后自动换」**，改为在这条闹钟上记 `issueRaw = voiceCannotSpeak`，卡片上写「这句话用我的声音念不了，用的是系统声音」。对账以后再试也会立刻得到同样的结果，对系统闹钟零改动。

测试表（落成 AguCore 的测试）：

| 输入 | 输出 |
|---|---|
| 七点了，小王该吃2片药了 | 七点了，小王该吃两片药了 |
| 七点了，小王该跑5公里了 | 七点了，小王该跑五公里了 |
| 记得买3瓶水 | 记得买三瓶水 |
| 还有15个人没到 | 还有十五个人没到 |
| 带上120块钱 | 带上一百二十块钱 |
| 房间号是1203 | 房间号是一千二百零三 |
| 打电话给13800138000 | 打电话给一三八零零一三八零零零 |
| 第05号柜子 | 第零五号柜子 |
| 2026年的计划 | 二零二六年的计划 |
| 买3.5斤苹果 | 买三点五斤苹果 |
| 版本3.5.1 | 版本三点五点一 |
| 存了1,000块 | 存了一千块 |
| 电量还剩50% | 电量还剩百分之五十 |
| 等3-5个人 | 等三到五个人 |
| 第2名 | 第二名 |
| 一共2000块 | 一共二千块 |
| 还有0个 | 还有零个 |
| 七点了，Tony该做PPT了 | 七点了，踢欧恩歪该做屁屁踢了 |
| 该开ＰＰＴ会了（全角字母） | 该开屁屁踢会了 |
| 今天２０度（全角数字） | 今天二十度 |
| 七点了，该起床了 | 七点了，该起床了 |
| 😀😀 | （抛出「这句话念不了」） |

另加一条性质测试：随机生成的字符串（混着汉字、数字、字母、符号、表情）处理之后，**要么抛出「念不了」，要么每个字符都在 `lexicon.txt` 的键里或属于那几个基本标点**；任何情况下输出里都没有数字和字母。

**一次合成**

1. 服务经 `makeRequest(voice)` 造请求（查同意）。
2. 引擎入口：样本文件在、版本认得、模型文件齐全，否则失败。文本过 `ZipVoiceTextFallback`，念不了就抛出。
3. 活派到 `LocalModelQueue`。排到队头先查取消；需要的话换模型、加载；句柄为空 → 失败。
4. 读样本得到参考采样；调生成接口：文本、参考采样和采样率、参考文字稿（按样本版本取的固定句）、`numSteps = 4`、2 线程。
5. 采样数为 0 → 失败。否则写成 `tmp/agu/` 下的 WAV 交出，后面仍是 `AudioFinalizer`。
6. 成功和失败都记带毫秒的 AppLog。

**时限与兜底**

沿用 8.3 的截止时间和已有的兜底链条，不加新东西。

| 场景 | 留给目标引擎的时间 | 模型已加载（估计 1 到 5 秒） | 要先换模型或冷加载 |
|---|---|---|---|
| App 内保存闹钟 | 22 秒 | 够 | 够 |
| Siri / 快捷指令建闹钟 | 12 秒 | 够 | 大概率够（V23、V27） |
| 倒计时 | 5 秒 | 多半够 | 多半不够，那次用系统声音 |
| 对账换声（闸门内） | 22 秒 | 够 | 够 |
| 试听 | 15 秒 | 够 | 够 |

失败或超时 → 系统声音，`voiceFallback=true` → 下次对账再试；一直不行就保持现状，对系统闹钟零改动。

**文件放哪、怎么保护**

| 目录 | 备份 | 保护级别 |
|---|---|---|
| `Application Support/VoiceSamples/`（克隆样本） | **不进 iCloud 和电脑备份**（`isExcludedFromBackup`） | 系统默认。不要设成最严的 `.complete`：那样锁屏时读不了，Siri 在锁屏状态下设闹钟会失败 |
| `Application Support/Recordings/`（每个闹钟的原声母带） | 同上，不进备份 | 系统默认 |
| `Library/Sounds/`（铃声） | 照常备份 | none（3.5） |

人声原件（样本、母带）都不出这台手机。代价：换手机或从备份恢复以后，「我的声音」和原声闹钟要重录（样本不在 → 声音是 `unavailable`；母带不在 → `recordingMissing`；已经生成好的铃声还在，闹钟照样响）。

**许可**

- 仓库的 MIT 许可**只管代码**。ZipVoice 的权重是 CC-BY-NC：可以用、可以转给别人，但不能商用，要署名。
- App 里加一页「开源许可与致谢」（设置里），列出 sherpa-onnx、Kokoro、ZipVoice、Vocos（MIT）和各自的许可，并写明：MIT 只管代码，带着 ZipVoice 权重的 App 不能售卖。**B7 之前，这一页是唯一告知的地方**；README 到 B7 才建，届时把同样的话写进去。
- 给作者的提醒已写进 0.1 第 11 条。

---

## 8. App Intents

四个 Intent，全部在 App target 里，全部通过 `AppContainer.shared.alarms.save` 建闹钟，声音一律 `.defaultVoice`。

### 8.1 两个枚举

```swift
enum TaskPresetEnum: String, AppEnum {      // 映射到 AguCore.TaskPreset
    case wakeUp = "起床", workout = "健身", eat = "吃饭", sleep = "睡觉", meeting = "开会",
         medicine = "吃药", water = "喝水", goOut = "出门", study = "学习", nap = "午休"
}

enum TimerDurationEnum: Int, AppEnum {      // 值是分钟；显示名「5分钟」…「1小时」；只在 App 里定义（B4），AguCore 里不放
    case m5 = 5, m10 = 10, m15 = 15, m20 = 20, m30 = 30, m45 = 45, h1 = 60
}
```

Siri 短语里只能放这种可枚举的参数，不能放任意文字、时间和时长【已核实】。所以倒计时的时长在 Siri 上只能从常用档位里选；任意时长用 App 内按住说或手动设。

### 8.2 Intent 列表

| Intent | 标题 | 参数 | 运行方式 | 用途 |
|---|---|---|---|---|
| `RemindPresetIntent` | 叫我做事 | `task: TaskPresetEnum`；`when: Date`（追问「什么时候叫你？」） | 后台 | Siri 主路：短语里带事项，只追问时间 |
| `CreateAlarmIntent` | 新建会说话的闹钟 | `when: Date`（追问「什么时候叫你？」）；`task: String`（追问「叫你做什么？」） | 后台 | 快捷指令动作；Siri 上事项不在枚举里时的退路 |
| `StartTimerIntent` | 倒计时 | `duration: TimerDurationEnum`（追问「多久以后叫你？」）；`task: String?`（可选，Siri 不追问，快捷指令里可填） | 后台 | 「阿古闹钟倒计时15分钟」 |
| `SpeakToSetIntent` | 说一句设闹钟 | 无 | `supportedModes = .foreground(.immediate)`【SDK】 | 一键唤起：打开 App 直接聆听 |

- iOS 26 起 `openAppWhenRun` 已弃用，改用 `supportedModes`【SDK】。
- Siri 给的 `when` 若不晚于现在（如下午说「7点」得到今天早上 7 点），按天顺延到将来，并在回复里说清是哪天。
- `RemindPresetIntent` 和 `CreateAlarmIntent` 建的都是某一天的一次性闹钟。
- `StartTimerIntent` 没有事项时句子是「15分钟到啦」。

**一键唤起的路由：**

- `SpeakToSetIntent.perform()` 只做一件事：`AppRouter.shared.pending = .listen`。
- 根视图同时观察两样东西：`router.pending` 的变化和 `scenePhase` 的变化。两个观察都调用同一个函数 `consumePendingIfReady()`。
- 这个函数在主 actor 上执行：仅当 `scenePhase == .active` 且 `pending != nil` 且当前没有聆听页时，取走并清空 `pending`，弹出聆听页。其余情况什么都不做。因此无论是「先设 pending 后变 active」（冷启动、从锁屏解锁）还是「已经 active 才设 pending」，都恰好触发一次，重复调用无害。

### 8.3 截止时间与回复

Apple 文档说 Intent 的 `perform()` 通常约有 30 秒。iOS 27 新增的 `LongRunningIntent` 不能用，因为我们最低支持 26.1。所以每次保存都用**一个总截止时间**管住全过程，从发起方的第一行代码开始算，包括在串行闸门外排队的时间。

```swift
struct Deadline {                                   // 三个时刻，创建时一次算好
    let targetEngineUntil: ContinuousClock.Instant  // 目标声音引擎最晚用到这里
    let systemVoiceUntil: ContinuousClock.Instant   // 系统声音最晚用到这里；之后只剩预约和保存
    let end: ContinuousClock.Instant
}
```

四种场景：

| 场景 | 总时长 | 目标引擎最晚到 | 系统声音最晚到 | 说明 |
|---|---|---|---|---|
| Siri / 快捷指令建闹钟 | 20 秒 | 第 12 秒 | 第 17 秒 | 留在约 30 秒的系统时限以内 |
| App 内保存闹钟 | 30 秒 | 第 22 秒 | 第 27 秒 | 界面上有「正在合成」 |
| **倒计时（任何入口）** | 10 秒 | 第 5 秒 | 第 8 秒 | 倒计时要的是快。云端超过 5 秒就先用系统声音排上 |
| 维护（对账） | 30 秒 | 第 22 秒 | 第 27 秒 | 每个闹钟各算各的 |

`ensureScheduled` 第 2 步按这三个时刻执行：

- 目标引擎到 `targetEngineUntil` 没完成 → 取消它，改用系统声音。
- 系统声音到 `systemVoiceUntil` 没完成或失败 → 取消，用系统默认铃声（不合成）。
- 轮到自己时已经过了 `targetEngineUntil` → 跳过目标引擎；已经过了 `systemVoiceUntil` → 直接默认铃声。
- **`end` 只决定「还要不要发起预约」**：到了 `end` 还没开始调用系统的预约接口 → 不发起，抛 timeout，按 4.2 第 5 步处理（一般是删掉记录）。**一旦已经调用了预约接口，就必须等它返回**，哪怕超过 `end`，期间不出闸门。否则会出现我们以为失败、删了记录和文件，预约却随后在系统里落地的幽灵闹钟。

**等合成的方式**：合成跑在一个**非结构化任务**里，服务让它和一个定时器赛跑，谁先到用谁；定时器先到就取消那个任务，然后**不等它结束**，直接往下走。不能用任务组这类「退出前要等所有子任务结束」的结构：引擎万一不响应取消，整个保存就会卡死，还占着闸门。

**迟到的结果不会落地**：引擎按 7.1 的纪律只写自己的临时文件；把音频放进 `Library/Sounds`、写库、预约这三件事只由 `AlarmService` 在闸门内做，而它在定时器先到之后已经不再看那个任务的结果。

**什么时候会自动换回目标声音**：用的不是目标声音时 `voiceFallback=true`，下一次对账会试着换回。但 10 分钟内要响的不换。所以「稍后自动换」这句话只在**离响铃超过 10 分钟**时才说和才显示；倒计时的回复里一律不说。

**回复必须和实际结果一致：**

| 实际结果 | Siri 回复（闹钟） | Siri 回复（倒计时） | 卡片上的声音一行 |
|---|---|---|---|
| 用目标声音排上了 | 好，明天早上7点叫你健身。 | 好，15分钟后叫你。 | 我的声音 |
| 用系统声音排上了 | 上一句 +「这次先用了系统声音，打开阿古闹钟后会自动换成你选的声音。」（离响铃不足 10 分钟时改成「这次用的是系统声音。」） | 好，15分钟后叫你。这次用的是系统声音。 | 系统声音（稍后自动换）/ 系统声音 |
| 用默认铃声排上了 | 明天早上7点的闹钟设好了，但这次只能响普通铃声、不会说话。打开阿古闹钟后会自动补上声音。 | 15分钟的倒计时设好了，但这次只能响普通铃声、不会说话。 | 普通铃声（稍后自动换）/ 普通铃声 |
| 没权限 | 还没设成：请先打开阿古闹钟，允许闹钟权限。开了以后会自动排上。 | 还没设成：请先打开阿古闹钟，允许闹钟权限。 | 不显示卡片 |
| 其他原因没排上 | 没设成，请再说一次。（记录已删除，过后不会补出来） | 同左 | 不显示卡片 |

只有前三种情况才能说「设好了」。

`perform()` 的骨架：

```
deadline = Deadline.siriAlarm()      // 或 .timer(minutes:)；第一行就创建
draft = AlarmDraft(id: UUID(), schedule: …, task:, nickname: .inherit,
                   sentence: .template, sound: .defaultVoice, origin: .siri 或 .shortcut)
do    { summary = try await AppContainer.shared.alarms.save(draft, deadline: deadline)
        return .result(dialog: 按上表选句子, view: AlarmSnippetView(summary)) }
catch { return .result(dialog: 按上表后两行选句子) }      // 只有对白，没有卡片
```

### 8.4 短语

规则：必须含 App 名；避开会被系统抢走的「提醒」「设个提醒」「定个闹钟」【已验证：「设个提醒」被系统提醒事项抢走】。App 名本身带「闹钟」二字不可避免。

| Intent | 短语 |
|---|---|
| `RemindPresetIntent` | `\(.applicationName)叫我\(\.$task)`、`用\(.applicationName)叫我\(\.$task)`、`让\(.applicationName)叫我\(\.$task)` |
| `CreateAlarmIntent` | `\(.applicationName)叫我`、`用\(.applicationName)记一下`、`让\(.applicationName)叫我` |
| `StartTimerIntent` | `\(.applicationName)倒计时\(\.$duration)`、`\(.applicationName)倒计时`、`用\(.applicationName)倒计时\(\.$duration)` |
| `SpeakToSetIntent` | `打开\(.applicationName)说一句`、`\(.applicationName)听我说` |

B4 真机验证两件事：「阿古闹钟叫我」和「阿古闹钟叫我健身」会不会互相抢（抢的话 `CreateAlarmIntent` 只留「用…记一下」）；「倒计时」会不会被系统计时器抢走（抢的话换成「阿古闹钟过\(\.$duration)叫我」）。

### 8.5 回复卡片

`perform()` 返回 `some IntentResult & ProvidesDialog & ShowsSnippetView`【SDK】。`AlarmSnippetView` 和 App 内卡片用同一套颜色 token 和排版，静态展示，不放按钮：

```
┌─────────────────────────────┐
│ [明天 07:00]   只响一次       │   时间在橙色小标签里；倒计时显示「15分钟后 · 10:15 响」
│ 「7点了，小王该健身了」        │   那句话是最大的字
│ 🔊 我的声音                  │   按 8.3 的表显示
└─────────────────────────────┘
```

卡片里不能依赖网络图片和自定义字体；深浅色都要可读。Siri 整体界面仍是系统样式，这是平台限制，卡片只能改善内容区。

---

## 9. UI

作者已拍板的三项决定：视觉用 B「温暖生活风」；颜色跟随系统浅色深色；动效按调研第三节的 12 条。可交互样张见文首链接的 Flow 画板，布局以样张为准，文案和句子规则以本文为准。

### 9.1 视觉总则

- **风格**：米白底、大圆角白卡片（圆角约 24pt）、珊瑚橙点缀。系统字体。时间数字一律 `.monospacedDigit()`。
- **首页的主角是「到点要说的那句话」**，不是时间数字。卡片里那句话字号最大；时间放在橙色小标签里；重复规则和声音名是最弱的一层。
- **字号跟随系统动态字体**：所有文字用系统文本样式，不写死字号；卡片高度不写死，那句话可以换行。大字号下不追求好看，但时间、那句话、主按钮文字不能被截断（A25）。
- **顶部问候**随当前时间变化，称呼为空时只显示问候语（0.1 第 3 条）：

| 当前时间 | 问候 |
|---|---|
| 05:00–11:59 | 早上好，{称呼} |
| 12:00–17:59 | 下午好，{称呼} |
| 18:00–04:59 | 晚上好，{称呼} |

  回到前台时和跨过分界点时刷新。问候语由 AguCore 里的纯函数给出（注入当前钟点），可单测。
- **问候下面的第二行**（0.1 第 2 条）：有启用中的闹钟或倒计时 → 「下一个：{相对日} {时间}」（如「下一个：明天 07:00」「下一个：12 分钟后」）；没有 → 「按住下面的按钮，说一句话试试」。样张里的「今天和明天，我会叫你」不用，因为列表显示的是全部闹钟，这句话和内容对不上。
- **颜色全部用语义 token**：在 `Assets.xcassets` 里每个 token 建一个颜色集，填 Any（浅色）和 Dark 两套值。Swift 代码只通过 `Theme` 引用 token 名，**不出现任何色值字面量**。跟随系统外观自动切换，App 内不做手动切换。**缺 token 时先在 Assets 里加 token，再用**；不许就地写一个颜色。

| token | 用途 | 浅色 | 深色 |
|---|---|---|---|
| `bg` | 页面底 | #FBF7F2 | #1C1814 |
| `card` | 卡片 | #FFFFFF | #2A241F |
| `sheet` | 底部面板 | #FBF7F2 | #231E1A |
| `textPrimary` | 主文字 | #2B2622 | #F3EBE3 |
| `textSecondary` | 次要文字 | #6E6259 | #B3A598 |
| `accent` | 点缀、主按钮底、开关开 | #E46A3C | #F08A5D |
| `onAccent` | 橙色底上的文字和图标 | #FFFFFF | #1C1814 |
| `accentText` | 浅底上的橙色文字 | #A3481F | #FFB38F |
| `chip` | 时间小标签底、圆环底 | #FDEEE4 | #3A2A20 |
| `line` | 分隔线、描边 | #EAD9CA | #3D342D |
| `toggleOff` | 开关关 | #E2D6CB | #4A4038 |
| `taskBg` / `taskText` | 事项高亮 | #E3EFE6 / #2F6B45 | #203A2A / #9FD8B2 |
| `warnBg` / `warnText` | 「猜的」字段、黄色提示条 | #FFF3D6 / #7A5200 | #3D3113 / #F2D28A |
| `danger` | 取消态、错误、红色提示条 | #C0392B | #E0604F |
| `onDanger` | 红色底上的文字 | #FFFFFF | #1C1814 |
| `scrim` | 聆听时压暗背景 | 黑 55% | 黑 60% |

  对比度说明：
  - `accentText` 的浅色值比样张加深了（样张是 #B4532A，在 `chip` 底上约 4.4:1，不到 4.5；改成 #A3481F 后约 5.3:1）。
  - `onAccent`：深色模式下白字在 #F08A5D 上只有 2.47:1，所以深色用深字（约 7:1）。浅色模式下白字在 #E46A3C 上是 3.27:1，达到大号粗体文字的 3:1 标准，所以主按钮文字规定为 17pt 以上粗体（0.1 第 8 条）。
  - `warn*`、`onDanger` 和 `danger` 的深色值是本文补的。所有色值实现时用对比度工具复核一遍，要调就调 Assets。
  - AlarmKit 的 `tintColor` 也用 `accent`。它是在系统进程里画的，命名颜色能不能在那边解析出来要真机验证（V18）；不行的话 `tintColor` 是唯一允许写固定色值的地方。

### 9.2 动效总表

12 条动效、所在界面、落在哪一批（第 6 版调整：B2 排到了 B1b 前面，只带 #3、#4 两条和功能分不开的，其余都在 B1b），以及「减弱动态效果」打开时的替代。时长和弹簧参数用调研里的建议值起步，真机上调。

| # | 动效 | 界面 | 批次 | 减弱动态时 |
|---|---|---|---|---|
| 1 | 待机呼吸：主按钮 1.0↔1.03，约 3 秒一周期。**首页有进行中的倒计时时不呼吸** | 首页主按钮 | B1b | 不动 |
| 2 | 按下变形：按钮收成圆形并外圈发光，背景压暗 | 首页 → 聆听层 | B1b | 直接切换，淡入 |
| 3 | 聆听声波：随麦克风音量起伏，静音时微弱呼吸 | 聆听层；录原声时复用 | B2（录音时复用在 B3'b） | 一条静态音量条 +「我在听…」 |
| 4 | 上滑取消：越过阈值变红、文案「松开取消」、按钮缩小，越界瞬间震一下 | 聆听层 | B2 | 只变色和文案，保留震动 |
| 5 | 逐字出现：新识别的字淡入并轻微上移 | 聆听层转写文字 | B1b | 直接出现 |
| 6 | 实体高亮：时间片段和事项片段的底色淡入 | 聆听层转写文字 | B1b | 直接出现 |
| 7 | 确认卡弹出：自底部升起，字段自上而下错开约 40ms | 确认卡 | B1b | 整体淡入 |
| 8 | 试听声波：播放键变停止键，旁边小波形跟着跳 | 确认卡、新建面板、声音页、引导 | B1b | 只换图标 |
| 9 | 数字滚动：改时间时数字上下翻滚，宽度不抖（`.contentTransition(.numericText())`） | 新建面板、确认卡 | B1b | 直接换数字 |
| 10 | 开关：切换时整张卡片变淡到约 0.45，滑块轻微回弹，轻触感 | 首页卡片 | B1b | 只变淡，不回弹 |
| 11 | 新建插入：新卡片从上方滑入，橙色描边亮约 1 秒后消失 | 首页 | B1b | 不滑动，只亮描边 |
| 12 | 保存成功：主按钮变对勾并画出笔画，成功触感，面板收起 | 确认卡、新建面板 | B1b | 直接换成对勾，保留触感 |

约束（来自调研第四节）：

- **同一屏同一时刻只有一个持续的主动效。** 首页：有进行中的倒计时，圆环是主动效，主按钮不呼吸；没有倒计时，主按钮呼吸是主动效。聆听和确认时不叠加别的动画。
- 自己驱动的持续刷新（`TimelineView`）只在两处存在，离开即销毁：聆听声波、试听波形。倒计时卡的数字和圆环用系统自带的 `Text(timerInterval:)` 和 `ProgressView(timerInterval:)`，不自己每秒刷新。
- 所有动效可打断，不阻塞操作。
- 高亮不能只靠颜色：时间片段用实线下划线，事项片段用虚线下划线。
- 声波用真实音量加平滑，不用随机数。
- 只借鉴交互模式，不照搬别家的外观。
- 任何一条动效在真机上调不顺，退回系统默认过渡，不卡批次验收。

### 9.3 首页

```
┌──────────────────────────────────┐
│ 早上好，小王               ⚙︎   ＋ │
│ 下一个：12 分钟后                  │
│ [红条：闹钟权限没开 …  去设置]     │  ← 仅在未授权时
│ [黄条：已重新排好 2 个闹钟   ✕]   │  ← 仅在对账有改动时
│ ┌──────────────────────────────┐ │
│ │ (◔)  倒计时 · 还剩 12:41    ✕ │ │  ← 进行中的倒计时置顶；圆环是进度
│ │ 「15分钟到啦，小王该关火了」     │ │
│ │ 10:15 响 · 静音也会响          │ │
│ └──────────────────────────────┘ │
│ ┌──────────────────────────────┐ │
│ │ [明天 07:00]  只响一次    [开] │ │
│ │ 「7点了，小王该健身了」          │ │  ← 主角：那句话
│ │ 🔊 我的声音                    │ │
│ └──────────────────────────────┘ │
│ ┌──────────────────────────────┐ │
│ │ [周一三五 08:30]          [开] │ │
│ │ 「8点半了，小王该开会了」        │ │
│ │ 🔊 系统声音（稍后自动换）        │ │
│ └──────────────────────────────┘ │
│ ┌──────────────────────────────┐ │
│ │ [明天 20:00]              [!] │ │
│ │ 「晚上8点了，小王该给妈妈打电话了」│ │
│ │ 没排上：没有闹钟权限             │ │
│ └──────────────────────────────┘ │
│ 已结束 (3) ›                      │  只读；每条标「已响过」或「已过期，没确认响过」；可删
│                                  │
│   (  🎙 按住，告诉我几点叫你  )    │  ← 底部主按钮，宽胶囊形
└──────────────────────────────────┘
```

- **右上角「＋」**打开新建面板（9.6），「⚙︎」进设置。
- **倒计时卡**：置顶，按响铃时刻从近到远排。剩余时间用 `Text(timerInterval:countsDown:)`，圆环用 `ProgressView(timerInterval:)` 的圆形样式。到点后这张卡在下一次对账时消失（记录直接删除，0.1 第 4 条）。右上角「✕」取消倒计时（要确认一次）。倒计时卡没有开关，点卡片不进编辑。
- **闹钟卡**：按下次响铃时刻排序。点卡片进编辑（9.7）；左滑删除。闹钟正在响时编辑会被拒绝并提示「先停掉再改」；删除不受限制（会让它停）。
- 声音一行的「（稍后自动换）」只在离响铃超过 10 分钟时显示。
- 卡片上的提示文字由 `issueRaw` 和状态翻译而来：`pending` + `notAuthorized` →「没排上：没有闹钟权限」；`pending` + `notScheduled` →「没排上，下次打开 App 会再试」；`keepsOldTime` →「时区变了，仍按原定时刻响（当地 HH:mm）」；`recordingMissing` →「录音丢了，请重录」。
- 空状态：居中一句「按住下面的按钮，说一句『明早7点叫我起床』」。
- 用到的动效：#1、#10、#11。

### 9.4 聆听层

```
┌──────────────────────────────────┐
│          （首页被压暗）            │
│                                  │
│        明早  7点  叫我  健身       │  ← 实时转写；时间片段橙色实线，事项绿色虚线
│        ════  ═══       ┄┄┄┄      │
│                                  │
│           ▂▅▇▅▂▃▆▃               │  ← 声波
│        松手确认 · 上滑取消         │
│              ( ● )               │  ← 主按钮变成的圆，外圈发光
└──────────────────────────────────┘
```

- 上面画的是 B1b 的最终样子。**B2 先做朴素版**：纯文字的转写（不做时间和事项的高亮）、一个音量条（不做波形）、「松手确认 · 上滑取消」的提示、取消态变红。
- 聆听层盖在首页上、不拦触摸；主按钮全程是同一个视图，在首页底部的安全区里，不在列表里（5.1）。
- 引擎真正跑起来之后才显示「我在听…」并震一下；松手后等结果时显示「正在识别…」。
- 手指上滑越过阈值：变红，文案变「松开取消」。滑回恢复。
- 由 `SpeakToSetIntent` 唤起的自动听模式到 B4 再做：同一界面，底部多一个「说完了」和一个「取消」文字按钮。
- 用到的动效：B2 做 #3（先是音量条）、#4；B1b 加 #2、#5、#6，并把音量条换成波形。

### 9.5 确认卡（语音之后的底部面板）

```
闹钟                                    倒计时
┌──────────────────────────────────┐   ┌──────────────────────────────────┐
│ 你说：「明早7点叫我健身」           │   │ 你说：「15分钟后提醒我关火」        │
│ 明天 12月5日 周六 · 只响一次        │   │ 倒计时 · 15分钟后（约 10:15）响一次 │
│                                  │   │                                  │
│   07:00    [上午|下午]   改时间    │   │   15:00                 改时长    │
│                                  │   │                                  │
│ 「7点了，小王该健身了」      ▶ ∿∿  │   │ 「15分钟到啦，小王该关火了」  ▶ ∿∿ │
│ 🔊 我的声音                       │   │ 🔊 我的声音                       │
│ [改成每周] [换声音] [改这句话]     │   │ [换声音] [改这句话]               │
│                                  │   │                                  │
│ [        好，就这样        ]       │   │ [        好，就这样        ]       │
│             取消                  │   │             取消                  │
└──────────────────────────────────┘   └──────────────────────────────────┘
```

- 上面画的是 B1b 的专用版式。**B2 先复用已有的表单**，加上预填、「你说」一行、黄红标注和倒计时分支；卡片上的试听、改称呼和手写整句到 B1b 才有。状态规则见 5.3。
- 主按钮是整行的橙色大按钮（`accent` 底、`onAccent` 字、粗体），「取消」是下面的小号文字，两者不等大、不并排。
- 猜的字段用 `warnBg` / `warnText` 标黄，缺的和不合法的用 `danger` 标红，对应 5.3 的表。
- 「改这句话」里可以改称呼、改事项、手写整句。闹钟的「换声音」里有「录一句原声」，倒计时没有。
- 卡片持有一个草稿 id。保存失败后再点，用的是同一个 id，不会建出两个。
- 用到的动效：#7、#8、#9、#12。

### 9.6 新建面板（右上角「＋」）

```
┌──────────────────────────────────┐
│ 新建                          ✕  │
│ [   闹钟   |   倒计时   ]          │  ← 分段切换
│                                  │
│ ── 选「闹钟」时 ──                 │
│          07 : 00                 │  时间滚轮
│ 什么时候响                        │
│   ● 某一天：明天 12月5日 ›         │
│   ○ 每周重复：一 二 三 四 五 六 日 │
│                                  │
│ ── 选「倒计时」时 ──               │
│ 多久以后                          │
│   [5分钟] [10分钟] [15分钟] [30分钟] [自定义] │
│                                  │
│ 要做的事                          │
│   [起床] [健身] [吃饭] [吃药] …    │  预置事项小标签，点一下填入
│   [ 健身                       ]  │
│ 到点会说 · 我的声音            ›   │  点这里换声音
│ 「7点了，小王该健身了」   ▶   ›    │  点句子进「改称呼 / 手写整句」
│                                  │
│ [           保存           ]      │
└──────────────────────────────────┘
```

- **「某一天」的默认日期跟着时间走**：用户没亲手选过日期时，日期自动显示为「下一个该钟点」所在的那天（滚到已过的钟点就是明天，没过就是今天）。用户亲手选过日期后不再自动变。
- 「每周重复」一个星期都没选时，保存按钮不可点。
- 「自定义」展开小时和分钟两列滚轮，范围 1 分钟到 24 小时。
- **点句子那一行**进入和确认卡相同的「改称呼 / 改事项 / 手写整句」。
- **草稿 id**：面板打开时生成一个。切换「闹钟 / 倒计时」分段时保留已填的事项，但换一个新的草稿 id；旧 id 如果在库里留下了 `pending` 记录（没权限时保存过），一并删掉。关闭面板时同样清掉本面板留下的 `pending` 记录以外的东西不用管（失败的保存不留记录，见 4.2）。
- 保存时主按钮显示「正在合成…」。合成失败不拦保存：按 4.4 的顺序兜底排上，保存后提示「这次先用了系统声音」（离响铃超过 10 分钟时加一句「联网后会自动换回」）。没排上则留在面板里并显示原因。
- 用到的动效：#9、#12、#8；保存后回到首页触发 #11。

### 9.7 编辑闹钟

点首页闹钟卡片打开，内容和新建面板的「闹钟」一侧相同，没有分段切换，多一个「删除闹钟」。

### 9.8 首次引导（三步，每步一屏）

```
① 我该怎么称呼你？              ② 选一个声音                     ③ 允许闹钟
┌───────────────────┐         ┌───────────────────┐          ┌───────────────────┐
│ [ 输入框，可留空 ] │         │ ● 御姐      ▶ 试听 │          │ 到点要靠系统闹钟响， │
│                   │         │ ○ 萝莉 ○ 青年 ○ 中年│          │ 静音也能叫醒你。    │
│ 预览：             │         │                   │          │ 下一步请点「允许」。 │
│ 「7点了，小王该     │         │ 听到的是粤语？看这里 │          │                   │
│   起床了」         │         │ 以后可以录我的声音  │          │                   │
│ [跳过]    [下一步] │         │          [下一步] │          │      [好，去允许]  │
└───────────────────┘         └───────────────────┘          └───────────────────┘
```

预览句随输入实时变化；留空时预览「7点了，该起床了」。第 ② 步进入时自动播放默认声音的试听。

### 9.9 声音

```
┌──────────────────────────────────┐
│ ‹ 声音                            │
│ ┌──────────────────────────────┐ │
│ │ 默认声音：御姐          ▶ ∿∿  │ │  ← 顶部大卡片
│ └──────────────────────────────┘ │
│ 预设声音                          │
│  御姐                  ▶   ●      │
│  萝莉                  ▶   ○      │
│  青年                  ▶   ○      │
│  中年                  ▶   ○      │
│  我的声音              ▶   ○  ⋯   │  ← 没录过时这一行是「＋ 录一段，用你自己的声音」
│ 系统声音（备用）               ›   │  ← 点开才展开：婷婷等；里面有「听到的是粤语？」
│                                  │
│ 试听句子：「7点了，小王该起床了」    │
└──────────────────────────────────┘
```

- **预设声音**一组固定五行：四个端侧预设按 `KokoroPresets` 的顺序，然后是「我的声音」。
- 行内即点即听。第一次试听端侧预设要等模型加载，按钮上转圈；之后每次一两秒。
- 选中圆点 = 设为全局默认，随即调一次 `requestReconcile()`，提示「正在给闹钟换声音…」；没换成的保持旧声音，卡片上标出。
- 模型不在包里时，四个预设置灰，下面一行小字「这个版本没带预设声音的模型」。
- 「我的声音」一行的「⋯」：重录、删除。删除时它若是默认声音，先选一个新的默认。
- **系统声音**默认折叠。它是兜底用的，普通用户不需要看到。
- 单个闹钟的「换声音」进同一页面的选择模式，多两项：「跟随默认」和「录一句原声」（原声是只给这一个闹钟用的一段录音，和「我的声音」不是一回事，见 7.5）。
- 用到的动效：#8；录音时 #3。

录「我的声音」的流程：① 勾选「这是我本人的声音，或我已告知声音主人并取得其同意」（不勾下一步不可点）→ ② 没给过麦克风权限就先请求；被拒则显示说明和「去设置」→ ③ 屏幕上显示一句固定的话（「今天天气真不错，吃完早饭我想到楼下的公园里走走。」），用户按住录音照着念一遍（约 4.5 到 6.5 秒），带计时和「请在安静的地方录」提示；太短、太长、太小声会直接提示重录；录音被打断则作废 → ④ 可以回放自己的录音；同时自动合成一句试听并播放（要等几秒，按钮上转圈）→ ⑤ 觉得像就点「用这个声音」（这时才真正保存），旁边一个开关「设为默认声音」；不像就重录。页脚固定一句：「声音样本只留在这台手机上，不进备份。」完整规则见 7.7。

B5 的百炼克隆做完以后，这一页再加一组「克隆的声音」，流程和上面相同，可以有多个。

### 9.10 设置

```
称呼              小王                ›
默认声音           我的声音             ›
阿里云百炼
  API Key         ••••••••a3f2        ›   存在本机钥匙串
  业务空间 ID      ws-xxxx             ›
  [测试连接]
[有 1 个旧闹钟还没撤掉 · 重试]           ← 仅在待回收里有没处理完的系统闹钟时
[系统里有 1 个不认识的闹钟 · 清理]       ← 仅在未知预约数 > 0 时；点了要二次确认
说明
  · 别把本 App 设成「隐藏」或「需要面容 ID」，否则闹钟不会响
  · 出差换了时区，请打开一次 App
  · 一键唤起怎么配（轻点背面 / 控制中心）  ›
关于 / 开源许可（MIT）
调试（仅 Debug 构建）                  ›
```

改称呼后调一次 `requestReconcile()`，提示「正在更新闹钟的句子…」。

调试页（仅 Debug 构建）：系统闹钟列表、库记录、待回收记录、`Library/Sounds` 文件清单、三项语音识别探测值、AppLog、按钮「立即对账」「取消某个系统闹钟（制造缺失）」「塞一个未知系统闹钟」。

---

## 10. 实现批次

每批一个短命分支和一个 PR，过 Fable 审查后合并。每批都能独立编译、上真机。下表里除 B6 以外的内容都是 M1 必交付；要把其中任何一批挪出 M1，先改 `NORTH_STAR.md`。

**批次顺序（2026-12-05 按作者的决定调整）**：B1a 上真机后，作者最在意的是「用自己的声音」和「按住说话」，所以声音提前，云端克隆放到最后。

| 顺序 | 批次 | 一句话 | 状态 |
|---|---|---|---|
| 1 | B0 | 纯逻辑包 | 已完成，复审通过 |
| 2 | B1a | 服务层与最简界面 | 已合入，A2 真机通过 |
| 3 | **B3'a** | 四个端侧预设声音、声音页、全局默认 | 下一批 |
| 4 | **B3'b** | 「我的声音」（端侧 ZipVoice） | 设计已过审查，可开工 |
| 4.5 | **B3'c** | 每个闹钟录一句原声（单独一个小 PR） | |
| 5 | B2 | 按住说话设闹钟 | |
| 6 | B1b | B 风格界面、倒计时界面、动效 | |
| 7 | B4 | Siri、快捷指令、一键唤起 | |
| 8 | B5 | 百炼云端克隆（多个克隆声音） | |
| 9 | B7 | 自用一周与收尾 | |
| 可选 | B6 | 原生控制中心控件 | |

B3'a、B3'b、B2 都排在 B1b 之前，所以它们的界面先用系统样式做，功能跑通为准；配色和大部分动效到 B1b 一起上。

### B0 纯逻辑包 AguCore（已按第 3 版实现，需按第 4 版补一轮）

- **已完成**：`App/` 骨架、`project.yml`、AguCore 包、129 个测试。
- **第 4 版要补的**：
  - 解析器：五条通则（忽略空白、最前最长、每类只吃第一个、数字左边界、连接残字）；只注入 now 和时区，日历内部自建；超过 100 字直接判没听懂；事项取原始字符。
  - 时长：时长在前的触发形式和「再过」；小数、带百千的中文数、超长数字串按时长吃掉并判超出范围。
  - 重复：按固定顺序试（区间、序列、并列、工作日、周末、每天）；星期字不认阿拉伯数字；序列末字还给钟点；并列的分隔词可省；每晚、每早、每日；命中后吃掉多余的「每天」。
  - 日期：`(下下?|这|本)个?W`、`这/下周末`、`下个?月N号`、`每个月N号`、`N周后`；单独 `N号` 的右边界；年份只认四位；深夜规则。
  - 钟点和时段：新增时段词和单字「早」「晚」；省略「分」时分钟的三种写法；时段取紧贴钟点的那个；小时换算表；四个候选；「日期恰好是今天」不看说法；「整」的新规则。
  - 事项：套话动词和触发词的新定义；只剥第一处触发词；首尾清理做到不变为止。
  - 结果：`.dateGuessed` 标记；`ParsedParts`；没听懂的判定加上「闹钟 / 提醒 / 倒计时」。
  - B0 复审第二轮补的三条：单字时段「早 / 晚」的两个例外（前面是「最」、后面是不带分钟的「一点」）；深夜规则换来的日期按「别的日子」猜上午下午、换算后过期则退回日历本义；首尾成对的套话一起剥。「在」前面是「现」时不吃。
  - 测试：5.4 表一 #87、#88 改期望，新增 #74 到 #167，表二、表三（含 C8 到 C11）、表四；#19、#58 加 dateGuessed；5.5 加一行；6.2 加分界表。
  - 问候分界改为 12:00；删掉 `headline`（第二行文案改由界面按「下一个闹钟」生成）；删掉 `CommonTimerDuration`（B4 在 App 里建）。
- **实现时已做的判断，裁定如下**（都已写进 5.2）：「天天」前一字是今/明/后时不算重复 → 采纳；半夜/夜里没钟点按 noTime → 采纳；有时段没钟点没日期且默认时间已过顺延明天 → 采纳；每周重复没时段 1 到 5 点下午、6 到 11 点上午 → 采纳；「帮我定个闹钟」→ **改为出卡片（noTime）**，不判没听懂；`DraftSchedule` 兼任排程类型 → 采纳；span 用原句字符下标 → 采纳并写明预处理不得增删字符；`isValidDate` 只验年月日 → 采纳。
- **验收**：Mac 上 `swift test` 全绿。

### B1a 服务层与最简界面

- **内容**：四张表、`AppContainer`、`AlarmService`（保存、替换、开关、删除、对账、待回收处理、截止时间）、`AlarmKitGateway`、`AudioFinalizer`（含文件保护级别）、`SoundStore`、`SystemVoiceEngine` + `VoiceCatalog`、`AppLog`。界面只做最简的：一个系统样式的列表（启用中却没排上的要有标记）、一个系统样式的新建和编辑表单（闹钟）、设置里的称呼输入、「申请闹钟权限」入口、调试页、建库失败的错误页。不做主题、引导、动效、倒计时界面（倒计时的服务层逻辑和单测在这批做）。
- **单测（`AguClockTests`，假 gateway）**：
  - 替换流程的每个失败点：预约新的抛错（之后新 id 被待回收撤掉）、交换保存失败、取消旧的抛错且仍在、到上限、旧的正在响、预约前复查发现旧的 30 秒内要响。
  - `ensureScheduled`：换新 id 的那次保存之后状态是 pending；预约抛错后记录仍是 pending 而不是 active；**补排失败的一次性闹钟过点后被判「已过期」而不是「已响过」**；合成花掉时间后预约紧前的时间检查生效；打开开关失败后 isEnabled 回到 false。
  - 对账的每个分支：缺失补排、pending 的重新预约且旧 id 进待回收、fired 与 expired 的判定、时区三种情况（时区纠正不受 10 分钟窗口限制）、倒计时不因时区重排且结束后删除、关着且已过期的一次性闹钟被归档、未知预约不被取消、读列表失败中止、没权限时什么都不动。
  - 归档和回收：一次性闹钟结束后记录上的铃声和预约字段已清空，铃声文件最终被删掉；待回收的文件仍被引用时该行保留。
  - renderKey 是明文：同样的配置在两次「冷启动」（新建服务实例）之间算出来的值相同，对账不产生任何替换。
  - `VoiceCatalog.sync`：同一个系统声音两次同步后 id 不变；消失的标 unavailable 不删行。
  - **不空转**：目标声音一直不可用时，连续跑两轮对账，系统闹钟的预约和取消调用次数都是 0。
  - 合并：对账运行中被触发 5 次，结束后只补跑 1 轮。
  - 截止时间的各个分支（可控时钟 + 慢的假引擎）：目标引擎超时改系统声音、系统声音也超时改默认铃声、排队耗尽预算、迟到的合成结果不落地；到 end 还没发起预约则不发起；已经发起的预约即使超过 end 也等到返回。
  - **不响应取消的假引擎**（永不返回，取消也不理）：保存仍在截止时间内返回，而且下一次保存能进闸门。
  - 调用方任务被取消时，闸门里的操作照样跑完。
  - 同 id 同配置再保存一次：不产生任何预约或取消。
  - 保存失败的注入点：每一处保存失败后，库和系统闹钟的状态都能被下一轮对账收拾干净。
  - 新建失败的善后：非权限失败不留记录；没权限留 pending；倒计时任何失败都不留记录。
  - 用户删除正在响的闹钟会先调 `stop`。
- **验收**：A2、A3、A15–A21。
- **真机验证点**：V1–V5、V13、V15、V16、V17、V18、V19。
- **合并后作者就可以开始每天用它**（系统声音、朴素界面），越早用越早发现漏响错响。
- **作者要做的**：装到手机；建几个闹钟，锁屏静音等它响；响的时候打开一次 App；重启一次手机并且先不解锁，等闹钟响；改两次时区；把调试页日志截图发回。

### B3'a 端侧预设声音

- **开工前（作者要先做，见下）**：把 sherpa-onnx 的二进制和模型文件下到 Mac 上。
- **第一件事（半天，先做，不通就停下来回评审）**：把 sherpa-onnx 接进工程，在真机上用 Kokoro 合成一句话并播放出来（V21）；同时量出冷加载时间、单句合成时间、内存峰值（V22）和带模型的包安装一次要多久（V24）。
- **内容**：`scripts/fetch-models.sh`、`App/ModelAssets/.gitkeep`、`project.yml` 的包依赖和模型文件夹、`KokoroVoiceEngine`（含专用队列）、`KokoroPresets`（编号见 7.6）、`VoiceCatalog` 的三处改动、`AlarmService.setDefaultVoice` 和 `preview`、界面发起的操作包后台任务（4.1）。界面用系统样式：声音页（预设 / 系统两组、试听、设为默认）、新建和编辑表单里的「声音」一行（跟随默认或指定）。调试页加：模型加载时间、最近一次合成时间、内存峰值、「立即释放模型」按钮（通过 `AppContainer` 持有的具体引擎类型拿）。
- **单测**：`VoiceCatalog` 对预设按名字匹配，换编号后行的 id 不变、engineVoiceRef 变；必需文件缺任何一个时四行都是 unavailable 且不崩；两类声音在同一次登记后默认声音落在第一个预设上，已有默认的不被改；默认声音是不可用的预设时保存闹钟落到系统声音；`setDefaultVoice` 之后对账把跟随默认的闹钟换掉；`preview` 不占闸门、超时会返回。引擎本身（句柄为空算失败、采样数为 0 算失败、排到队头先查取消）用假的底层接口测。
- **验收**：A9、A27、A28、A30、A31。
- **真机验证点**：V21、V22、V24、V25、V26。
- **作者要做的**：
  1. 开工前在 Mac 上跑两条命令（Opus 会给出原文）：一条是 `xcodebuild -resolvePackageDependencies`（从 GitHub 下约 55MB 的库，很慢，可能要一二十分钟甚至更久，断了就按给你的 `curl -C -` 命令续传）；一条是 `scripts/fetch-models.sh`（从国内镜像下约 176MB 的模型，几分钟）。
  2. 装到手机后在声音页把四个预设各听一遍，告诉我哪个不满意（会换成备选）。
  3. 选一个当默认，设个闹钟，点完保存马上锁屏，等它响。

### B3'b 「我的声音」

- **第一件事（先做，超线就停下来回评审）**：在真机上把 ZipVoice 跑通并量数（V27），同时量 400MB 的包安装和重装各要多久（V24，决定模型打进包还是拷进容器）。
- **内容**：
  - `fetch-models.sh` 的 ZipVoice 一组：只校验，不下载（7.7）。
  - `LocalModelQueue`：从 `KokoroVoiceEngine` 搬出队列和句柄管理（搬家清单见 7.7），`KokoroVoiceEngine` 改为往它上面派活；B3'a 的行为和单测不变。
  - `ZipVoiceRuntime` 接缝和 `ZipVoiceEngine`（kindRaw `localClone`；按 Voice 合成、按样本文件地址合成两个入口；`numSteps` 显式传 4；不传 `data_dir`、不传规则文件）。
  - AguCore：`ZipVoiceTextFallback` 和「样本版本 → 固定句」的表。
  - 样本处理函数（不用 `AudioFinalizer`）、`Recorder`、不删文件的回放。
  - `AlarmService`：`makeRequest(voice)`、`previewCandidate`、`saveMyVoice`、`deleteMyVoice`、启动时清无主样本；对账第 2 步按引擎种类排序；`voiceCannotSpeak`。
  - 界面：录「我的声音」的流程（9.9）、声音页里那一行的重录和删除、设置里的「开源许可与致谢」页。
  - `VoiceSamples/` 不进备份。
- **单测**：
  - `LocalModelQueue`（假的加载和生成）：连续要同一个模型只加载一次；换模型时旧句柄先置空再加载新的，任何时刻最多一个；两个引擎都没活时才算空闲；进后台且空闲时释放。
  - `ZipVoiceEngine`：样本文件不在、版本认不出、模型文件缺一个都失败且不崩；句柄为空、采样数为 0 算失败；取消立刻抛错；**交给生成接口的文本只含词典认识的字符**（拿 `lexicon.txt` 的键集合校验，用假的生成接口断言收到的文本）；`numSteps` 传的是 4。
  - `ZipVoiceTextFallback`：7.7 的测试表和性质测试；字母表里的每个字都在词典里。
  - `makeRequest`：克隆类声音没有 consentAt 时抛错。
  - 样本把关：短于 3 秒、长于 8 秒、峰值低于 -30 dBFS 的被拒。
  - `saveMyVoice`：保存失败时新文件被删、旧的原样；重录后 engineVoiceRef 变、旧样本被删、用它的闹钟在对账后重新合成。
  - `deleteMyVoice`：还是默认声音时抛错；删除后单独指定用它的闹钟（含关着的）回到跟随默认；样本文件被删。
  - 启动清理：不被引用的样本文件被删，被引用的不动。
  - 整句念不了时：闹钟用系统声音排上，issue 是 `voiceCannotSpeak`，连续两轮对账对系统闹钟零改动。
  - 对账按引擎种类分组的顺序。
- **验收**：A29。
- **真机验证点**：V24、V27；V23 留到 B4。
- **作者要做的**：
  1. 先听素材文件夹里那两份对比样本（3.9 秒参考和 7.5 秒参考），告诉我哪个更像你（0.1 第 12 条）。
  2. 装好后在安静的地方照着屏幕念那句话；听试听，告诉我像不像（不像就重录一次再比）。
  3. 设为默认，建一个闹钟等它响。
  4. 模拟做饭：连着设三个倒计时（比如 1 分钟、3 分钟、5 分钟），告诉我每次点保存后等了多久、响的时候各是谁的声音。
  5. 建一个事项里带英文的闹钟（比如「做PPT」），听它怎么念。
  6. 重录一次「我的声音」，确认之前的闹钟换成了新录的。

### B3'c 每个闹钟录一句原声

- **说明**：从 B3'b 里拆出来，单独一个小 PR。和「我的声音」没有依赖关系，只是共用 `Recorder`。
- **内容**：新建和编辑表单里「声音」一行多一项「录一句原声」；原声闹钟的保存、重录、删除（7.5）；`Recordings/` 不进备份。
- **实现提醒**：保存原声闹钟时，临时录音是**复制**到母带文件名，不是移动。这样保存失败后临时录音还在，用户重试不用重录。
- **单测**：原声闹钟的母带和铃声在重录后经待回收删除；母带丢失时用默认铃声并标 `recordingMissing`。
- **验收**：A10。
- **作者要做的**：给某个闹钟录一句原声，等它响；再重录一次。

### B2 按住说话设闹钟

- **内容**：
  - `SpeechToText` 协议和 `SFSpeechToText`（强制端侧、写死的音频启动和结束顺序、音量输出）。
  - `ListeningSession` 状态机（只做按住说）。
  - 手势：`UIGestureRecognizerRepresentable` 包的长按识别器；主按钮放在首页底部安全区。
  - 聆听层（朴素版：纯文字转写、音量条、取消态）。
  - 确认卡：复用 `AlarmFormView`，加预填、「你说」一行、黄红标注、倒计时分支；5.3 的状态规则和「主按钮能不能点」的纯函数。
  - 权限申请（首次按下只申请）和不可用时的具体指引。
  - 解析器：星期序列认阿拉伯数字（5.2，#155 到 #158）。
  - 首页列表里倒计时那一行加计时文本（`Text(timerInterval:)`）。
  - Info.plist 的语音识别说明改成只在本地识别。
  - 调试页：识别探测值（创建识别器后立刻读一次、几秒后再读一次）。
- **不在这批做**：实时高亮、波形、其余动效、卡片专用版式和试听（B1b）；自动听模式（B4）；按下时加载端侧模型。
- **端侧模型什么时候加载**：现在不在按下时加载。真机上量出来冷加载加首句超过 5 秒的话，改成在松手出卡片时预加载（5.1）。
- **单测**：
  - `ListeningSession` 状态机（用假的 `SpeechToText`）：松手后出最终结果；等 1.5 秒超时用中间结果；松手后来了错误但有中间结果仍出卡片；按住不足 0.3 秒；上滑取消；手势被系统取消；离开前台；松手前流出错；松手后流出错且没有任何结果；空结果算没听清；自己取消引起的 301 被吞掉；收尾期间再按被拒；按满 30 秒自动收尾；`started` 之前不显示「我在听」。
  - 手势到会话的映射：`.ended` 按位移判确认或取消；`.cancelled`、`.failed` 都是取消。
  - 卡片状态映射（表驱动）：每个标记以及常见组合 → 各栏的标注、主按钮能不能点、生成的草稿。包括：日期没明说时改钟点日期跟着变；明说了不变、过了标红；`.invalidDateTime` 要亲手选过才解禁；红盖黄；改过的栏去标注；`.pastTime` 的预填；倒计时的「约 HH:mm」随时间变。
  - 主按钮判定函数和 `AlarmService` 的校验对同一批输入结论一致。
  - 保存返回没有权限时卡片关闭。
- **动效**：#3（音量条）、#4。**减弱动态效果的替代这批就要有。**
- **验收**：A4、A5、A6、A7、A23；并在打开「减弱动态效果」后按住说一句，功能正常、没有持续的动画。V11 先测。
- **真机验证点**：V11、V20、V28、V29。
- **作者要做的**：授权麦克风和语音识别（第一次按下只是申请权限，要再按一次才开始听）；照着念 12 句（从 5.4 的表里挑，含 #1、#2、#14、#39、#41、#60、#67、#155），把「听到的原话」和卡片不一致的截图发回；试两次上滑取消；按住时让别人给你打个电话，看它是不是干净地停了；说一句话中间停顿 2 秒再接着说；开飞行模式再试 3 句。

### B1b B 风格界面

- **内容**：`Theme` 与颜色 token（Any/Dark）、引导三步（第 2 步是五个预设）、首页（问候、第二行、闹钟卡、倒计时卡）、右上角「＋」新建面板（闹钟 / 倒计时，含改称呼和手写整句）、编辑页、声音页和聆听层、确认卡换成正式样式、动态字体。
- **动效**：#1 待机呼吸、#2 按下变形、#5 逐字出现、#6 实体高亮、#7 确认卡弹出、#8 试听声波、#9 数字滚动、#10 开关、#11 新建插入、#12 保存成功，以及各自的减弱动态替代。
- **验收**：A1、A8、A24、A25、A26。
- **作者要做的**：走一遍引导；用「＋」建一个闹钟和一个 5 分钟倒计时；切一次深色模式；把系统字号调到最大看一眼；打开「减弱动态效果」走一遍按住说话。

### B4 Siri、快捷指令、一键唤起

- **内容**：四个 Intent、两个枚举、短语、`AlarmSnippetView`、`AppRouter` 与自动听模式、五种回复、设置里的「一键唤起怎么配」说明页。
- **验收**：A11、A12、A13；并对 Siri 说一次「阿古闹钟倒计时15分钟」，到点响。
- **真机验证点**：V6–V9、V14、V23。
- **作者要做的**：对 Siri 把 8.4 的短语各说一遍，记下哪些被系统抢走；配一次轻点背面；试着把控制中心的「快捷指令」控件指到「说一句设闹钟」，告诉我能不能直接选到。

### B5 百炼克隆

- **说明**：云端克隆排在最后。「我的声音」已经由端侧的 ZipVoice 解决，这批的价值是「可以克隆多个声音（比如家人的）」和给不想打包大模型的人一条路。
- **内容**：`KeychainStore`、`BailianCosyVoiceEngine`、设置里的 key 和业务空间 ID、测试连接、克隆流程与同意勾选、克隆声音的删除（含待删重试）。
- **B5 开工前要回到设计上定的三件事**（B1a 故意没做）：给引擎协议加「是否已配置好」的查询和引擎参数（没填 key 的提示、target_model）；对账里的云端合成要挪到闸门外面做（一次最多等 22 秒，占着闸门会卡住用户的保存），合成完再进闸门、重新读记录确认配置没变再提交；云端连不上时要不要「一轮对账里失败一次就不再试别的闹钟」（如果加，只针对云端引擎，系统声音兜底不受影响）。
- **验收**：A14；并复测 A11（默认声音设为克隆声后，Siri 建的闹钟是克隆声；断网时先用系统声音，联网打开 App 后自动换回）和 A23（默认声音是克隆声时设 15 分钟倒计时：5 秒内没合成好就先用系统声音排上）。
- **真机验证点**：V12。
- **作者要做的**：在阿里云百炼开通服务，拿到 API Key 和业务空间 ID（Opus 给一步步的说明）；在安静的地方录 15 秒；试听后告诉我像不像。

### B6 原生控制中心控件（可选，不算 M1 验收）

- **内容**：一个 Widget 扩展 target，包名走新增的 xcconfig 变量，里面一个 `ControlWidgetButton` 调 `SpeakToSetIntent`。不用 App Group。
- **前提**：B4 验证后，作者觉得系统「快捷指令」控件那条路不够顺才做。
- **验收**：控制中心和锁屏底部能加上带本 App 图标的按钮，点了直接进聆听。
- **作者要做的**：在控制中心加一次控件。

### B7 自用一周与收尾（M1 验收）

- **内容**：修自用中发现的问题；README（安装步骤含「复制 `Local.xcconfig.example`」、隐私说明、禁止用途、已知限制）；LICENSE（MIT）；全仓隐私扫描。
- **验收**：A22；V10（7 天签名过期）。
- **作者要做的**：连续 7 天只用它起床健身，漏响或错响当天告诉我；第 7 天之前设一个第 8 天的闹钟，**不要重装**，看过期后还响不响。

### 10.8 可选项：锁屏和灵动岛倒计时（B6 之后，不算 M1）

- **做什么**：倒计时期间在锁屏和灵动岛显示剩余时间。
- **怎么做**：倒计时改用 AlarmKit 的 `countdownDuration`，并在 B6 的同一个 Widget 扩展里提供 Live Activity 界面。
- **代价**：必须先有 B6 的扩展；要新写锁屏和灵动岛两套界面；倒计时的预约方式从 `.fixed` 变成带 countdown 的配置，对账里「一次性的」判断要多一种状态（`countdown`、`paused`【SDK】）；免费账号下扩展每 7 天随 App 一起重签。
- **前提**：M1 自用一周后，作者确认 App 内的倒计时卡不够用再做。

### 10.9 原「并行支线 L：端侧语音实验」已并入主线

第 5 版里这是一条不阻塞主线的两天实验。2026-12-05 起端侧预设声音提前到 M1，实验的两部分各有去处：Kokoro 的集成和测量是 B3'a 的第一件事；零样本克隆的对比由协调者先在 Mac 上做，真机部分在 B3'b（V27）。不再单独建 `Lab/TTSLab` 工程，也就不用为它腾一个自签 App 的名额。

---

## 11. 风险与真机验证点

### 11.1 需要真机验证的点

| # | 验证什么 | 在哪批 | 不过怎么办 |
|---|---|---|---|
| V1 | 替换流程按「先排新的、再撤旧的」在真机上成立：编辑后系统里只剩新的一个；新旧短暂并存时不报错。失败场景（到上限、取消失败、保存失败、30 秒复查）由单测覆盖；「正在响时不被动」由 A21 真机覆盖 | B1a | 必须过；过不了说明 gateway 用法有误 |
| V2 | 一次性闹钟响过并停止后，从 `manager.alarms` 里消失（Apple 文档如此） | B1a | 「已响过」的判定依赖它。不成立则回到评审，改判定依据 |
| V3 | 一次性闹钟设到 3 天后、中途重启，准点响且半夜 12 点不误响 | B1a 起，跨批观察 | 记录复现条件和日志，回到设计评审。不预设替代方案 |
| V4 | Siri 语言设为粤语时，指定 zh-CN 声音 identifier 读的是什么 | B1a | 靠试听 + 帮助文案（7.3） |
| V5 | 系统合成的 buffer 采样率（预期 22.05kHz）经 Finalizer 转 44.1kHz 后，闹钟照播 | B1a | 排查转换参数 |
| V6 | 「阿古闹钟叫我健身」是否只追问时间；与「阿古闹钟叫我」是否互抢 | B4 | 删减 `CreateAlarmIntent` 的短语 |
| V7 | Siri 后台冷启动时，`AppContainer`、系统合成、百炼请求都能在截止时间内完成 | B4、B5 | 已有兜底（8.3）；必要时调小各阶段时间 |
| V8 | 系统「快捷指令」控件、轻点背面能否直接选 App Shortcut | B4 | 让用户建单步快捷指令；或做 B6 |
| V9 | `SpeakToSetIntent` 打开 App 后恰好开始一次录音（冷启动、已在前台、从锁屏解锁三种） | B4 | 进入后显示大按钮让用户点一下再录 |
| V10 | 免费签名 7 天过期后，已预约的闹钟还响不响 | B7 | 不响则 README 写明「每 6 天重装一次」 |
| V11 | `SFSpeechRecognizer(zh-CN).supportsOnDeviceRecognition` 在 13 Pro Max 上为 true，飞行模式能识别。测法：先到系统设置确认中文听写资源已经下载；调试页在创建识别器后立刻读一次这个值，几秒后再读一次（刚创建时可能还没准备好） | B2 第一件事 | 按住说话在这台手机上不可用，B2 无法验收。回评审，改用 `SpeechAnalyzer` 体系再测 |
| V12 | 百炼：`audio` 字段传 Base64 Data URI、44.1kHz WAV 输出、删除音色接口 | B5 | 按当时官方文档调整，差异只在引擎文件内部 |
| V13 | 锁屏标题对长句的显示（是否截断） | B1a | 标题超过约 20 字时改用短标题「{时间} {事项}」 |
| V14 | 「阿古闹钟倒计时15分钟」是否被系统计时器抢走；Siri 追问时长时能否用「15分钟」回答 | B4 | 换短语（8.4）；追问不好用则只保留带档位的短语 |
| V15 | 1 分钟倒计时：`.fixed` 设到约 1 分钟后（带秒）能准点响，误差在几秒内 | B1a | 误差大则把最短时长提高到 2 分钟，或把响铃时刻对齐到整秒后再测 |
| V16 | 手机重启后**不解锁**，自定义声音的闹钟照播（文件保护级别设为 none 之后） | B1a | 不播自定义声音则排查保护级别是否真的生效；仍不行就在 README 写明「重启后要解锁一次」 |
| V17 | 把 `.fixed` 设到一个已经过去的时刻，系统怎么反应（抛错、立刻响、还是静默接受） | B1a（调试页按钮） | 结果只用于确认「现在 + 5 秒」这道保护够不够；立刻响的话把 5 秒调大 |
| V18 | AlarmKit 的 `tintColor` 用 Assets 里的命名颜色，在锁屏响铃界面上颜色正确、深浅色都对 | B1a | 不对则 `tintColor` 改用固定色值（唯一例外） |
| V20 | 对着手机说「每周一三五早上7点」，识别出来的是「一三五」还是「135」 | B2 | 两种写法解析器都认了（5.2 第 2 步，写成数字时星期一栏标黄）。这里只是记录真机上哪种更常见；如果几乎总是「135」，考虑去掉黄标 |
| V28 | 按住说到一半停 2 秒再接着说，前半句会不会丢、识别会不会提前结束 | B2 | 提前结束：把前后两段的结果拼起来，或在提示里写「一口气说完」 |
| V29 | 松手的瞬间，最后一个字会不会丢 | B2 | 会丢：松手后多录 0.2 到 0.3 秒再结束 |
| V21 | sherpa-onnx 能不能按 `exactVersion: 2.0.3` 用 SPM 直接接进 XcodeGen 工程并在真机上链接通过；Swift 包装层是包里带的还是要自己拷一份。同时确认两件事：接进来以后**模拟器上的单测仍能链接、全绿**；故意删掉一个模型文件再装，**预设显示不可用、App 不崩** | B3'a 第一件事 | 手动引预编译的 xcframework 和 onnxruntime |
| V22 | 13 Pro Max 上 Kokoro 的冷加载时间、热合成一句的时间、内存峰值。线程数 1 和 2 各测一遍。内存看 `ledger_phys_footprint_peak`（进程的物理内存峰值），**不挂调试器**测。通过线：热合成不超过 3 秒、冷加载加首句不超过 8 秒、内存峰值不超过 1GB | B3'a 第一件事 | 冷加载超过 8 秒：倒计时和 Siri 基本都会先用系统声音，写进已知限制，并在 B2 开工前决定要不要加预热。内存超线：用更少的线程、更积极地释放；仍不行回评审 |
| V23 | Siri / 快捷指令在后台冷加载 ZipVoice 合成（预设和我的声音都用它），会不会因为内存被系统杀掉；锁屏状态下能不能读到样本文件 | B4 | 被杀则后台一律不用端侧引擎，直接系统声音，打开 App 后自动换 |
| V24 | 带模型的包（两组一起约 400MB）用 `devicectl` 装到手机：**第一次**要多久；**模型没变、只改代码再装一次**要多久 | B3'b 第一件事（文件都已就位，现在就能量） | 再装一次超过 1 分钟：两组模型都改成从 App 容器读，用 `devicectl` 拷一次（7.7） |
| V25 | 带上三个规则文件之后，Kokoro 读手写整句里的阿拉伯数字和英文单词是否正常；Mac 上的怪文本压测有没有让底层崩溃的输入（协调者在跑） | B3'a | 数字仍读不对：回评审。有会崩的输入：加崩溃哨兵（7.6） |
| V26 | 自动选出的四个音色（13、43、98、101），作者在真机上听了是否接受 | B3'a | 不接受的先换成 7.6 表里的备选（33、55、90、88），只改 `KokoroPresets` |
| V27 | ZipVoice 在 13 Pro Max 上（测法同 V22）。四条线：① **冷加载加首句不超过 10 秒**（第 7 版起预设也走 ZipVoice）；② **对账里换一个闹钟的声音，占着闸门不超过 5 秒**；③ 内存峰值不超过 1GB，预设和我的声音来回合成 5 次内存不往上涨；④作者听着像本人。另看两件事：一句普通长度的闹钟话是不是一次合成出来的；「默认是我的声音、连着设几个倒计时」时实际各用了谁的声音 | B3'b 第一件事 | ① 或 ② 超线：对账的维护合成挪出闸门（做法见第 6 版增补审查前的 7.7 草稿：闸门内记快照、闸门外合成、再进闸门核对后提交），并回评审。③ 超线：减线程，仍不行回评审。④ 不像：换成长一点的固定句（新版本号）重录再比 |
| V19 | 闹钟权限被拒（或还没问过）时，读系统闹钟列表是抛错、返回空、还是返回真实内容；已有的预约还在不在 | B1a（调试页） | 结果只用于确认「没权限时对账和待回收一律不动」这条规则够不够。若被拒后系统自己清掉了预约，重新授权后的对账会按「缺的补」处理 |

### 11.2 风险

1. **AlarmKit 自身不稳定**。论坛有系统升级后不响、一次性闹钟半夜误响、密集排程时迟响的报告【部分核实】。我们不针对这些未复现的报告预先加机制；对账的「缺的补」能覆盖「闹钟丢了」这一类，其余靠 AppLog 和自用一周（A22）发现后再回评审。
2. **免费签名 7 天过期**。即使 V10 通过，App 过期后也打不开、没法改闹钟。分发层面的限制，MVP 不解决，README 写明。
3. **粤语问题没有代码层面的确定解**（7.3）。
4. **语音识别听错数字**（「七点」和「一点」、「四点」和「十点」、「十五分钟」和「五十分钟」）。对策：确认卡片必经、原话回显、时间和时长用大字。不做自动保存。
5. **解析规则只覆盖常见说法**。对策：测试表是规格，新发现的句式先判断「会不会悄悄排错」——会，就加一行测试再改规则；不会，就加进「不处理」。解析不了的一律落到卡片手动改，不猜。
6. **时区**：App 没打开时一次性闹钟按旧时区响（4.6）。已知限制。
7. **云端依赖**：百炼接口近期在改版。对策：所有云端细节封在一个引擎文件里；任何云端失败都退回系统声音，闹钟一定排得上。
8. **「新旧并存」的窗口**：替换时新旧两个系统闹钟会短暂同时存在；取消旧的失败时会持续到下次对账。最坏结果是响两次，不会漏响。界面上明说。
9. **Intent 时限**：约 30 秒来自 Apple 文档的一般说明，不是保证。总预算 + 三级兜底，V7 验证。
10. **倒计时只在 App 内可见**。锁屏上看不到剩余时间（10.8 说明了补上它的代价）。到点响铃不受影响。短倒计时（不足 10 分钟）先用了系统声音就不会再换回目标声音。
11. **动效工作量**。12 条动效分散在 B1b 到 B3，每条都要做减弱动态的替代。对策：先用系统默认过渡把功能跑通，再逐条加；任何一条在真机上调不顺，退回系统默认，不卡批次验收。
13. **端侧模型在 A15 上没有任何实测数据**。加载时间、合成时间、内存都是估算。对策：B3'a 的第一件事就是量这三个数（V22），不达标就停下来回评审；所有失败都落到系统声音，闹钟一定排得上。
14. **「我的声音」用的 ZipVoice 只在 Mac 上测过**。手机上的速度、内存、两个模型来回切换的代价都是估算（V27）。它的权重仅限非商用，将来项目若要收费或上架，这个功能得换模型。它只认中文：数字靠我们转成汉字，字母只能逐个念，别的符号直接丢掉（7.7 的文本兜底）。
15. **包体积**。两组模型打进包以后 App 约 400MB，免费账号又要每 7 天重装。处理办法由 V24 的数字决定（7.7）。「我的声音」的模型只能从 GitHub 下，国内很慢，对将来别的用户是个门槛（0.1 第 14 条）。
12. **隐私与合规**：声音样本属于生物识别信息。对策：同意勾选落库、样本只在手机和用户自选的云之间传输、本地样本可删、key 只在 Keychain、日志字段白名单、仓库忽略所有音频；语音识别只在手机本地做，说的话不离开手机。铃声文件为了重启后能播而不加密保护，它的内容只是一句提醒的话。

---

## 附录 A：不变量（Fable 审查清单）

1. 建、改、删闹钟和倒计时的所有入口只调 `AlarmService`；UI 和 Intent 不直接碰 `AlarmManager` 和引擎。UI 与 Intent 用的是 `AppContainer.shared` 里的同一个实例。
2. 交给 AlarmKit 的声音只有两种：`Library/Sounds` 里确实存在的规格文件（CAF / 16-bit PCM / 单声道 / 44.1kHz / ≤ 29 秒，传名带 `.caf`，保护级别 none）；或显式的系统默认铃声（此时 `soundFileName == nil` 且 `voiceFallback == true`）。
3. 替换已有闹钟时，新的预约成功并且新记录保存成功之前，不取消旧预约、不删旧文件。
4. 取消任何系统闹钟、删除任何铃声或母带文件，只能通过处理一条 RetiredResource 完成；删文件前旧预约已确认不在，且该文件不被任何 AlarmItem 引用。
5. 取消、替换、结束一个系统闹钟之前必须重新查询它的状态；正在响的不动（用户亲手删除除外，那时先 `stop`）。自动维护不碰 10 分钟内要响的闹钟；任何替换在预约新的之前，旧的 30 秒内要响就放弃。
6. 读系统闹钟列表失败不等于空列表；失败时对账中止；没有权限时对账和待回收都不动。取消抛错后以重新查询的结果为准；预约抛错一律当失败。每次预约都用新的 systemAlarmID，旧的进待回收。记录的状态只有在预约成功返回之后才是 `active`。一旦调用了系统的预约接口，就等它返回，期间不出闸门；闸门里的操作不随调用方取消。
7. 系统里不属于任何 AlarmItem、也不在待回收里的预约，自动流程不取消，只报告。
8. 一次性的（含倒计时）判为「已响过」必须同时满足：曾成功预约、该次预约的时刻已过、系统列表里已没有它。否则只能判「已过期」。
9. 倒计时的响铃时刻在保存时定死，之后任何流程都不改它（时区变化、换声音都不改）。
10. **自动维护没有进展时，对系统闹钟零改动。** 目标声音一直合成不出来时，连续对账不产生任何预约或取消。
11. 对用户说「设好了」当且仅当系统预约已确认成功；用的不是目标声音时必须明说；不承诺不会兑现的「稍后自动换」。新建失败（除没权限外）不留记录。
12. 引擎只写自己的临时文件并通过返回值交付；被取消后立刻返回，不产生任何持久化效果。服务等合成时不依赖引擎配合取消。模型对象不离开主 actor；改模型到保存之间没有 `await`；建库失败不删库。renderKey 是明文，不用进程内随机播种的哈希。
13. API key 只在 Keychain。日志只记白名单字段。
14. 没有 `consentAt` 不能创建克隆音色（UI 层和引擎入口各检查一次）。云端返回 voice_id 后先落库再做别的。
15. 不加任何 entitlement；不写死团队 ID、个人包名、称呼、人名。仓库里没有音频、模型文件、`Local.xcconfig`、`.xcodeproj`。
16. Swift 代码里没有色值字面量（`tintColor` 在 V18 不过时是唯一例外），颜色只通过 token 引用，缺 token 先加 token；每条动效都有减弱动态的替代；文字用系统文本样式。
17. AguCore 不依赖 UIKit、AlarmKit、SwiftData、AppIntents；解析器、模板、问候语不读系统时钟和时区，全部注入；解析器不改写事项原文，预处理不增删字符。
18. 北极星对照：响铃不依赖网络和 App 进程；默认路径零注册零费用；云服务只是可选项；MVP 没有任何扩展 target。
19. 端侧模型：模型文件和参考音频不进 git；模型句柄只在那一条专用串行队列上被碰（B3'b 起两个端侧引擎共用这一条），换模型时旧句柄先置空，任何时刻内存里最多一个模型；句柄为空或采样数为 0 一律算失败；预设可用与否看必需文件是否逐个存在；说话人编号只写在 `KokoroPresets` 一处；端侧引擎的任何失败都落到系统声音，不新增兜底路径。
21. 「我的声音」：**固定句只要改动就必须换新的样本版本号**，旧版本的句子保留；交给 ZipVoice 的文本只含它的词典认识的字符；克隆类声音没有同意时间就造不出合成请求；候选样本在用户点「用这个声音」之前不落盘；人声原件（样本、母带）不进备份；MIT 只管代码，带 ZipVoice 权重的 App 不能售卖（B7 之前在 App 的许可页告知，README 于 B7 建立时写入）。
20. 界面发起的闸门操作包在后台任务里：用户点完保存立刻锁屏，这次操作也要做完；做不完时回到前台必须明确告诉用户没设成。

## 附录 B：本次核实用到的来源

- 本机 SDK 接口文件：`iPhoneOS27.2.sdk` 的 AlarmKit、AppIntents、Speech、WidgetKit `.swiftinterface` 与 `AVSpeechSynthesis.h`、`SFSpeechRecognizer.h`。
- SpeechTranscriber 文档：<https://developer.apple.com/documentation/speech/speechtranscriber>
- supportedLocales 打印清单（第三方）：<https://antongubarenko.substack.com/p/ios-26-speechanalyzer-guide>
- SpeechTranscriber 机型反馈：<https://developer.apple.com/forums/thread/802863>、<https://developer.apple.com/forums/thread/807739>
- 普通话被读成粤语：<https://developer.apple.com/forums/thread/772348>、<https://developer.apple.com/forums/thread/792744>
- AlarmKit 一次性闹钟半夜误响：<https://developer.apple.com/forums/thread/815714>、<https://developer.apple.com/forums/thread/820388>
- AlarmKit 升级后不响、文字丢失：<https://developer.apple.com/forums/thread/809398>、<https://developer.apple.com/forums/thread/802740>
- 百炼声音复刻：<https://help.aliyun.com/zh/model-studio/cosyvoice-clone-design-api>
- 百炼非实时合成 HTTP 接口：<https://help.aliyun.com/zh/model-studio/cosyvoice-tts-http-api>
- 端侧引擎：`docs/端侧语音引擎调研.md`
- UI 与动效：`docs/UI竞品与动效调研.md`；样张 （作者私有链接，未公开）

---

## 审查记录

### 第一轮对抗审查（2026-12-04，当时的审查方是 Codex）

结论：B0 不能原样开工。共 20 条：**接受 18，部分接受 2，反驳 0**。处理原则是用最小机制补漏洞：新增的只有一张表（RetiredResource）、一个值（Deadline）和一个单测 target；同时删掉的有两个全局字段、一个孤儿文件扫描、引擎能力声明和所有预留占位。

流程说明：此后作者决定本项目不再用 Codex，设计与代码审查改由全新的 Fable 5.2 会话负责。这一轮意见本身有效，已照常处理。

下表的「改动位置」按第 3 版的章节号；其中几处在第二轮又有调整，以正文和第二轮记录为准。

| # | 审查意见 | 结论 | 处理与理由 | 改动位置 |
|---|---|---|---|---|
| P0-1 | 编辑没有可恢复的提交状态；要先持久化替换操作，取消失败保留双方，旧预约确认消失后才回收旧文件；取消抛错后要重新查询 | 部分接受 | 目标全部接受。机制比建议的更小：不建带「阶段」字段的操作日志，而是用一条待回收记录，先指向新的一边、提交时在同一次保存里翻到旧的一边。任意时刻新旧两边的预约 id 和文件名都在库里，阶段由记录指向哪一边隐含。「抛错后重新查询」写成固定步骤 | 3.2、4.3 |
| P0-2 | 响铃保护不完整；「多的删」不安全；快照会过时 | 接受 | 全局规则：破坏性动作前重新查询、正在响不动；自动维护不碰即将要响的；自动清理只针对待回收里登记过的预约；未知预约保留并在设置页报告，由用户手动清理 | 4.1、4.5、9.10、A16、A21 |
| P0-3 | 把「当地时间已过」当成「已响过」会误归档 | 接受 | 「已响过」需要三条证据（曾成功预约、该时刻已过、系统已移除）；否则标「已过期」。删掉全局 lastTimeZoneID，是否重排只比较按当前时区算出的时刻与该闹钟自己的 scheduledFireDate，且只在该闹钟预约成功后更新。时区变化后钟面时间已过但原预约未响的，保留原预约并注明 | 3.1、3.4、4.5、4.6、A20 |
| P0-4 | 解析规则与测试表冲突（冒号、区间、unrecognized、「整」） | 接受 | 解析器改为「不改写句子」：只认出并吃掉时间片段，事项取原文。`19:30` 整体是片段；区间整段吃掉只用起点；unrecognized 时清空 schedule 和 task；补了「整」的用例 | 5.2、5.4 #31 #37 #44 #47 #48 |
| P0-5 | 时间边界语义未定义 | 接受 | 每周晚上 12 点星期集合后移一天；无时段 12 点一律中午；小时分钟越界、不存在的日期判不合法且不自动改正；无年份闰日取最近真实存在的；夏令时不存在取跳过后、重复取第一次。补 11 条解析用例和 6 条换算用例 | 5.2，5.4 #49–#59，5.5 |
| P0-6 | Intent 预算不完整；超时要取消并防迟到结果；合成全失败不能说已设好 | 接受 | 从发起方第一行起的总截止时间，覆盖排队、合成、转换、兜底、预约，末尾留出提交时间；三级兜底（目标声音 → 系统声音 → 默认铃声）；引擎纪律保证被取消后无持久化效果；回复与实际结果一致。不依赖 `LongRunningIntent` | 7.1、8.3 |
| P1-a | 重录母带要不可变新文件 + 内容摘要；引用规则覆盖三类文件 | 接受 | 母带每次新文件名、写后不改；renderKey 用内容 SHA-256；旧母带经待回收删除；三类文件的规矩列成表；删掉按时间扫描孤儿文件 | 3.1、3.5、7.5 |
| P1-b | 失败重试要用稳定业务 id | 接受 | `AlarmDraft.id` 由发起方生成一次；`save` 按 id 判断新建还是编辑 | 3.1、4.1、4.2、9.5 |
| P1-c | 关闭/归档状态的编辑只更新配置；所有启用路径统一校验 | 接受 | 关闭中的只改配置；新建、补排、开开关、重试都走 `ensureScheduled`，先校验文件存在和指纹 | 3.5、4.3、4.4 |
| P1-d | AppContainer 要能在后台无 Scene 冷启动；共用容器/服务/闸门；模型不跨 actor | 接受 | `AppContainer.shared` 不依赖界面；界面和 Intent 同一实例；交给引擎的是值类型快照 | 4.1、7.1 |
| P1-e | 路由要同时观察 pending 与 scenePhase，单一可重入消费函数 | 接受 | `consumePendingIfReady()`，两个观察都调它 | 8.2、V9 |
| P1-f | 识别流要能抛错；A6 与 V11 冲突 | 接受 | 改为 `AsyncThrowingStream`；A6 以 V11 通过为前提，V11 不过则 A6 记未通过并回评审二选一，不改写验收；识别走服务器时先告知「会发给 Apple」 | 5.1、5.3、A6、V11、2.2 |
| P1-g | 模板要分开两件事；原句不重复加前缀；删掉任意数字通用猜读；补用例 | 接受 | 6.2 从结构化时间生成；6.4 只做白名单转写，不加减时段词、不改 24 小时制、白名单外的数字不动。补了指定的 5 条及另外 3 条 | 6.2、6.4 |
| P1-h | 声音删除先选新默认；云端 voice id 创建即保存；删除失败留待删记录 | 接受 | Voice 增加 state（deploying / pendingDeletion）；拿到 voice_id 先落库再轮询；删默认声音前必须选新的；云端删除失败保持 pendingDeletion 重试 | 3.3、7.4、9.9 |
| P1-i | 日志字段白名单 | 接受 | 列出允许字段，其余一律不记 | 4.8 |
| P2-1 | 删掉「系统升级全量重排」和 V3 的 `.relative(.never)` 预案 | 接受 | 证据只有论坛个案，未复现。两处都删，连同 lastOSVersion 字段。V3 不过时回评审，不预设方案 | 3.4、4.5、V3、11.2 |
| P2-2 | V1 改为新建优先顺序并加四种场景 | 接受 | V1 重写；到上限、取消失败、保存失败用假 gateway 单测，正在响用真机 A21。为此新增 `AguClockTests` | 2.1、B1、V1 |
| P2-3 | 删 localModel/lanServer 占位、needsDownload、backgroundSafe/typicalLatency、App Group/控件预留变量、自定义云基础地址 | 部分接受 | 代码层面全删。保留两样非代码的东西：①「引擎是可插拔协议」这一设计（作者拍板决定第 4 条的原话），含义是协议本身开放、库里存字符串所以以后加引擎不用迁移，不写占位；②「将来新增的标识符必须走 xcconfig 变量」这条规矩，但不预先加变量。慢引擎的问题由截止时间通用解决 | 2.2、7.1、7.2、7.4 |
| P2-4 | 百炼音频字段定稿官方 `audio` | 接受 | 改为 `audio`；B5 开工时按当时官方 HTTP 文档逐字段核对 | 7.4、V12 |
| P2-5 | 北极星：云克隆/录音/Siri 是 M1 交付，延期须同步里程碑 | 接受 | 本设计三项都在 M1 内（B3、B4、B5）。写明任何一项延期必须先改 `NORTH_STAR.md` | 1.1、第 10 节开头 |

### 第一轮之后纳入的决定

| 来源 | 内容 | 落在哪 | 设计上的取舍 |
|---|---|---|---|
| 流程变更 | 审查方由 Codex 改为全新的 Fable 5.2 会话 | 文首、第 10 节、附录 A | 只改称呼 |
| UI 决定 | 温暖生活风；颜色 token 跟随系统；12 条动效 | 第 9 节、B1b–B3、A25、A26 | 首页主角改为那句话（调研原建议是时间最大，以作者的决定为准）。高亮不做「点击取消」，因为聆听时手指按着按钮点不了，改错在确认卡上做 |
| 新需求 | 右上角「＋」新建面板，分段切换闹钟 / 倒计时 | 9.3、9.6、A24 | 底部只留按住说的主按钮，手动入口统一到「＋」 |
| 新需求 | 倒计时 | F3、3.1、4.2、4.5、4.6、5.2 第 1 步、5.4、6.1、6.3、8.1–8.4、9.3、9.5、9.6、10.8、V14、V15 | 落成 `.fixed` 闹钟，零扩展；从保存那一刻开始计时；整分钟，1 分钟到 24 小时，不支持秒；不可编辑、不可暂停、不录原声；截止时间 10 秒，云端超过 5 秒先用系统声音；「N天后」算日期不算倒计时；Siri 上时长只能选常用档位；锁屏和灵动岛倒计时列为 B6 之后的可选项并写明代价 |

### 第二轮（Fable 独立审查，2026-12-04）

结论：B0 差 P0-1 到 P0-4；B1 须先改 P0-5 并修订 P1-10 到 P1-17。

共 39 条。其中 2 条已由协调者直接处理（P0-4 北极星补倒计时等；P2 规矩条「阿古闹钟」可作为产品名出现在公开配置）。其余 37 条：**接受 34，部分接受 3，反驳 0**。

处理原则：能删就删，能列入「不处理」就列。这一轮净删的东西比新增的多——删掉了 5 个字段、1 个协议、「已结束可重新启用」这条路径、失败后留 pending 记录的做法、倒计时结束后的记录、首页自己每秒刷新的视图。解析器只为「不加就会悄悄排错」的情况加规则，其余进了「不处理」清单。

| # | 审查意见 | 结论 | 处理与理由 | 改动位置 |
|---|---|---|---|---|
| P0-1 | #46「今天天气怎么样」里的「天天」被当成重复 | 接受 | 采纳实现者的做法：「天天」前一个字是今、明、后时不算重复。补 #92 正向用例 | 5.2 第 2 步、#46、#92 |
| P0-2 | `isValidDate` 对纽约 02:30 返回 false；`date(from:)` 得到 07:30 | 接受 | 年月日单独用 `isValidDate`，时分查范围；换算用 `nextDate(.nextTime, .first)`。写明两个不要用的 API 和原因。与实现一致 | 5.5 |
| P0-3 | 同一步内取最长匹配；每类只吃第一个；时段取紧贴钟点的 | 接受 | 写成四条通则里的两条，时段的优先顺序单独列出。补 #74 | 5.2 通则、第 4 步、#74 |
| P0-4 | 北极星与设计不同步 | 已由协调者处理 | `NORTH_STAR.md` 已补倒计时、右上角＋、界面与动效 | — |
| P0-5 | 自动换声空转、前台死循环 | 接受 | auto 模式的替换只试目标声音，结果与现状相同就放弃且不碰系统闹钟；对账请求合并，最多补跑一轮；写明不成环的理由；一轮内某引擎失败一次就不再试；单测「连续两轮零改动」 | 4.3、4.5、B1a 单测、不变量 10 |
| P1-1 | 开头套话会吃掉事项首字（加班→班、订票→票） | 接受 | 套话动词后面必须跟到名词（闹钟/提醒/倒计时）才剥；礼貌前缀「帮我/给我」不单独剥（否则「帮我妈买药」会坏）；剥完只剩套话残渣时置空。补 #75、#76、#78、#85 | 5.2 第 8 步 |
| P1-2 | 叫/喊/通知必须带「我」；只剥第一处；剥「再」「一次/一下」；「过」前可选「再」 | 接受 | 触发词重新定义；补 #77、#86 | 5.2 第 1、8 步 |
| P1-3 | 星期序列去掉阿拉伯数字；序列末字紧跟「点」归钟点 | 接受 | 补 #89 | 5.2 记号、第 2 步 |
| P1-4 | `每?W到(W\|单字)`；`(下下?\|这\|本)个?W`；这/下周末；下个月 N 号 | 接受 | 四样都加，因为不加都会悄悄排错（「这周末」会变成每周重复，「下个月3号」会落到本月）。这/下周末取那个周六并标黄。补 #79 到 #82 | 5.2 第 2、3 步 |
| P1-5 | 晚上 1 到 4 点跨到次日；夜里/半夜 6 到 11 点加 12；今晚 0 点；跨年用例 | 接受 | 小时换算改成一张表，「跨日」统一定义。补 #94 到 #96、B6、表四 | 5.2 第 6 步 |
| P1-6 | 无时段钟点四个候选；每周无时段的猜法；单独 W 是今天；半夜/夜里默认值；加两个时间上下文；00:30 说「明天」指哪天 | 接受 | 四个候选、每周规则、单独 W 规则、半夜夜里无默认值都写入；加表二（22:30）和表三（00:30）。深夜规则按「0 到 5 点说明天指今天这个日历日，标黄」写入，列为待作者确认第 1 条 | 5.2 第 3、6、7 步，5.4 表二表三，0.1 |
| P1-7 | schedule 为空时保留已识别的分量 | 接受 | 新增 `ParsedParts`，确认卡用它预填 | 5.2、5.3 |
| P1-8 | 记号之间容忍空白 | 接受 | 通则第 1 条；补 #83 | 5.2 通则 |
| P1-9 | 时长在前的说法；数字左边界 | 接受 | 加第四种触发形式；数字左边界写成通则第 4 条；「一百二十分钟后」「1.5小时后」列入不处理。补 #84、#85、#87、#88 | 5.2 通则、第 1 步、不处理 |
| P1-10 | 对账触发的替换要有固定截止；预约新的之前复查；验证 `.fixed(过去时刻)` | 接受 | 维护截止时间 30 秒；替换第 3 步复查（正在响或 30 秒内要响就放弃），手动编辑同样；所有预约前有「现在 + 5 秒」保护；V17 | 4.3、4.4、8.3、V17 |
| P1-11 | 每次预约用新 id；抛错后复查要比对排程 | 接受 | `ensureScheduled` 每次换新 id，旧 id 进待回收；gateway 增加 `matches` | 4.1、4.4、不变量 6 |
| P1-12 | 对账与批量换声按单个闹钟进出闸门 | 接受 | 写入闸门约定和对账伪代码 | 4.1、4.5 |
| P1-13 | 维护窗口保持 10 分钟；短倒计时不自动换声；删掉不会兑现的文案 | 接受 | 窗口改回 10 分钟；「稍后自动换」只在离响铃超过 10 分钟时说和显示，倒计时回复里不说 | 4.1、8.3、9.3 |
| P1-14 | 倒计时保存失败即删记录；Intent 非权限失败的善后；同 id 重试重置计时 | 接受 | 走得更彻底：**任何入口**的新建失败，只要不是没权限，都立刻删记录。这样 pending 只剩三种来源，Siri 不会事后补出闹钟，倒计时重试自然重新计时。列为待作者确认第 6 条 | 3.1、4.2、8.3、不变量 11 |
| P1-15 | ended 重新启用路径；正在响时删除要调 stop；星期集合为空校验；pending 但已有一致预约转 active | 部分接受 | 后三项接受。第一项反过来做：删掉「已结束可重新启用」，已结束只读（少一条状态转换路径，要再用就新建）。列为待作者确认第 5 条 | 1.2、3.2、3.5、4.1、4.5 |
| P1-16 | 铃声文件保护级别要设为 none | 接受 | Finalizer 第 7 步；A16 改为重启后先不解锁；V16 | 3.5、A16、V16 |
| P1-17 | B1 拆成 B1a 和 B1b | 接受 | B1a：服务层 + 最简界面 + 调试页，合并后即开始自用；B1b：正式界面和动效 | 第 10 节 |
| P1-18 | 颜色 token：onAccent、warn、onDanger、accentText 加深；缺 token 先加 token | 接受 | 新增 5 个 token；`accentText` 浅色改为 #A3481F；深色 `onAccent` 用深字；浅色主按钮白字 3.27:1 按大号粗体标准保留，列为待作者确认第 8 条 | 9.1 |
| P1-19 | 新建面板加改称呼/手写入口；默认日期跟随钟点；草稿 id | 接受 | 三项都写入 | 9.6 |
| P2-a | 问候 11:00 就「下午好」 | 部分接受 | 不加「中午好」（作者定的是三种问候），把分界从 11:00 移到 12:00。列为待确认第 3 条 | 9.1、B0 |
| P2-b | 「今天和明天，我会叫你」与列表不符 | 接受 | 第二行改为「下一个：…」。偏离了样张，列为待确认第 2 条 | 9.1、9.3 |
| P2-c | 首页同屏三个常驻动效 | 接受 | 有进行中的倒计时时主按钮不呼吸；倒计时卡不再自己刷新 | 9.2 |
| P2-d | 用 `Text(timerInterval:)` / `ProgressView(timerInterval:)` | 接受 | 倒计时卡改用系统自带的计时文本和进度，删掉每秒刷新的视图 | 9.2、9.3 |
| P2-e | 结束的倒计时即删或留 1 天 | 接受 | 即删。列为待确认第 4 条 | 3.1、3.5、4.5 |
| P2-f | firedAt、presetRaw、updatedAt、Voice.revision、CloningEngine 可删 | 接受 | 五样都删。firedAt 等于 scheduledFireDate；预置事项图标没有用到；语速不可调所以不需要 revision；克隆只有一家所以不抽协议 | 3.1、3.3、7.1 |
| P2-g | lastError 拆分 | 部分接受 | 不拆成两个字段，改成一个代码字段 `issueRaw`（三种取值），文案由界面翻译。同一时刻只会有一件事要告诉用户，一个字段够用 | 3.1、9.3 |
| P2-h | 「整」误吃（整个、整顿、整改） | 接受 | 「整」只在后面是触发词、「的」或句末时吃掉。「7点整开会」列入不处理。补 #93 | 5.2 第 4 步 |
| P2-i | 「12月3号」排到明年要标黄 | 接受 | 新增 `.dateGuessed`，没写年份却落到今年以外时置位。补 #91 | 5.2 第 5 步、5.3 |
| P2-j | 6.2 补边界行 | 接受 | 加了 14 行分界表 | 6.2 |
| P2-k | 5.1 引用 9.3 应为 9.4 | 接受 | 已改 | 5.1 |
| P2-l | 8.3「三组数」与表格行数不符 | 接受 | 改为「五种场景」（加了维护一行） | 8.3 |
| P2-m | AlarmKit tintColor 用命名色能否在系统进程解析 | 接受 | V18；不过时 tintColor 是唯一允许固定色值的地方 | 9.1、V18 |
| P2-n | 动态字体 | 接受 | 用系统文本样式，不写死高度；A25 加一步 | 9.1、A25 |
| P2-规矩 | 「阿古闹钟」作为产品名可出现在公开配置 | 已由协调者处理 | `CLAUDE.md` 已明确 | — |

**B0 实现者的自行判断，裁定：**

| 判断 | 裁定 |
|---|---|
| 「天天」前一字是今/明/后时不算重复 | 采纳 |
| 半夜/夜里没有钟点时按 noTime | 采纳 |
| 有时段、没钟点、没日期，且默认时间今天已过 → 顺延明天 | 采纳 |
| 每周重复没说时段：1 到 5 点下午，6 到 11 点上午 | 采纳 |
| 「帮我定个闹钟」判没听懂 | **不采纳**。改为出卡片（noTime）并展开时间选择：用户明说了要设闹钟，该给他一个能继续的界面 |
| `DraftSchedule` 兼任排程类型 | 采纳，文档里删掉 `ScheduleSpec` 这个名字 |
| span 按预处理后的字符串算 | 采纳，并写明预处理只能逐字替换、不增删字符，所以等于原句下标 |
| `isValidDate` 只验年月日，时分另查范围 | 采纳 |

### B0 代码审查提出的规格缺口（Fable，2026-12-04）

审查方对 B0 的实现跑了约 480 条自造口语和 18 万条随机组合，把「实现没错、但规格没说清」的地方列了出来，和第二轮设计审查的 P1-1 到 P1-9 有大量重叠，合并处理。

共 17 组：**接受 14，部分接受 3，反驳 0**。裁定的尺子只有一把：不加规则就会**悄悄排错**的，加；只是认不出、会落到卡片的，进「不处理」。

| # | 缺口 | 结论 | 处理与理由 | 改动位置与用例 |
|---|---|---|---|---|
| 1 | 夜间小时：晚上/今晚 1 到 5 点应为次日凌晨；半夜/夜里 6 到 11 点加 12；补时段词；单字「早」「晚」 | 部分接受 | 晚上取 **1 到 4 点**跨日，5 点仍按下午 5 点（「晚上5点吃饭」是 17:00；要凌晨 5 点的人会说「凌晨」「早上」），已列入不处理。其余全接受：半夜一组 6 到 11 点加 12；新增深夜、午夜、夜晚、晚间；单字「早」「晚」只在紧贴钟点时算 | 5.2 记号、第 6 步；#94–#96、#99–#102、B6 |
| 2 | 00:30 说「明早7点」得到后天，漏响一天 | 接受 | 深夜规则：0 到 5 点之间「明天、明早、明晚」指今天这个日历日，标黄。待作者确认，先按此默认 | 5.2 第 3 步；表三 C1–C7；0.1 第 1 条 |
| 3 | 「帮我定个闹钟 / 设个闹钟 / 来个闹钟」应出卡片 | 接受 | 没听懂的判定改为：没有时间片段、没有触发词、也没有「闹钟 / 提醒 / 倒计时」字样 | 5.2 第 9 步；#90、#105、#106 |
| 4 | 时长在前的倒计时说法 | 接受 | 第四种触发形式 `时长 + 的? + (倒计时\|计时)`；套话残渣置空 | 5.2 第 1、8 步；#84、#85、#107–#109 |
| 5 | 省略「分」时，「7点一起吃饭」被认成 19:01 | 接受 | 省略「分」时分钟只接受两位阿拉伯数字、「零X」、不小于十的中文数 | 5.2 第 4 步；#110–#114 |
| 6 | 区间的各种说法；「每天」不能覆盖更窄的集合 | 接受 | 重复规则按固定顺序试，区间最前、每天垫底；命中后吃掉多余的「每天」「天天」；区间允许 `每个?` 前缀、第二个「周」可省 | 5.2 第 2 步；#79、#115–#118 |
| 7 | 「每周一3点开会」：星期位后面的数字归谁 | 接受 | 两个方案里选更简单的：星期字不认阿拉伯数字 | 5.2 记号；#98 |
| 8 | 「每周一周三周五」分隔词可省；每晚、每早、每日 | 接受 | 并列的分隔词可省；序列和并列取更长的；每晚、每早带出时段 | 5.2 第 2 步；#119–#122 |
| 9 | 「12月4号8点」「这周五8点」（说的是今天）应取最早将来 | 接受 | 判断依据改为「解析出的日期恰好是今天」，不看用户怎么说的 | 5.2 第 6 步；#123、#124 |
| 10 | 小数时长不能得到 300 分钟；超大数字防溢出 | 部分接受 | 不支持小数换算（不值得为它加一套读法），但保证不排错：小数、带百千的中文数、超过 4 位的数字串，整段按时长吃掉，结果是超出范围，卡片切到倒计时样式让用户选 | 5.2 第 1 步；#87、#88、#125、#126 |
| 11 | 「今晚上 / 明早上」「下个周五」；连接残字；套话动词和触发词补充；句尾触发词；剥离循环到不变 | 接受 | 复合词后可多一个「上」；通则第 5 条处理「的 / 的时候 / 左右 / 请在」；套话动词加设置、设定、添加、新建；触发词加叫醒；触发词不论位置只剥第一处；首尾清理做到不变为止 | 5.2 通则、第 3、8 步；#80、#103、#104、#127–#133 |
| 12 | 事项从原始字符取 | 接受 | 转半角只用于匹配，事项取转换前的字符 | 5.2 总原则；#140 |
| 13 | 日期取最左；「3号线」「一日游」；下月、每个月、一周后、这/下周末 | 部分接受 | 最左已由通则保证；单独 `N号` 加右边界；「下月」「一周后」「这/下周末」支持（不支持会悄悄排错）；**每月重复不支持**，「每个月1号」排成一次性并标黄，列入不处理 | 5.2 第 3、5 步；#81、#82、#134–#138 |
| 14 | 年份溢出、两位数年份 | 接受 | 年份只认四位阿拉伯数字，其余判不合法 | 5.2 第 5 步；#139 |
| 15 | 解析器内部自建公历，只注入 now 和时区 | 接受 | `ParseContext` 去掉 calendar | 5.2 |
| 16 | 超过约 100 字直接判没听懂 | 接受 | 预处理第三件事 | 5.2 第 0 步；#141 |
| 17 | 语音识别权限文案 | 接受 | 保持「手机支持时在本地识别，否则会发给 Apple 识别」 | 2.2 |

另：`CommonTimerDuration` 从 AguCore 删除，Siri 用的时长枚举到 B4 在 App 里建（2.1、8.1）。已接受的实现偏离见上一节末尾的裁定表，均已写进 5.2 并有用例（半夜/夜里无钟点 #97；默认时间已过顺延 B5；每周无时段 #89、#98；`isValidDate` 只验年月日见 5.5）。


### 第三轮：B1a 服务层（Fable 独立审查，2026-12-05）

审查范围：第 3、4 节，7.1 到 7.3，第 10 节 B1a。结论：没有 P0，把 7 条 P1 写进文档即可开工。

共 23 条：P1 7 条、可删 7 项、P2 9 条。**接受 21，部分接受 1，因删除而不再适用 1，反驳 0。**

这一轮之后，第二轮记录里有三处被取代，以本节和正文为准：P1-11 的 `matches` 复查（已删，预约抛错一律当失败）；P0-5 里「一轮内某引擎失败一次就不再试」（已删，B5 再议）；第一轮 P1-a 的「renderKey 用内容 SHA-256」（改为明文记母带文件名）。

**P1（全部接受）：**

| # | 审查意见 | 处理 | 改动位置 |
|---|---|---|---|
| P1-1 | 换新 id 时没同步写 pending，补排失败后仍是 active，过点会被误判「已响过」；打开开关失败要回滚；pending 补第四种来源并在列表可见 | `ensureScheduled` 第 2 步在同一次保存里写 pending，只有第 5 步写回 active；打开开关遇非权限失败把 isEnabled 改回 false 再抛错；3.1 补「补排没成功」这一来源和 `notScheduled` 标记；对应单测 | 3.1、4.4、4.5、9.3、B1a 单测 |
| P1-2 | 超过 end 就放弃等待，会在删了记录和文件之后预约才落地，产生幽灵闹钟 | `end` 只决定要不要发起预约；一旦调用了预约接口就等它返回，期间不出闸门；闸门里的操作跑在不随调用方取消的任务里 | 4.1、4.3、4.4、8.3、不变量 6 |
| P1-3 | 取消不能依赖 `stopSpeaking` 送来结束 buffer；等合成不能用会等子任务结束的结构 | 取消时直接让 continuation 抛 `CancellationError`（加锁只 resume 一次）；等合成用非结构化任务和定时器赛跑，不等被取消的任务结束；单测用「永不返回且不响应取消」的假引擎 | 7.1、7.3、8.3、B1a 单测 |
| P1-4 | 「现在 + 5 秒」的检查要放到预约紧前 | 第 0 步保留一次，第 4 步预约紧前再查一次，不通过就抛 pastTime | 4.3、4.4 |
| P1-5 | renderKey 用 `Hasher` 会每次冷启动全量重排；`VoiceCatalog.sync` 要保住 id | renderKey 改存明文；同步按 engineVoiceRef 匹配、保留 id、只标 unavailable 不删行；两条单测 | 3.1、3.3、B1a 单测 |
| P1-6 | once 结束后记录还引用着铃声文件，待回收永远删不掉它，文件泄漏 | 结束的同一次保存里清空 soundFileName、renderKey、systemAlarmID；`processRetired` 遇到仍被引用的文件时保留本行 | 3.2、3.5、4.5 |
| P1-7 | 前台保存遇到还没问过权限的情况；后台 Intent 的 notDetermined；B1a 要有申请入口 | 界面发起的保存先在闸门外、截止时间起算前申请权限；Intent 后台按没权限处理；B1a 最简界面和调试页加「申请闹钟权限」入口 | 4.2、4.7、B1a |

**可删（全部接受，没有反驳的证据）：**

| 删什么 | 用什么代替 | 改动位置 |
|---|---|---|
| `rerenderFollowers()` 和 `RerenderReport` | 改完默认声音或称呼后调一次 `requestReconcile()`，对账发现 renderKey 对不上就逐个替换 | 4.1、4.5、9.9、9.10、B3 |
| 4.2 第 6 步（保存后立刻对账换声） | 等下一次对账 | 4.2、4.5 |
| `matches()`、「抛错但相符当成功」、「pending 相符转 active」 | 预约抛错一律失败；pending 一律重新预约，旧 id 进待回收 | 4.1、4.3、4.4、4.5 |
| 8.3「倒计时 1 分钟」一行 | 和其他倒计时用同一组时间 | 8.3 |
| 「一轮内引擎失败一次就不再用」 | 删掉。B1a 只有系统声音，这条规则反而有害。B5 再议，且不包含系统声音兜底 | 4.5、B5 |
| `availability()`、`EngineAvailability`、`SynthesisRequest.params`（连同 `Voice.paramsJSON`） | B5 接百炼时再加 | 3.3、7.1、7.4、B5 |
| `AlarmItem.originRaw` | 新建时记一条 AppLog | 3.1、4.1 |

**P2：**

| # | 审查意见 | 结论 | 处理 | 改动位置 |
|---|---|---|---|---|
| ① | 先保存新文件名再合成（先登记再落盘） | 接受 | 并入 `ensureScheduled` 第 2 步 | 4.4 |
| ③ | 若保留 `matches`：计时起点截整秒、容差 1 秒 | 不再适用 | `matches` 已删 | — |
| ④ | `processRetired` 开头「未授权则跳过」；验证被拒时列表的行为 | 接受 | 第 0 步；V19 | 3.2、V19 |
| ⑤ | 关开关用 `userInitiated: true` | 接受 | 用户关掉正在响的闹钟就是要它停 | 4.4 |
| ⑥ | 10 分钟窗口只管换声；时区纠正只受 30 秒复查约束；「几分钟内要响」按系统里那条预约算 | 接受 | 维护窗口的定义和对账伪代码都改了 | 4.1、4.5、4.6 |
| ⑦ | 同 id 同配置的保存要幂等 | 接受 | 直接返回现有摘要 | 4.1、B1a 单测 |
| ⑧ | 服务自持 ModelContext、关自动保存、改模型到保存之间无 await；保存失败可注入；建库失败禁止删库重建 | 部分接受 | 后四项全接受。上下文仍用 `mainContext`（关掉自动保存），不另建：界面按规矩只读模型、只编辑草稿，没有别人会往这个上下文里写；另建一个上下文反而要处理两个上下文之间列表不刷新的问题 | 4.1、B1a |
| ⑨ | 30 天从 scheduledFireDate 起算；关着且已过期的 once 也归档；keepsOldTime 的清除点；双重故障写进已知限制 | 接受 | 四项都写入 | 3.5、4.3、4.5 |
| ⑩ | B5、B3 的提醒（维护合成移出闸门、录音改复制）记在对应批次 | 接受 | 记在 B3 和 B5 的小节里 | 4.2、7.5、B3、B5 |


### B0 复审第二轮补的规格（Fable，2026-12-05）

上一轮的问题已全部修掉。这一轮剩 1 条 P0、3 条 P1，其中 3 条要补规格（P1-1「parts 保留重复规则」是实现问题，由实现者改）。另有 3 条 P2 请设计裁定。**6 条全部接受。**

| # | 问题 | 处理 | 改动位置与用例 |
|---|---|---|---|
| P0-1 | 「晚一点提醒我吃药」「早一点叫我起床」被排成凌晨 1 点，且没有任何标记 | 单字时段「早 / 晚」后面是不带分钟的中文「一点」时，时段不成立，「一点」也不算钟点；带分钟的照常算 | 5.2 记号；#142–#146 |
| P1-2 | 深夜规则和「日期恰好是今天取最早将来」冲突：00:30 说「明天1点吃饭」得到一小时后；03:00 说「明天凌晨2点」报过期 | 深夜规则换来的日期按「说了别的日子」猜上午下午；换算后已过点的退回日历上的明天，不报过期 | 5.2 第 3、6 步；C8–C11 |
| P1-3 | 「帮我设一个明早7点起床的闹钟」的事项成了「帮我设一个起床」 | 结尾剥掉「的闹钟 / 的提醒 / 的倒计时」时，开头的套话一并剥掉，且在剥触发词之前做 | 5.2 第 8 步；#147–#149 |
| P2 | 「最晚9点」的「晚」 | 单字时段前一个字是「最」时不算 | 5.2 记号；#150 |
| P2 | 「现在8点」的「在」被当连接残字吃掉，剩一个「现」 | 「在」前面是「现」时不吃；「现在」留在事项里，列入不处理 | 5.2 通则 5、不处理 |
| P2 | 「每周135」要不要支持 | 先不加。列为 B2 真机验证点 V20：看识别器实际给出的是汉字还是数字，常给数字再加规则 | V20、B2 |

B0 第三轮复审（2026-12-05）只剩一条，已接受：

| 问题 | 处理 | 改动位置与用例 |
|---|---|---|
| 「首尾成对的套话」照字面会吃掉事项首字（「明天8点加班的闹钟」→「班」） | 开头的套话只有在原句里紧挨在一个时间片段前面时才剥。顺带：「早 / 晚 + 一点」的例外不适用于「夜晚」「傍晚」 | 5.2 记号、第 8 步；#151–#154 |


### 第 6 版增补（作者2026-12-05 的决定，尚未审查）

背景：B1a 已合入（git 6b1565e），真机 A2 通过。作者看到后最在意两件事：用自己的声音、按住说话。

| 决定 | 设计上怎么落 | 位置 |
|---|---|---|
| 批次顺序改为：声音 → 按住说话 → B 风格界面 → Siri → 云端克隆 | 新的批次表；原 B3 拆成 B3'a（四个端侧预设）和 B3'b（「我的声音」和原声）；B2 提前到 B1b 之前，先用系统样式，只带两条和功能分不开的动效；其余动效都归到 B1b | 第 10 节 |
| M1 内置 5 个预设声音：御姐、萝莉、青年、中年（端侧离线）和「我的声音」 | 新增 `KokoroVoiceEngine`（sherpa-onnx + Kokoro v1.1-zh int8）和 `ModelSlot`；四个预设由 `VoiceCatalog` 按名字登记；「我的声音」的数据形态与引擎无关，引擎等克隆对比结果 | 3.3、7.2、7.6、7.7、9.9 |
| 只为这 5 个声音设计，不做通用模型管理 | 模型打进 App 包（编译前脚本下载，不进 git），不做运行时下载；说话人编号只写在一处；只有一个「我的声音」槽位 | 1.2、2.1、2.2、7.6 |

这一版里我自己做的取舍，请审查时重点看：

1. **模型打进包，而不是首次使用时下载。** 这改了之前「首次运行下载」的说法，已列为待作者确认第 9 条。理由和代价写在 7.6。
2. **预设按显示名匹配，而不是按说话人编号。** 为的是换音色时用户的选择不失效、旧铃声能自动重合成。
3. **不为 Kokoro 另设截止时间**，沿用 8.3；用「预热」而不是加长时限来应付冷加载。
4. **失败兜底不加新路径**：端侧引擎失败一律落到系统声音，不做「克隆失败先用预设顶一下」这类中间档。
5. **「闸门外合成」只给慢引擎用**（端侧克隆、云端），Kokoro 仍在闸门内。这套做法在第 5 版里是 B5 的待定事项，如果「我的声音」走端侧，它会提前到 B3'b。
6. **原「支线 L」取消**，不再建独立的实验工程。


### 第 6 版增补审查（Fable 独立审查，2026-12-05）

结论：B3'a 可以开工，前提是改掉 2 条 P0，并按 P1 把范围收窄。

共 16 条（P0 2、P1 6、P2 8）：**全部接受，反驳 0**。P1-6 的对比结果随后给出，已按结果写成定论（8 个文件）。

这一轮否定了我在第 6 版里的三个取舍，以本节和正文为准：「预热」（删，等实测数字）；独立的 `ModelSlot` 和「用户优先、叫停维护」（删，等真有第二个端侧模型再设计）；`optional: true` 的工程写法（实测不成立）。

| # | 审查意见 | 处理 | 改动位置 |
|---|---|---|---|
| P0-1 | `optional: true` 加 `type: folder` 实测不成立，目录不存在时拷贝资源失败 | 提交占位文件 `App/ModelAssets/.gitkeep`；`.gitignore` 改成忽略目录内容但放行占位文件（协调者改）；`project.yml` 去掉 optional；预设可用与否在运行时按具体文件判断 | 2.1、2.2、7.6 |
| P0-2 | 点完保存立刻锁屏，App 被挂起，回前台时已过截止时间，新建被当失败删掉，闹钟悄悄没设上 | 界面发起的闸门操作外面包 `beginBackgroundTask` / `endBackgroundTask`；加不变量 20；加验收 A31 | 4.1、附录 A、A31、B3'a |
| P1-1 | 「用户优先、叫停维护」「槽里换模型」现在用不上；不要独立的 ModelSlot 类型 | 全删，连同对应单测。模型管理是 `KokoroVoiceEngine` 的内部状态。两个端侧模型怎么共处，等 B3'b 确定走端侧再设计 | 7.6、7.7、B3'a、B3'b |
| P1-2 | 并发模型要写死 | 一条专用串行 `DispatchQueue` 独占模型句柄，加载、生成、释放都在上面；`synthesize` 照 `SystemVoiceEngine` 的写法（continuation 加锁，取消立刻抛错）；排到队头先查取消；不用 actor | 7.6 |
| P1-3 | 句柄为空、采样数为 0 要算失败；预设可用的定义；怪文本压测；崩溃哨兵 | 前两条写进合成步骤和不变量；可用 = 必需文件逐个存在；压测由协调者在 Mac 上做，并入 V25；哨兵只在压测发现崩溃输入时才加 | 7.6、V25、不变量 19 |
| P1-4 | sherpa-onnx 和 onnxruntime 的二进制从 GitHub 下，约 55MB、实测 55KB/s | 开工前单独解析依赖并指到 git 忽略的固定目录；退路是断点续传后本地引用；写进 B3'a「作者要做的」和 README 要求 | 2.2、B3'a、0 节 |
| P1-5 | 缺四样：改默认声音的入口、试听的入口、调试指标怎么拿、成功合成的日志 | `AlarmService.setDefaultVoice(id:)`（进闸门、保存、对账）；`AlarmService.preview(voiceID:text:)`（闸门外、赛跑、固定时限、产物在临时目录）；调试指标由 `AppContainer` 持有具体引擎类型提供，不进协议；成功也记带毫秒的日志 | 4.1、7.1、7.6、B3'a |
| P1-6 | 2.0.3 里 `dataDir` 已废弃、示例不传 `dictDir`，可能只需打包 5 个文件 | **已定论**：对比结果一致，不带 `dict/` 和 `espeak-ng-data/`。另外发现不传规则文件时阿拉伯数字会被吞，所以把三个 fst 一起带上。最终 8 个文件、约 176MB。脚本逐文件下载、校验 SHA-256、地址钉住具体 revision | 7.6 |
| P2 | 删进度回调里的「停」标志 | 删。取消后已开始的生成跑完即弃 | 7.6 |
| P2 | 删预热 | 删。等 V22 的数字，B2 开工前再定 | 7.6、B2、V22 |
| P2 | 空闲释放改为三个时机 | 进后台且队列空闲、内存警告、调试页手动 | 7.6 |
| P2 | `VoiceCatalog` 三处 | 不写死只处理系统声音；所有引擎的声音同一次闸门内登记完再定默认；模型缺失时引擎返回空、沿用 unavailable 规则。作者手机上已有的默认不迁移 | 3.3 |
| P2 | 按显示名匹配要注明改名须迁移 | 已加 | 3.3 |
| P2 | V22 放宽内存线并写明测法；V21 补两项；V25 先用自带规则文件 | V22：1GB、线程数 1 和 2 各测、看物理内存峰值、不挂调试器。V21：模拟器单测仍能链接全绿、缺一个模型文件不崩。V25：先用模型包自带的三个规则文件 | 11.1 |
| P2 | 清理和第 6 版矛盾的旧话 | 第 0 节第 3 条、2.3 里 TTSLab 的算账、7.1 末段和 kindRaw 注释、2.2「首次使用时下载」的说法、附录 A 第 18、19 条的顺序 | 各处 |
| — | `.gitignore` | 由协调者修改，本文只写规则 | 2.2 |


### B3'b 定稿：「我的声音」走端侧 ZipVoice（2026-12-05，审查前的版本）

> 这一节是审查前定的。其中三处已被下一节的审查结果取代，以正文 7.7 为准：共用队列改名 `LocalModelQueue`；样本时长改为 4 到 8 秒、固定句 15 到 20 个字；`DigitFallback` 扩成 `ZipVoiceTextFallback`。

依据：协调者在 Mac 上的实测（7.7 开头）。MOSS-TTS-Nano 未测、不走；云端方案留在 B5。

| 要定的事 | 定成什么 | 理由 |
|---|---|---|
| 引擎 | `ZipVoiceEngine`，kindRaw `localClone`，和 Kokoro 共用 sherpa-onnx | 实测 4 句全对、Mac 上每句约 1 秒；不多引依赖 |
| 文字稿从哪来 | 屏幕上的固定文字，用户照着念 | 比「录完再识别、让用户确认」少一步，不依赖离线识别 |
| 两个模型怎么共处 | `LocalTTSRuntime`：一条共用串行队列，换模型先释放；没有优先级、不抢占 | 两个都是几秒的活，排队即可。第 6 版审查删掉的 ModelSlot 当时说「等真有两个模型再设计」，现在按最小的样子补上 |
| 对账的维护合成 | 留在闸门内 | 估计手机上每句 2 到 5 秒，不值得为它做闸门外合成。V27 超过 8 秒再回评审 |
| 时限与兜底 | 沿用 8.3 和 4.4，不新增 | 同上 |
| 样本格式 | 24kHz 单声道 16-bit WAV，5 到 12 秒，约 8 秒为宜 | 模型原生采样率；实测用的参考是 7.5 秒 |
| 模型打包 | 5 个文件约 190MB，`App/ModelAssets/zipvoice/`，同一个下载脚本。不需要 espeak 数据。和 Kokoro 走同一种分发办法：默认打进包；V24 量出重装太慢，两组一起改成拷进容器 | 只维护一条路；让实测数字决定，而不是现在猜 |
| 下载源 | 只有 GitHub Releases，脚本要断点续传、可填代理、可跳过；已有文件直接放进目录即可 | 国内约 30KB/s 且会断 |

文件清单、SHA-256、下载地址和「不需要 espeak 数据」已由协调者确认并写入 7.7。

补充（同日）：实测 ZipVoice 会把阿拉伯数字整段吞掉，且没有规则文件可用。处理：`ZipVoiceEngine` 在生成前用 AguCore 的 `DigitFallback` 把残留的阿拉伯数字全部转成汉字（规则和测试表见 7.7）。没有选「这一句改用系统声音」，因为那样用户选了「我的声音」却会在某些句子上突然换人。这一步只给 ZipVoice 用，不动 `SpokenTextNormalizer` 的白名单。


### B3'b 设计审查（Fable 独立审查，2026-12-05）

结论：可以开工，前提是 P0-1 和 P1-1 到 P1-6 写进规格，P1-7、P1-8 并入 B3'b 的第一件事和单测。

**全部接受，反驳 0。** 其中两处用协调者在 Mac 上的实测定了具体做法。

| # | 审查意见 | 处理 | 位置 |
|---|---|---|---|
| P0-1 | 字母也会被整段吞掉（实测「Tony该做PPT了」只剩「该做了」）；词典是纯中文，`data_dir` 自 2.0.0 被忽略 | 采用方案 (a)：`DigitFallback` 扩成 `ZipVoiceTextFallback`，全角先折半角，字母逐个转成中文读音，%、℃ 等给确定读法，其余不认识的字符去掉；整句没有可念的字则直接失败，不显示「稍后自动换」，记 `voiceCannotSpeak`。单测断言改成「交给生成接口的文本只含词典认识的字符」。A29 加带字母的试听 | 7.7、3.1、A29 |
| P1-1 | 样本要带版本，固定句改了旧样本就对不上 | 文件名 `v1-<uuid>.wav`，代码里版本对应固定句；认不出版本标 unavailable 并提示重录；不变量「固定句改动必须换版本号」 | 7.7、不变量 21 |
| P1-2 | 候选样本不该先落盘 | 候选放 `tmp/agu/`；引擎加按样本地址合成；服务加 `previewCandidate`（闸门外、15 秒）；点「用这个声音」才保存 | 7.7、4.1、9.9 |
| P1-3 | 同意的第二道检查放错了地方 | 放在服务造请求处：`makeRequest(voice)`，克隆类没有 consentAt 抛错，写死这一种 | 4.1、7.7 |
| P1-4 | 保存和删除要有明确的入口和顺序 | `saveMyVoice` / `deleteMyVoice`（进闸门、包后台任务）；保存：写新文件、同一次保存改行、删旧文件；删除：先保存（删行、所有未结束的闹钟含关着的回到跟随默认、仍是默认则抛错）再删文件；启动时闸门内清无主样本 | 7.7、4.1 |
| P1-5 | 样本目录的备份和保护；临时录音的清理 | `VoiceSamples/` 不进备份、保护级别保持系统默认（不要最严的那档）；录完或取消立刻删原始录音。**`Recordings/` 我的裁定：同样不进备份**，理由是它和样本一样是人声原件，两者一致更好解释；代价是恢复备份后原声闹钟要重录，已列为待作者确认第 15 条 | 7.7 |
| P1-6 | 麦克风权限和打断 | 进录音步之前查权限，没问过先请求再显示按钮，被拒给说明和去设置；录音被打断作废 | 7.7、9.9 |
| P1-7 | V27 要有决定「挪不挪出闸门」的线；倒计时场景；对账排序；V24 现在就能量 | V27 加两条线（冷加载含换模型加首句不超过 10 秒；对账单个闹钟占闸门不超过 5 秒），超线即挪出闸门；真机加「默认是我的声音、连设倒计时」；对账第 2 步按引擎种类分组；V24 改为按 400MB 量，放在 B3'b 第一件事 | 4.5、V24、V27、B3'b |
| P1-8 | 文本兜底的规格不够细 | 补模板句用例（吃2片药、跑5公里）；单独的 2 加常见量词写「两」；写明规则的先后；10、110、1010、1000、2000、0 的读法；3.5.1、1,000、50%、3-5个 的确定结果；全角折半角；注明不能直接用只支持 0 到 99 的现成转换；性质测试；注明不要把 Kokoro 的规则文件传给 ZipVoice | 7.7 |
| P2 | 分句；`numSteps` | 注明分句行为并在 V27 确认；Swift 包装层默认是 5，显式传 4 | 7.7、V27 |
| P2 | 「不是静音」要给数；样本处理别套 `AudioFinalizer` | 峰值低于 -30 dBFS 判失败；样本处理用单独的函数，并写明原因 | 7.7 |
| P2 | 候选回放别用 `PreviewPlayer` | 写明它会删文件，回放用不删文件的方式 | 7.7 |
| P2 | 共用队列的搬家清单与命名；空闲的定义；换模型先置空；内存不上涨；`builtinKinds` | 改名 `LocalModelQueue`，避开已有的 `KokoroRuntime`；列出搬什么、留什么；空闲按两引擎合计；换模型先置空旧句柄；来回切 5 次内存不上涨并入 V27；`builtinKinds` 不加 `localClone` | 7.7、V27 |
| P2 | 许可署名页；README；给作者的提醒 | App 里加「开源许可与致谢」页，写明 MIT 只管代码、带权重的 App 不能售卖（B7 之前只在这一页告知，README 于 B7 建立时写入）；第 11 条补上带货和广告账号的灰色地带 | 7.7、0.1、不变量 21 |
| P2 | V23 补 ZipVoice | 已补，并加上「锁屏状态下能不能读到样本」 | V23 |
| P2 | 样本时长（协调者实测 3.9 秒对 7.5 秒） | 时长改为 4 到 8 秒，固定句 15 到 20 个字。像不像请作者听对比样本，列为待确认第 12 条 | 7.7、0.1 |
| P2 | 文档过期处、A29 与作者的清单 | 0.1、9.9、风险、不变量里的旧说法已清；A29 加了字母试听、退出不留东西、重录后换声；作者的清单加了听对比样本、连设倒计时、带英文的闹钟、重录 | 各处 |
| 过度设计 | `fetch-models.sh` 的 ZipVoice 组 | 这一批只做「校验，已有则过；缺了打印两个地址并跳过」。自动下载等 M3 | 7.7 |
| 过度设计 | 每个闹钟的原声 | 拆成单独的 B3'c | 第 10 节 |


### B3'b 代码审查（Fable，2026-12-06）

结论：通过，没有分歧问题。实现中有 7 处和设计不同或设计没写到的，已同步回正文；不需要再审。

| 项 | 实现的做法 | 位置 |
|---|---|---|
| 样本时长下限和固定句 | 下限从 4 秒放到 3 秒，短了提示「念得太快或没念完，请稍慢一点念完整句」；固定句定为「今天天气真不错，吃完早饭我想到楼下的公园里走走。」（22 字，全在词典单字键里，约 4.5 到 6.5 秒），版本 v1 | 0.1 第 12 条、7.7、9.9 |
| 试听候选的同意检查 | `previewCandidate` 多一个必填参数 `consentAt`，作为候选阶段的第二道同意检查 | 4.1、7.7 |
| 文本兜底新增两种读法 | 零下：`-3℃` → 零下三摄氏度；时间：`3:30` → 三点三十 | 7.7（以代码和测试为准） |
| 输出音量 | ZipVoice 输出的峰值超过 1 时，整体缩到 -1 dBFS 再交出 | 7.7（以代码为准） |
| 保存进行中离开页面 | 不删候选，让保存做完 | 7.7 |
| 包里没有克隆模型 | 不显示录音入口 | 9.9 |
| 许可页 | 补了 Vocos（MIT）。README 挪到 B7 收尾，B7 之前只在 App 的许可页告知 | 7.7、不变量 21 |

遗留记账（不阻塞合入）：

- `-5度` 这种不带 ℃ 的写法不读「零下」。
- 全角冒号的时间（`3：30`）读法未确认。
- 按住录音的手势被系统取消时的表现，待真机验证。


### B2 设计审查（Fable 独立审查，2026-12-06）

结论：不能原样开工。1 条 P0、7 条 P1、若干 P2。**全部接受，反驳 0。**

| # | 审查意见 | 处理 | 位置 |
|---|---|---|---|
| P0-1 | 按住结束不能依赖 SwiftUI 的 `onEnded`，被系统打断时会出现松手了还在录 | 用 `UIGestureRecognizerRepresentable` 包 `UILongPressGestureRecognizer(minimumPressDuration: 0)`；`.ended` 按位移判确认或取消，`.cancelled`、`.failed` 一律取消；离开前台、音频打断、引擎配置变化即取消；按住硬上限 30 秒；聆听层不拦触摸；主按钮全程同一视图、放底部安全区、不进列表；配单测 | 5.1、9.4、B2 |
| P1-1 | 首次按下时权限未定 | 只申请不聆听，完了提示再按一次；被拒或受限走去设置；麦克风复用 `MicAccess`；语音识别授权用 continuation 包；不可用时按原因给具体指引 | 5.1 |
| P1-2 | 强制端侧 | 恒设 `requiresOnDeviceRecognition = true`；不支持端侧时不聆听并说明；删掉联网首次说明、已读标记、「无网络」错误；Info.plist 文案改为只在本地识别；V11 补测法。5.1 的核实结论更新为 Mac 上的一手实测，手机以 V11 为准 | 5.1、2.2、A6、V11 |
| P1-3 | 松手后的判定 | 自己取消引起的 301 吞掉；1110 和去空白标点后为空都算没听清；松手前有过非空中间结果就用它出卡片，不管之后是错误还是空结果；上一轮收尾前主按钮不可按；等待时显示「正在识别…」 | 5.1 |
| P1-4 | 音频链路要写死顺序 | 启动：设类别、激活、新建引擎、校验输入格式、装 tap、启动；结束：拆 tap、停引擎、endAudio、取消激活；「可以说了」的震动和文案等引擎真跑起来才给；允许录音期间震动；不加蓝牙免提；聆听前停掉试听 | 5.1 |
| P1-5 | 确认卡的状态规则 | 日期跟不跟钟点走看是否明说；`.invalidDateTime` 要亲手选过才解禁；主按钮判定是一个纯函数并与服务的校验一致；红盖黄、改过去标注；`.pastTime` 预填不塞进日期选择器；没有权限时卡片关掉；倒计时的响铃时刻随时间刷新；保存沿用后台任务包装 | 5.3 |
| P1-6 | B2 要有单测清单 | 状态机、手势映射、卡片状态映射、主按钮判定与服务校验一致 | B2 |
| P1-7 | 真机上端侧模型的数字还没有 | 不在按下时加载；真机冷加载加首句超过 5 秒则在松手出卡片时预加载；A23 写明冷启动允许先用系统声音 | 5.1、B2、A23 |
| P2 | 删 `contextualStrings` | 删 | 5.1 |
| P2 | B2 只显示纯文字，实时高亮挪到 B1b | 照办 | 5.1、9.4 |
| P2 | 协议补音量输出，B2 只做音量条 | `SpeechEvent.level`；波形到 B1b | 5.1、9.4 |
| P2 | 自动听模式 B2 不做 | 挪到 B4 | 5.1、9.4 |
| P2 | 确认卡 B2 复用 `AlarmFormView` | 照办；专用版式、试听、改称呼留 B1b | 5.3、9.5 |
| P2 | 「每周135」会悄悄排成明天的一次性，现在就定规则 | 两个建议合起来用：序列写法里认阿拉伯数字 1 到 7，末位紧跟「点」或冒号时还给钟点；还完之后星期里仍有阿拉伯数字就置 `.dateGuessed`。补 #155 到 #158 | 5.2、5.4 |
| P2 | 真机验证「说到一半停 2 秒」「松手末字是否丢」 | V28、V29 | 11.1 |
| P2 | A23 的口径 | 改为首页列表行加计时文本 | A23 |
| P2 | 无障碍 | 主按钮的标签和提示指向右上角加号；减弱动态的替代 B2 就做，验收加一句 | 5.1、B2 |
| P2 | 5.1 里 `DictationTranscriber` 的说法 | 更正：它是新接口体系里照顾旧机型的模块，不是 `SFSpeechRecognizer` 的替身；Mac 上实测支持 zh-CN | 5.1 |


### B2 代码审查（Fable，2026-12-06）

**一条规则缺陷（P0，已改规格）**：上一节定的「每周135」规则有漏洞——汉字星期后面紧跟 10 到 23 点的阿拉伯数字钟点时，钟点的第一位被吃成了星期（「每周一10点开会」成了每周一 00:00，「每周五18点聚餐」成了每周一五 08:00）。这是我写的规则本身的问题，不是实现的问题。

- 改法：汉字星期串后面的阿拉伯数字，只要后面连着「点」或冒号，就整串留给钟点；纯数字星期串后面紧跟 0、8、9 时不成立。采用审查方验证过的正则（5.2 第 2 步）。
- 表一补 #159 到 #164（六句回归用例）和 #165 到 #167。
- 「每周18点叫我」这类只说每周、没说星期几的，**定为退回原先的行为**：排成一次性，「每周」留在事项里。没有选「每周但星期为空、标红」，因为那要多一条规则和一种新状态，而这种说法本身就不完整，落到卡片上让用户自己选更简单。已列入「不处理」。

**顺手改的一处文案**：5.3 表里 `.ampmGuessed` 改为「时间栏标黄：我猜是下午，点时间可改」（实现里没有单独的上午/下午切换钮）。

**实现与设计不同、接受的**：

| 项 | 实现的做法 |
|---|---|
| 「必须亲手选过才解禁」 | 用确认按钮的方式表达亲手选过 |
| 按住期间的流错误 | 按实现的口径处理（有中间结果则用它出卡片，没有则报错） |
| 倒计时「约 HH:mm」的刷新 | 用 `TimelineView` 每分钟刷新 |
| 上滑取消的阈值 | 80pt（已写进 5.1） |

**实现与设计不同、不接受的（已要求改代码，并把口径写进正文）**：

| 项 | 实现的做法 | 应该是 |
|---|---|---|
| 按住期间识别流正常结束 | 先把最终结果存着，等用户松手 | 流正常结束即按松手处理，立刻收尾（5.1） |
| 「每周18点」 | 认成每周一 8 点 | 不成重复，排成一次性（5.2，#165） |

### 第 7 版增补：预设声音改为 声音设计参考音 + ZipVoice（2026-12-06，尚未审查）

**为什么**：作者在真机上把 Kokoro 的四个预设（说话人 13、43、98、101）挨个听了，全部否掉——机械、一个字一个字地蹦，「御姐」听着像老太太。协调者在 Mac 上验证了另一条路，作者听过点头：先用 Breeze TTS 2（BreezeBlue）的「声音设计」按文字描述造出四个声音，各念一遍固定句第 1 版（「今天天气真不错，吃完早饭我想到楼下的公园里走走。」），当参考音；再用「我的声音」已经在用的端侧 ZipVoice 照着参考音零样本克隆，念闹钟的话。Mac 上约 1 秒一句，Whisper 回听全对。

**改了什么**：

| 项 | 现在 |
|---|---|
| 预设引擎 | 新增 `PresetVoiceEngine`（kind 仍是 `localModel`，已有的预设 Voice 行 id 不变）。`PresetVoices` 是唯一写着四个参考音文件名的地方：御姐 `yujie.wav`、萝莉 `loli.wav`、青年 `qingnian.wav`、中年 `zhongnian.wav`；顺序 = 显示顺序 = 首次启动默认（第一个）。槽位仍按名字匹配，改名要写迁移。`VoiceCatalog` 按名字认领旧行，engineVoiceRef 自动从说话人编号换成文件名 |
| 合成 | 整个交给「我的声音」那个 `ZipVoiceEngine` 实例的新入口 `synthesize(text:sampleURL:referenceText:)`：同一个模型、同一条队列、同一套文本兜底（预设现在也过 `ZipVoiceTextFallback`）。文字稿钉死固定句**第 1 版**，永远不跟着 `MyVoiceScript.currentVersion` 走 |
| 可用性 | ZipVoice 模型 5 个文件齐全，且那个预设的参考音在 → 报这个预设；逐个判断，缺哪个只是哪个不可用 |
| 参考音 | 包里的 `ModelAssets/presets/`（git 忽略），由 `scripts/make-preset-voices.py` 生成（描述和种子写在脚本里，同一台 Mac 上可逐字节复现）；`scripts/fetch-models.sh` 只校验 ZipVoice 和这四个文件，不再下载任何东西 |
| 去掉 Kokoro | 删除 `KokoroVoiceEngine`、`SherpaKokoroRuntime`、`LocalModelQueue.Model.kokoro`（队列只剩 ZipVoice 一个模型，其余规矩不变）；调试页换成「端侧预设（ZipVoice + 参考声音）」一栏，去掉 Kokoro 线程数选择。App 包少约 168MB。sherpa-onnx 照留（ZipVoice 要用） |
| 日志 | 预设合成的成功/失败记在 `localClone`（ZipVoice）名下，加载和合成耗时与「我的声音」共用一份指标 |

**许可**：Breeze TTS 2 仅限研究与非商用，它生成的参考音再经 ZipVoice（CC BY-NC 4.0）念出来，同样不能商用；「开源许可与致谢」页已照写。整个 App 本来就因为 ZipVoice 不能商用，这一改没有新增限制；M2 换可商用的端侧克隆时，预设参考音和「我的声音」一起换。

**受影响的验收**：V22（Kokoro 冷加载/内存）作废，由 V27 覆盖；V26（四个预设好不好听）要用新参考音在真机上重听；A31 照旧（默认是预设，锁屏后到点响）。
