import AlarmKit
import AVFoundation
import SwiftUI

struct ContentView: View {
    @ObservedObject private var log = TestLog.shared
    @State private var text = "7点了，阿古该健身了"
    @State private var source: AlarmScheduler.SoundSource = .runtimeMyVoice
    @State private var withExtension = true
    @State private var minutesLater = 2
    @State private var onceDate = Calendar.current.date(byAdding: .day, value: 3, to: Date()) ?? Date()
    @State private var weeklyTime = Date()
    @State private var weekdays: Set<Locale.Weekday> = [.monday, .wednesday, .friday]
    @State private var alarms: [Alarm] = []
    @State private var player: AVAudioPlayer?
    @State private var busy = false

    private let allWeekdays: [(Locale.Weekday, String)] = [
        (.monday, "一"), (.tuesday, "二"), (.wednesday, "三"), (.thursday, "四"),
        (.friday, "五"), (.saturday, "六"), (.sunday, "日"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("环境") {
                    LabeledContent("系统版本", value: UIDevice.current.systemVersion)
                    LabeledContent("闹钟权限", value: "\(AlarmScheduler.manager.authorizationState)")
                    Button("申请闹钟权限") { run { log.add("权限结果：\(await AlarmScheduler.authorize())") } }
                }

                Section("铃声") {
                    TextField("说的话", text: $text)
                    Picker("声音来源", selection: $source) {
                        ForEach(AlarmScheduler.SoundSource.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("文件名带 .caf 扩展名", isOn: $withExtension)
                    Button("试听（手机里直接播）") { run { await preview() } }
                }

                Section("测试 1：几分钟后响（锁屏+静音+专注模式下听）") {
                    Stepper("\(minutesLater) 分钟后", value: $minutesLater, in: 1...30)
                    Button("设这个闹钟") {
                        run {
                            let date = Date().addingTimeInterval(TimeInterval(minutesLater * 60))
                            await scheduleOnce(at: date, tag: "测试1")
                        }
                    }
                }

                Section("测试 5：指定日期只响一次") {
                    DatePicker("日期时间", selection: $onceDate)
                    Button("设这个一次性闹钟") { run { await scheduleOnce(at: onceDate, tag: "测试5·指定日期") } }
                }

                Section("测试 6：每周重复（和一次性的并存）") {
                    DatePicker("时间", selection: $weeklyTime, displayedComponents: .hourAndMinute)
                    HStack {
                        ForEach(allWeekdays, id: \.1) { day, name in
                            Button(name) {
                                if weekdays.contains(day) { weekdays.remove(day) } else { weekdays.insert(day) }
                            }
                            .buttonStyle(.bordered)
                            .tint(weekdays.contains(day) ? .orange : .gray)
                        }
                    }
                    Button("设这个每周闹钟") { run { await scheduleWeekly() } }
                }

                Section("系统里实际预约的闹钟（\(alarms.count)）") {
                    ForEach(alarms, id: \.id) { alarm in
                        VStack(alignment: .leading) {
                            Text(alarm.id.uuidString.prefix(8)).font(.caption.monospaced())
                            Text(describe(alarm)).font(.caption)
                        }
                    }
                    Button("刷新") { refresh() }
                    Button("全部取消", role: .destructive) {
                        do {
                            let failures = try AlarmScheduler.cancelAll()
                            if failures.isEmpty { log.add("已取消全部闹钟") }
                            else { log.add("❌ 部分取消失败：\(failures.joined(separator: "；"))") }
                        } catch {
                            log.add("❌ 读取闹钟列表失败，没有取消：\(error)")
                        }
                        refresh()
                    }
                }

                Section("日志（重启手机后也在）") {
                    ForEach(log.lines, id: \.self) { Text($0).font(.caption2.monospaced()) }
                    Button("清空日志", role: .destructive) { log.clear() }
                }
            }
            .navigationTitle("阿古闹钟·冒烟测试")
            .disabled(busy)
            .onAppear {
                if refresh() { log.add("打开 App，系统里有 \(alarms.count) 个预约闹钟") }
            }
        }
    }

    // MARK: - 动作

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task {
            await work()
            refresh()
            busy = false
        }
    }

    private func preview() async {
        do {
            let id = UUID()
            let (_, ref) = try await AlarmScheduler.makeSound(source, text: text, id: id, withExtension: true)
            let url: URL
            switch source {
            case .bundleMyVoice: url = Bundle.main.url(forResource: "my_voice_7am", withExtension: "caf")!
            case .systemDefault: log.add("系统默认铃声无法试听"); return
            default: url = SpeechFile.soundsDir.appendingPathComponent(ref)
            }
            try AVAudioSession.sharedInstance().setCategory(.playback)
            player = try AVAudioPlayer(contentsOf: url)
            player?.play()
            log.add("试听 \(source.rawValue)，时长 \(String(format: "%.1f", player?.duration ?? 0)) 秒")
        } catch {
            log.add("试听失败：\(error.localizedDescription)")
        }
    }

    private func scheduleOnce(at date: Date, tag: String) async {
        guard await AlarmScheduler.authorize() else { log.add("没有闹钟权限"); return }
        do {
            let id = UUID()
            let (sound, ref) = try await AlarmScheduler.makeSound(source, text: text, id: id, withExtension: withExtension)
            try await AlarmScheduler.scheduleOnce(at: date, title: text, sound: sound, id: id)
            log.add("✅ \(tag) 已预约 \(TestLog.formatter.string(from: date))｜\(source.rawValue)｜铃声名 \(ref)｜id \(id.uuidString.prefix(8))")
        } catch {
            log.add("❌ \(tag) 预约失败：\(error)")
        }
    }

    private func scheduleWeekly() async {
        guard await AlarmScheduler.authorize() else { log.add("没有闹钟权限"); return }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: weeklyTime)
        let days = allWeekdays.map(\.0).filter { weekdays.contains($0) }
        guard !days.isEmpty else { log.add("至少选一天"); return }
        do {
            let id = UUID()
            let (sound, ref) = try await AlarmScheduler.makeSound(source, text: text, id: id, withExtension: withExtension)
            try await AlarmScheduler.scheduleWeekly(hour: comps.hour ?? 7, minute: comps.minute ?? 0,
                                                    weekdays: days, title: text, sound: sound, id: id)
            let names = allWeekdays.filter { weekdays.contains($0.0) }.map(\.1).joined()
            log.add("✅ 每周[\(names)] \(comps.hour ?? 0):\(String(format: "%02d", comps.minute ?? 0)) 已预约｜\(source.rawValue)｜铃声名 \(ref)")
        } catch {
            log.add("❌ 每周闹钟预约失败：\(error)")
        }
    }

    /// 读取失败时写日志并返回 false，不把"读不到"显示成"0 个闹钟"
    @discardableResult
    private func refresh() -> Bool {
        do {
            alarms = try AlarmScheduler.currentAlarms()
            return true
        } catch {
            log.add("❌ 读取系统闹钟列表失败：\(error)")
            return false
        }
    }

    private func describe(_ alarm: Alarm) -> String {
        switch alarm.schedule {
        case .fixed(let date)?: return "一次性 \(TestLog.formatter.string(from: date))｜\(alarm.state)"
        case .relative(let r)?: return "每周 \(r.time.hour):\(String(format: "%02d", r.time.minute))｜\(alarm.state)"
        default: return "\(alarm.state)"
        }
    }
}
