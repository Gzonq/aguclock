/// 铃声句子（第 6.1 节）：闹钟和倒计时两套模板，以及手写整句。
import Foundation

public enum SentenceTemplate {
    /// 闹钟（某一天、每周重复）。nickname 为空（或全是空白）表示不叫称呼。
    public static func alarm(hour: Int, minute: Int, nickname: String, task: String?) -> Phrase {
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = cleanTask(task)
        func line(_ time: String) -> String {
            switch (name.isEmpty, task) {
            case (false, let task?): return "\(time)了，\(name)该\(task)了"
            case (true, let task?): return "\(time)了，该\(task)了"
            case (false, nil): return "\(time)了，\(name)，时间到了"
            case (true, nil): return "\(time)了，时间到了"
            }
        }
        let time = TimeSpeech.phrase(hour: hour, minute: minute)
        return Phrase(display: line(time.display), spoken: line(time.spoken))
    }

    /// 倒计时。没事项时不管有没有称呼都只说「{时长}到啦」。
    public static func timer(minutes: Int, nickname: String, task: String?) -> Phrase {
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = cleanTask(task)
        func line(_ duration: String) -> String {
            switch (name.isEmpty, task) {
            case (_, nil): return "\(duration)到啦"
            case (false, let task?): return "\(duration)到啦，\(name)该\(task)了"
            case (true, let task?): return "\(duration)到啦，该\(task)了"
            }
        }
        let duration = DurationSpeech.phrase(minutes: minutes)
        return Phrase(display: line(duration.display), spoken: line(duration.spoken))
    }

    /// 手写整句：显示原样，朗读只做白名单数字转写。
    public static func custom(_ sentence: String) -> Phrase {
        Phrase(display: sentence, spoken: SpokenTextNormalizer.normalize(sentence))
    }

    /// 去掉开头的「该」和结尾的「了」，避免「该该健身了了」。清洗后为空返回 nil。
    static func cleanTask(_ task: String?) -> String? {
        guard var t = task?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if t.hasPrefix("该") { t.removeFirst() }
        if t.hasSuffix("了") { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
