# 阿古闹钟 UI/动效竞品调研

调研日期：2026-12-04。方法：联网检索官方页面、App Store 列表、媒体评测、开发者文档、社区复盘文章。
**诚实声明**：多数竞品的"动效时长/曲线"没有任何公开文字描述，凡标「未核实」的条目是缺乏公开证据，需要真机/录屏验证后再定；「建议值」是我们自己的设计取值，不是竞品事实。

---

## 一、竞品逐个拆解

### 1. 闹钟/起床类

**iPhone 系统「时钟」（iOS 26）**
- 布局要点：
  - 响铃界面：Stop/Snooze 变成并排的两个大按钮，放在屏幕底部；时间显示更大。（[MacRumors](https://www.macrumors.com/2025/06/24/new-alarm-design-ios-26-make-you-oversleep/)、[Heise](https://heise.de/-10460457)）
  - 贪睡时长可设 1–15 分钟（Heise）。
  - Lock Screen 时钟采用 Liquid Glass 材质，后续 beta 增加透明度（[9to5Mac](https://9to5mac.com/2025/08/11/liquid-glass-gets-more-changes-in-ios-26-beta-6-heres-whats-new/)、[TechCrunch](https://techcrunch.com/2025/11/12/ios-26-2-beta-adds-new-liquid-glass-customization-alarms-in-the-reminders-app-and-more)）。
  - 评价：大按钮反而让半睡半醒的人误触 Snooze，MacRumors 与 Heise 均批评。这是反面教材：响铃界面的主次按钮不要等大并排。
- 动效：未核实。公开文字只提到视觉改版，没有动画时长描述。
- 首页闹钟列表的最终发行版布局：未核实（搜索只找到 beta 期报道）。

**Alarmy**
- 布局/机制：以「任务（Mission）」为核心卖点——数学、摇晃、拍照、走路、深蹲、打字、Wake Up Check，强制清醒而非单纯贪睡。（[App Store](https://apps.apple.com/app/1163786766)、[Screensdesign](https://screensdesign.com/showcase/alarmy-loud-alarm-clocksleep)、[官方博客](https://alar.my/blog-en/alarmys-mission-wake-people-up-fully-and-completely)）
- 评价：用户反馈两极，有人夸界面简洁，也有人抱怨数学题烦人，说明"强制摩擦"是刻意取舍。
- 动效：未核实。借鉴价值：每条闹钟附带一项"设置时的配置"，我们对应"每条闹钟带一句话"。

**Sleep Cycle**
- 布局：核心是「唤醒窗口」（官方页面写 10–45 分钟，App Store 写至即时到 45 分钟，两处说法不一）；可选普通闹钟。用户抱怨整个 App 竖向布局、侧躺时不便。（[官网](https://sleepcycle.com/features/smart-alarm-clock)、[App Store](https://apps.apple.com/ie/app/id320606217?l=en-gb)）
- 动效/截图细节：未核实。借鉴：深色低亮度的床头场景应优先夜间配色。

**Rise Science**
- 官方列表只描述了功能（智能闹钟、睡眠债、习惯提醒）。（[App Store](https://apps.apple.com/us/app/rise-sleep-tracker/id1453884781)）布局与动效：未核实。

**Hatch / Loftie**
- 评测共识：Hatch 有日出模拟、大音效库、App 设置+机身按键日常控制；Loftie 是两阶段闹钟（先轻后响）、无订阅。（[InsideHook](https://www.insidehook.com/gear/hatch-loftie-which-smart-alarm-right-you)、[Wareable](https://www.wareable.com/health-tech/hatch-restore-3-review)、[App Store: Hatch](https://apps.apple.com/us/app/hatch-sleep/id1158048301)）
- 借鉴的是"渐进、温柔"的体验模式；两款 App 的具体界面动效：未核实。

**Google 时钟（Material 3 Expressive，v8.1，2025-08）**
- 布局：去掉底部高栏，主 FAB 由居中圆形变为右下角方形；闹钟列表时间字体加粗；编辑时以 sheet 形式、时间选择在上。（[Android Authority](https://www.androidauthority.com/google-clock-material-3-expressive-design-3554619/)、[9to5Google](https://9to5google.com/2025/08/27/google-clock-material-3-expressive-redesign/)）
- 问题：用户报告数字随时间变化时抖动（jitter）。启示：数字滚动必须用等宽数字字体，SwiftUI 对应 `.monospacedDigit()`。（[Android Authority](https://androidauthority.com/google-expressive-clock-redesign-flaws-3592176/)）

**小米/华为时钟**：本次未检索到可靠公开描述，未核实。

### 2. 语音输入/会说话类

**Siri（iOS 18.1+ Apple Intelligence 机型）**
- 形态：球形图标改为屏幕边缘光效；侧键唤起时光从侧键位置迸发扩展成彩色边框；不遮挡当前界面，可继续操作；不支持机型保留旧圆球。（[CNET 经 Yahoo 转引](https://tech.yahoo.com/articles/not-seeing-siri-updating-ios-080004926.html)、[Apple 社区](https://discussions.apple.com/thread/255820845)）
- 具体时长、曲线：未核实，HIG 无相关条文。
- 借鉴的模式："从按下的位置扩散出来的光"，让动效与手指位置建立因果。

**ChatGPT 语音模式**
- 形态：蓝色动画球体（早期黑点），说话时随声音起伏；没有 OpenAI 官方的"呼吸"描述，社区复刻稿描述为漂浮+呼吸缩放（第三方，非官方）。近期默认内嵌在聊天中，可切回独立界面。（[TechCrunch](https://techcrunch.com/2024/05/13/chatgpts-new-face-is-a-black-hole)、[Engadget](https://www.engadget.com/ai/now-you-can-use-chatgpt-voice-without-leaving-your-chat-195000538.html)、[awesome-mobile-app-animations](https://adithyavis.github.io/awesome-mobile-app-animations/docs/animations/chatgpt-voice-profiles)）
- 借鉴：状态用一个主形体的形变表达（待机慢呼吸 / 聆听随音量 / 说话随输出）。

**豆包 / Kimi 语音**
- 公开资料只有技术侧：豆包全双工语音（Seeduplex）、抗干扰、判停。（[字节 Seed](https://seed.bytedance.com/zh/blog/introducing-seed-full-duplex-speech-llm-attentive-listening-robust-interference-suppression-enabling-more-natural-interaction)）
- "按住说话"的界面与动效、Kimi 语音输入界面：未核实。

**微信 按住说话（上滑取消）**
- 无腾讯官方文档。第三方复刻文章描述的行为：长按弹出录音浮层+声波动画、显示时长、上滑进入取消态、松手按当前状态发送/取消。（[掘金教程](https://juejin.cn/post/7481131007879675913)；取消阈值与动效参数未核实）
- QQ 语音改版复盘提到：声纹不必精确反映音量，有声/无声的对比更重要，可适度牺牲准确性换取观感。（[人人都是产品经理](https://www.woshipm.com/pd/2326782.html)、[爱范儿](https://www.ifanr.com/1211662)）这条直接指导我们的波形算法。

**Todoist 快速添加**
- 识别到日期词时在输入框中高亮；点击高亮词可取消识别。（[Todoist 帮助](https://www.todoist.com/help/articles/use-quick-add-in-todoist-va4Lhpzz)、[日期时间](https://www.todoist.com/help/articles/205325931)）
- 借鉴：高亮词可点击撤销，识别错误时用户有出口。

**Things 3**：本次未检索到有关其快速输入高亮的可靠资料，未核实。

**Fantastical**
- 公开评论称其动画给出"解析如何理解你文字的即时反馈"（Daring Fireball 评论引述），但具体机制未核实。（[Daring Fireball](https://daringfireball.net/u/l6s)、[Sweet Setup 指南](https://thesweetsetup.com/natural-language-guide-for-fantastical/)）
- 借鉴的模式：输入时旁边实时显示"解析结果预览"，而不是等提交。

### 3. 声音选择类

**ElevenLabs App**：官方列表只说明可同步账号收藏音色、访问网页端克隆声音，未描述选择器布局。（[App Store](https://apps.apple.com/app/6743162587)）界面与动效：未核实。

**剪映 配音音色选择**
- 来源互相矛盾（多为同一站点的 SEO 文章）：共识是点击音色即可试听，选定后"生成朗读"；分类有"标准/情感/方言/特色"一说也有"推荐/全部"一说。（[B站](https://www.bilibili.com/opus/1196288257603665968)、[tixiaolu](https://www.tixiaolu.com/v2/posts/v2-ca81bb19.html)）
- 借鉴：行内即点即听、无需先"添加"。具体动效：未核实。

**Apple 个人声音（Personal Voice）**
- 流程：设置 > 辅助功能 > 个人声音 > 创建；先做环境噪音检测；逐条朗读 150 句，可中途退出后"继续录制"；录完在充电+锁屏时设备端处理，数小时到数天。（[9to5Mac](https://9to5mac.com/2025/06/03/this-ios-accessibility-feature-allows-you-to-clone-your-voice-heres-how-it-works/)、[iMore](https://www.imore.com/ios/ios-17/how-to-use-personal-voice-in-ios-17-create-a-voice-assistant-with-your-own-voice)）
- 逐句界面布局与动效：未核实。
- 借鉴：一次一句、有进度、可中断续录；我们的"录一句原声"只要 1 句，应显著更轻。

### 4. SwiftUI 能力依据
phaseAnimator、keyframeAnimator、sensoryFeedback 官方文档：[phaseAnimator](https://developer.apple.com/documentation/swiftui/view/phaseanimator(_:trigger:content:animation:).md)、[animations 总览](https://developer.apple.com/documentation/swiftui/animations.md)、[sensoryFeedback](https://developer.apple.com/documentation/swiftui/view/sensoryfeedback(_:trigger:condition:).md)、[WWDC23 10157](https://developer.apple.com/videos/play/wwdc2023/10157/)。contentTransition(.numericText) 本次未检到文档页，凭 SwiftUI 既有 API 知识使用，实现前请对照 Xcode 文档确认。

---

## 二、三个核心界面推荐布局

### ① 首页闹钟列表
- 每行：左大号时间（等宽数字，借鉴 Google 时钟加粗大时间）；下方一行"那句话"（我们的差异化，作为第二信息层，单行截断）；时间旁小标签「仅一次 / 每周一三五」；右侧开关。
- 层级：时间 > 那句话 > 重复规则 > 声音名（极弱，小头像/图标即可）。
- 整张卡片点击进入编辑 sheet（借鉴 Google 以 sheet 编辑、时间在上）。
- 空状态：一句示范话"试试说：明早7点叫我健身"，引导按住说话。
- 避免：不要在列表上放大型多按钮（iOS 26 响铃界面大按钮误触是反面教材）。

### ② 底部按住说话大按钮 → 聆听 → 确认卡
- 按钮：底部居中大圆形（拇指区），文案"按住说一句设闹钟"。借鉴微信：按住-上滑取消-松手发送的手势；借鉴 Siri：光/形体从按下位置生长。
- 聆听态：按钮扩展为底部浮层，中心主形体随音量起伏（借鉴 ChatGPT 的单一形体呈状态），上方实时转写文字。上滑出现"松开取消"红色态。
- 实时解析：转写文字中日期/时间/事项分别着色高亮（借鉴 Todoist 高亮、Fantastical 实时解析反馈），高亮词可点击改。
- 确认卡：自底部弹起的 sheet，字段顺序 = 时间（最大）> 事项 > 声音（头像）> 重复 > 要说的那句话+试听按钮。主按钮"保存"在卡片底；不要和取消并排等大。

### ③ 声音页
- 顶部"当前默认声音"大卡片 + 试听；下方分三组：我的声音（克隆/家人原声）、预置音色。借鉴剪映：行内即点即听。
- "录一句原声"放在列表末尾的显眼入口；流程借鉴个人声音的"一次一句、可中断"，但只一句，实时波形反馈录音。
- 克隆处理中给出进度态（借鉴 Personal Voice 的后台处理思路），完成后推送，不阻塞用户。

---

## 三、推荐动效清单（12 条）

时长/弹簧参数均为「建议值」，需真机调。所有动效须尊重"减弱动态效果"（`accessibilityReduceMotion`）。

| # | 名字 | 出现位置 | 做什么 | 为什么 | SwiftUI 实现 | 参考 |
|---|---|---|---|---|---|---|
| 1 | 待机呼吸 | 首页大按钮 | 按钮缓慢缩放 1.0↔1.03，约 3 秒一周期 | 提示"可按"，低打扰 | `phaseAnimator([false,true])` + `.easeInOut(duration: 1.5)` | ChatGPT 球体（社区复刻） |
| 2 | 按下展开 | 按钮→聆听浮层 | 按下立刻变形放大成浮层，位置锚在按钮 | 因果可见，响应在 100ms 内 | `matchedGeometryEffect` + `.spring(duration: 0.35, bounce: 0.2)`；`DragGesture(minimumDistance: 0)` 或 `LongPressGesture` 序列 | Siri 光效从按键扩散 |
| 3 | 聆听声波 | 聆听浮层 | 竖条/球体随麦克风音量起伏，静音时微弱呼吸 | 告知"正在听" | `TimelineView(.animation)` + `Canvas`；音量来自 `AVAudioRecorder` meter，做平滑与对比增强 | 微信/QQ 声纹复盘（有声无声对比优先） |
| 4 | 上滑取消 | 聆听浮层 | 手指上移超过阈值，浮层变红、文案"松开取消"、按钮缩小；回落恢复 | 防误发，明确后果 | `DragGesture` 的 `translation.height` 驱动状态；`withAnimation(.snappy)`；越界瞬间 `sensoryFeedback(.impact, trigger:)` | 微信按住说话 |
| 5 | 逐字出现 | 转写文本 | 识别文字逐步出现；新增字淡入+轻微上移 | 流式反馈，缓解等待 | `Text` 拼接 + `.transition(.opacity)`；或 `contentTransition(.opacity)` | ChatGPT 语音转写式反馈（未核实具体动画） |
| 6 | 实体高亮 | 转写文本 | 时间/日期/事项识别后，对应词背景色淡入（时间=一色，事项=另一色）；点击可取消 | 让用户看到"听懂了什么" | `AttributedString` 的 `backgroundColor` 变化包 `withAnimation(.easeOut(duration: 0.25))`；点击手势自定义 | Todoist 高亮、Fantastical 实时解析 |
| 7 | 确认卡弹出 | 识别完成后 | 底部 sheet 升起，字段自上而下错开 40ms 出现 | 引导视线按顺序检查 | `.sheet` + 字段 `.transition(.move(edge: .bottom).combined(with: .opacity))` 加 delay；或 `phaseAnimator` | Google 时钟编辑 sheet |
| 8 | 试听声波 | 确认卡/声音页 | 播放按钮变停止图标；旁边小波形随播放进度动 | 确认声音就是将要听到的 | `symbolEffect(.variableColor.iterative)` 或 `Canvas` 波形；`contentTransition(.symbolEffect(.replace))` | 剪映即点即听 |
| 9 | 时间数字滚动 | 确认卡/首页时间 | 改时间时数字上下翻滚，宽度不抖 | 变化可感知且稳定 | `.contentTransition(.numericText())` + `.monospacedDigit()` + `withAnimation` | Google 时钟抖动问题（反例） |
| 10 | 闹钟开关 | 列表行 | 开关切换时整行透明度 1↔0.5，那句话颜色同步变化；轻触感 | 状态一目了然 | `Toggle` + `.animation(.snappy, value:)`；`sensoryFeedback(.selection, trigger:)` | 系统时钟列表惯例（细节未核实） |
| 11 | 新建插入 | 保存后返回列表 | 新行从上方滑入并短暂高亮 1 秒后恢复 | 确认"加进去了"及所在位置 | `List`/`ForEach` 的 `.transition(.move(edge: .top).combined(with: .opacity))` + `withAnimation(.spring)`；高亮用 `phaseAnimator` | 通用模式 |
| 12 | 保存成功 | 确认卡保存瞬间 | 保存按钮变对勾，对勾笔画描绘 + 成功触感，随后卡片收起 | 完成感、结束闭环 | `Image(systemName:"checkmark")` + `symbolEffect(.drawOn)`（iOS 26 新 API，需 Xcode 确认）；退路用 `trim` 的 Shape；`sensoryFeedback(.success, trigger:)` | 系统通用成功反馈 |

备选：声音页"录一句原声"录音态可复用 #3；克隆处理中用 `symbolEffect(.pulse)`。

---

## 四、不该做的

1. 过度动效：聆听/确认是用户注意力最集中的时刻，同屏只允许一个主动效；列表滚动中不要有持续循环动画；动效不阻塞操作（可打断）。耗电：持续 `TimelineView` 仅在聆听/试听时存在，退出即销毁。
2. 响铃界面不要做并排等大的 停止/贪睡 按钮（iOS 26 已被批评易误触）。
3. 不要用随机数假装声波（只当降级方案）；真实音量+平滑更可信。QQ 复盘说明可适度平滑。
4. 不要复刻 Siri 的彩虹边缘光、ChatGPT 的蓝色球、系统时钟的 Liquid Glass 具体外观与配色。只借鉴模式（边缘/形体反馈、状态形变、高亮解析），配色、形状、插画自己设计，建立"阿古"自己的形象。使用系统 Liquid Glass 材质（`glassEffect`）属于官方 API，可用，但避免用其做出与系统时钟一模一样的布局。
5. 不要在没有核实的前提下把本文「建议值」当作竞品事实写进对外宣传。
6. 无障碍：所有动效需有减弱动态的静态替代；高亮颜色需同时有非颜色线索（下划线/图标）。

## 五、待核实清单（建议真机补）
iOS 26/27 时钟列表布局与开关动效；Alarmy / Sleep Cycle / Rise / Hatch / Loftie 实际界面与动画；小米/华为时钟；豆包/Kimi 按住说话；Things 3；ElevenLabs App 音色选择器；Personal Voice 录制界面。方法：自己手机录屏逐帧看（视频帧数→时长），并对照 Mobbin / Screensdesign 的截图。
