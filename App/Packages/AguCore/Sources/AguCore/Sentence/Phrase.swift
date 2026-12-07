/// 同一句话的两种写法：显示用（阿拉伯数字）和朗读用（数字已转汉字）。
public struct Phrase: Equatable, Sendable {
    public var display: String
    public var spoken: String
}
