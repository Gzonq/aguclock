import AppIntents
import Foundation

/// 测试 7：Siri / 快捷指令能不能调起来。用系统中文声音合成（不依赖网络）。
struct CreateTalkingAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "新建会说话的闹钟"
    static let description = IntentDescription("到点用声音把你要做的事说出来")

    @Parameter(title: "时间", requestValueDialog: "什么时候提醒你？")
    var date: Date

    @Parameter(title: "要做的事", requestValueDialog: "提醒你做什么？")
    var task: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hour = Calendar.current.component(.hour, from: date)
        let sentence = "\(hour)点了，阿古该\(task)了"
        let id = UUID()
        let (sound, _) = try await AlarmScheduler.makeSound(.runtimeSystemTTS, text: sentence, id: id, withExtension: true)
        try await AlarmScheduler.scheduleOnce(at: date, title: sentence, sound: sound, id: id)
        await TestLog.shared.add("✅ Siri/快捷指令预约：\(TestLog.formatter.string(from: date))｜\(sentence)")
        return .result(dialog: "好了，到时候我会说：\(sentence)")
    }
}

struct SmokeTestShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CreateTalkingAlarmIntent(),
            phrases: [
                "\(.applicationName)叫我",
                "让\(.applicationName)叫我",
                "用\(.applicationName)叫我",
                "\(.applicationName)记一下",
                "用\(.applicationName)设个提醒",
            ],
            shortTitle: "会说话的闹钟",
            systemImageName: "alarm")
    }
}
