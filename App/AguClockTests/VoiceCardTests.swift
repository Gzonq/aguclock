import AguCore
import Foundation
import Testing
@testable import AguClock

/// 确认卡的状态规则（5.3）。用真的解析器出 ParsedAlarm，now 取 5.4 表一的 2026-12-04（周五）10:00 上海。
private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = shanghai
    return c
}()

private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
    cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private let tableNow = at(12, 4, 10)

private func card(_ utterance: String, now: Date = tableNow) -> VoiceCard {
    VoiceCard(parsed: UtteranceParser.parse(utterance, context: ParseContext(now: now, timeZone: shanghai)),
              utterance: utterance, now: now, calendar: cal)
}

private func describe(_ marks: [VoiceCard.Field: VoiceCard.Mark]) -> String {
    let order: [(VoiceCard.Field, String)] = [(.date, "日期"), (.time, "时间"), (.weekdays, "星期"), (.duration, "时长")]
    return order.compactMap { field, name in
        switch marks[field] {
        case .warn(let t)?: return "\(name)黄：\(t)"
        case .error(let t)?: return "\(name)红：\(t)"
        case nil: return nil
        }
    }.joined(separator: "；")
}

@Suite("确认卡")
struct VoiceCardTests {
    /// 输入、期望标注（空 = 没有）、主按钮能不能点、生成的排程（describe 的写法，「无」= nil）
    static let table: [(String, String, Bool, String)] = [
        ("明早7点叫我健身", "", true, "一次性 2026-12-05 07:00"),
        ("3点叫我开会", "时间黄：我猜是下午，点时间可改", true, "一次性 2026-12-04 15:00"),
        ("7点半叫我起床", "时间黄：我猜是上午，点时间可改", true, "一次性 2026-12-05 07:30"),
        ("明天早上叫我起床", "时间黄：没听到几点，先填了 7:00", true, "一次性 2026-12-05 07:00"),
        ("1月3号下午2点提醒我取快递", "日期黄：猜的日期：2027年1月3日 周日，核对一下", true, "一次性 2027-01-03 14:00"),
        ("提醒我喝水", "时间红：没听到几点，请选一个时间", false, "无"),
        ("明天晚一点提醒我开会", "时间红：没听到几点，请选一个时间", false, "无"),
        ("12月4号上午9点开会", "时间红：原来说的是 12月4日 09:00，已经过了", false, "一次性 2026-12-04 09:00"),
        ("这周三上午10点开会", "日期红：原来说的是 12月2日 10:00，已经过了，请重新选日期", false, "无"),
        ("2月30号上午9点开会", "日期红：没有这个日期，请重新选", false, "无"),
        ("明天25点叫我", "时间红：没有这个时间，请重新选", false, "无"),
        ("10秒后提醒我", "时长红：\(VoiceCard.durationMessage)", false, "无"),
        ("1.5小时后叫我", "时长红：\(VoiceCard.durationMessage)", false, "无"),
        ("15分钟后提醒我关火", "", true, "倒计时 15 分钟"),
        ("每周一三五早上7点健身", "", true, "每周 一三五 07:00"),
        ("每周135早上7点叫我起床", "星期黄：星期是按听到的数字猜的，核对一下", true, "每周 一三五 07:00"),
        ("每周1357点起床", "时间黄：我猜是上午，点时间可改；星期黄：星期是按听到的数字猜的，核对一下", true, "每周 一三五 07:00"),
        ("每天提醒我喝水", "时间红：没听到几点，请选一个时间", false, "无"),
        ("帮我定个闹钟", "时间红：没听到几点，请选一个时间", false, "无"),
    ]

