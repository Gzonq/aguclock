/// 预置事项（第 8.1 节）。纯枚举，App 里的 AppEnum 映射到这里。
public enum TaskPreset: String, CaseIterable, Sendable {
    case wakeUp = "起床", workout = "健身", eat = "吃饭", sleep = "睡觉", meeting = "开会",
         medicine = "吃药", water = "喝水", goOut = "出门", study = "学习", nap = "午休"
}