    @Test("每个标记和常见组合 → 标注、主按钮、草稿", arguments: table)
    func mapping(utterance: String, marks: String, canSave: Bool, schedule: String) {
        let c = card(utterance)
        #expect(describe(c.marks(now: tableNow, calendar: cal)) == marks, "\(utterance)")
        #expect(c.canSave(now: tableNow, calendar: cal) == canSave, "\(utterance)")
        #expect(AguClockTests.describe(c.schedule(now: tableNow, calendar: cal)) == schedule, "\(utterance)")
    }

    @Test("事项和原话照填，草稿 id 不变")
    func prefill() {
        let c = card("明早7点叫我健身")
        #expect(c.task == "健身")
        #expect(c.utterance == "明早7点叫我健身")
        var d = c
        d.setTime(.init(hour: 8, minute: 0))
        #expect(d.id == c.id)
        #expect(card("15分钟后提醒我关火").kind == .timer)
        #expect(card("每周一三五早上7点健身").kind == .weekly)
    }

    @Test("日期没明说：改钟点，日期跟着变成下一个该钟点")
    func dateFollowsClock() {
        var c = card("3点叫我开会")                       // 今天 15:00
        c.setTime(.init(hour: 9, minute: 0))             // 9 点今天已过 → 明天
        #expect(AguClockTests.describe(c.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-05 09:00")
        c.setTime(.init(hour: 11, minute: 0))            // 11 点今天还没到 → 今天
        #expect(AguClockTests.describe(c.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-04 11:00")
        #expect(c.marks(now: tableNow, calendar: cal).isEmpty)   // 改过的栏去掉标注

        // 没时间也没日期：选了时间之后日期才定
        var water = card("提醒我喝水")
        #expect(water.day(now: tableNow, calendar: cal) == nil)
        water.setTime(.init(hour: 9, minute: 30))
        #expect(AguClockTests.describe(water.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-05 09:30")
        #expect(water.canSave(now: tableNow, calendar: cal))
    }

    @Test("日期明说了：改钟点日期不动，过了就标红")
    func explicitDateStays() {
        var c = card("12月4号下午3点开会")
        c.setTime(.init(hour: 9, minute: 0))
        #expect(AguClockTests.describe(c.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-04 09:00")
        #expect(c.marks(now: tableNow, calendar: cal)[.time] == .error("这个时间已经过了"))
        #expect(!c.canSave(now: tableNow, calendar: cal))
        // 亲手选过日期之后按明说了处理
        var f = card("3点叫我开会")
        f.setDay(.init(year: 2026, month: 12, day: 4))
        f.setTime(.init(hour: 9, minute: 0))
        #expect(f.marks(now: tableNow, calendar: cal)[.time] == .error("这个时间已经过了"))
    }

    @Test(".invalidDateTime：空着的栏必须亲手选过才解禁，不自动补日期")
    func invalidNeedsHandPick() {
        var c = card("2月30号上午9点开会")
        #expect(c.day(now: tableNow, calendar: cal) == nil)
        #expect(!c.canSave(now: tableNow, calendar: cal))
        c.setDay(.init(year: 2026, month: 12, day: 10))
        #expect(c.marks(now: tableNow, calendar: cal).isEmpty)
        #expect(c.canSave(now: tableNow, calendar: cal))
        #expect(AguClockTests.describe(c.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-10 09:00")

        var t = card("明天25点叫我")
        t.setTime(.init(hour: 7, minute: 0))
        #expect(t.canSave(now: tableNow, calendar: cal))
        #expect(AguClockTests.describe(t.schedule(now: tableNow, calendar: cal)) == "一次性 2026-12-05 07:00")
    }

    @Test("标红边界：一次性要晚于「现在 + 5 秒」，和服务同一个数")
    func leadBoundary() {
        let c = card("12月4号上午10点开会", now: at(12, 4, 9))
        let exactly5 = at(12, 4, 10).addingTimeInterval(-AlarmService.minimumLead)
        #expect(c.marks(now: exactly5, calendar: cal)[.time] == .error("这个时间已经过了"))
        #expect(!c.canSave(now: exactly5, calendar: cal))
        let sixBefore = exactly5.addingTimeInterval(-1)
        #expect(c.marks(now: sixBefore, calendar: cal).isEmpty)
        #expect(c.canSave(now: sixBefore, calendar: cal))
        // 跟着钟点走的日期也用同一个数：离 10:00 不到 5 秒就排到明天
        let f = card("10点半叫我开会", now: at(12, 4, 9))
        var g = f
        g.setTime(.init(hour: 10, minute: 0))
        #expect(g.day(now: exactly5, calendar: cal) == .init(year: 2026, month: 12, day: 5))
        #expect(g.day(now: sixBefore, calendar: cal) == .init(year: 2026, month: 12, day: 4))
    }

    @Test("切换类型后，猜的星期 / 日期的黄标不跟过去")
    func dateGuessedFollowsParsedKind() {
        var w = card("每周135早上7点叫我起床")
        w.kind = .once
        #expect(w.marks(now: tableNow, calendar: cal)[.date] == nil)
        var o = card("1月3号下午2点提醒我取快递")
        o.kind = .weekly
        #expect(o.marks(now: tableNow, calendar: cal)[.weekdays] == nil)
        o.kind = .once
        #expect(o.marks(now: tableNow, calendar: cal)[.date] != nil)
    }

    @Test("红盖黄：同一栏既猜过又过期，显示红的")
    func redOverYellow() {
        let now = at(12, 4, 21)
        let c = card("今天8点开会", now: now)           // 两个候选都过了：pastTime + ampmGuessed
        #expect(c.flags.isSuperset(of: [.pastTime, .ampmGuessed]))
        #expect(c.marks(now: now, calendar: cal)[.time] == .error("原来说的是 12月4日 08:00，已经过了"))
    }

    @Test("改过的栏去标注：时间、星期、日期")
    func touchedClearsMarks() {
        var a = card("3点叫我开会")
        a.setTime(.init(hour: 15, minute: 0))            // 值没变也算亲手改过
        #expect(a.marks(now: tableNow, calendar: cal)[.time] == nil)
        var w = card("每周135早上7点叫我起床")
        w.setWeekdays(0b10101)
        #expect(w.marks(now: tableNow, calendar: cal)[.weekdays] == nil)
        var d = card("1月3号下午2点提醒我取快递")
        d.setDay(.init(year: 2027, month: 1, day: 3))
        #expect(d.marks(now: tableNow, calendar: cal)[.date] == nil)
    }

    @Test(".pastTime 的预填：过去的日期不塞进选择器，重新选了才能存")
    func pastTimePrefill() {
        var c = card("这周三上午10点开会")
        #expect(c.day(now: tableNow, calendar: cal) == nil)
        c.setDay(.init(year: 2026, month: 12, day: 4))   // 今天 10:00 = 现在，仍然过了
        #expect(c.marks(now: tableNow, calendar: cal)[.time] == .error("这个时间已经过了"))
        c.setTime(.init(hour: 11, minute: 0))
        #expect(c.canSave(now: tableNow, calendar: cal))

        var today = card("12月4号上午9点开会")           // 日期是今天，留在选择器里
        #expect(today.day(now: tableNow, calendar: cal) == .init(year: 2026, month: 12, day: 4))
        today.setTime(.init(hour: 11, minute: 0))
        #expect(today.canSave(now: tableNow, calendar: cal))
    }

    @Test("倒计时：选了合法时长才解禁；「约 HH:mm」随时间往后挪")
    func timer() {
        var bad = card("10秒后提醒我")
        bad.setTimerMinutes(1500)
        #expect(bad.marks(now: tableNow, calendar: cal)[.duration] == .error(VoiceCard.durationMessage))
        bad.setTimerMinutes(5)
        #expect(bad.canSave(now: tableNow, calendar: cal))
        #expect(AguClockTests.describe(bad.schedule(now: tableNow, calendar: cal)) == "倒计时 5 分钟")

        let c = card("15分钟后提醒我关火")
        let later = tableNow.addingTimeInterval(60)
        #expect(c.timerLine(now: tableNow) == "倒计时 · 15分钟后（约 \(Formatting.time(tableNow.addingTimeInterval(900)))）响一次")
        #expect(c.timerLine(now: later) == "倒计时 · 15分钟后（约 \(Formatting.time(later.addingTimeInterval(900)))）响一次")
        #expect(c.timerLine(now: tableNow) != c.timerLine(now: later))
        #expect(card("一个半小时后提醒我拿外卖").timerLine(now: tableNow)?.hasPrefix("倒计时 · 1小时30分钟后") == true)
    }
}

// MARK: - 主按钮判定与服务校验一致、保存

extension ServiceTests {
    @MainActor @Suite("确认卡与服务")
    struct VoiceCardService {
        @Test("主按钮判定函数和 AlarmService 的校验对同一批输入结论一致")
        func sameVerdict() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.clock = Harness.start.addingTimeInterval(57)       // 08:00:57
            var c = Calendar(identifier: .gregorian)
            c.timeZone = h.tz
            let inputs: [DraftSchedule] = [
                .once(year: 2026, month: 12, day: 5, hour: 8, minute: 2),    // 63 秒后
                .once(year: 2026, month: 12, day: 5, hour: 8, minute: 1),    // 3 秒后：不到 5 秒
                .once(year: 2026, month: 12, day: 5, hour: 7, minute: 59),   // 过了
                .once(year: 2026, month: 2, day: 30, hour: 9, minute: 0),    // 没有这天
                .weekly(weekdayMask: 0, hour: 7, minute: 0),
                .weekly(weekdayMask: 0b1, hour: 7, minute: 0),
                .timer(minutes: 0),
                .timer(minutes: 1),
                .timer(minutes: 1440),
                .timer(minutes: 1441),
            ]
            for s in inputs {
                let cardSays = VoiceCard.serviceAccepts(s, now: h.clock, calendar: c)
                var serviceSays: Bool
                do {
                    _ = try await h.service.save(AlarmDraft(id: UUID(), schedule: s, task: "开会"), deadline: .app())
                    serviceSays = true
                } catch let e as AlarmServiceError where e == .invalid || e == .pastTime {
                    serviceSays = false
                }
                #expect(cardSays == serviceSays, "\(s)")
            }
        }

        @Test("保存返回没有闹钟权限：卡片关闭；其他失败留在卡片上")
        func submit() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.authorization = .denied
            #expect(await VoiceCardSubmit.run(h.once(minutesFromNow: 60), alarms: h.service) == .close)
            #expect(h.items.count == 1)                          // 记录留在库里

            let h2 = try Harness()
            try await h2.setUpVoices()
            h2.gateway.scheduleError = InjectedError()
            #expect(await VoiceCardSubmit.run(h2.once(minutesFromNow: 60), alarms: h2.service)
                    == .stay(AlarmServiceError.scheduleFailed.message))
            #expect(await VoiceCardSubmit.run(h2.timer(0), alarms: h2.service) == .stay(AlarmServiceError.invalid.message))
        }
    }
}

/// 排程写成 5.4 表里的写法（和 AguCore 的测试同一种写法）
func describe(_ schedule: DraftSchedule?) -> String {
    func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    switch schedule {
    case nil: return "无"
    case let .once(y, mo, d, h, mi)?: return "一次性 \(y)-\(two(mo))-\(two(d)) \(two(h)):\(two(mi))"
    case let .weekly(mask, h, mi)?:
        let names = Array("一二三四五六日").enumerated().filter { mask & (1 << $0.offset) != 0 }.map { String($0.element) }
        return "每周 \(names.joined()) \(two(h)):\(two(mi))"
    case let .timer(minutes)?: return "倒计时 \(minutes) 分钟"
    }
}
