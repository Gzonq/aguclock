import AguCore
import Foundation

/// 语音之后的确认卡的状态（5.3）。纯值类型：预填、各栏标注、主按钮能不能点、生成的排程，都由它算，单测表驱动。
/// 界面复用 AlarmFormView，只负责把这里的状态画出来、把用户的修改交回来。
struct VoiceCard: Identifiable, Equatable {
    enum Kind: Equatable { case once, weekly, timer }
    enum Field: Hashable { case date, time, weekdays, duration }
    enum Mark: Equatable {
        case warn(String)
        case error(String)
        var isError: Bool { if case .error = self { return true }; return false }
    }
    struct Day: Equatable, Comparable {
        var year: Int, month: Int, day: Int
        static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
    }
    struct Clock: Equatable { var hour: Int, minute: Int }

    static let durationMessage = "倒计时按分钟设，最短 1 分钟，最长 24 小时"

    /// 草稿 id：卡片开着期间不变，保存失败后再点用的还是它（9.5）
    let id: UUID
    /// 听到的原话
    let utterance: String
    let flags: Set<ParseFlag>
    var kind: Kind
    /// 解析出来的类型：用户切换类型后，「猜的日期 / 猜的星期」的黄标只留在原来那种类型上
    private let parsedKind: Kind
    /// 一次性的日期。日期跟着钟点走时这里不用，见 day(now:)
    private(set) var day: Day?
    private(set) var time: Clock?
    private(set) var weekdayMask: Int
    private(set) var timerMinutes: Int?
    var task: String
    /// 日期跟着钟点走（用户没明说日期、也没亲手选过）
    private(set) var dateFollowsClock: Bool
    /// 用户亲手改过的栏：去掉解析器给的标注
    private(set) var touched: Set<Field> = []
    /// `.invalidDateTime` 时空着的栏：必须亲手选过才解禁
    private let invalidFields: Set<Field>
    /// `.pastTime` 时原来说的时刻，「原来说的是 12月4日 09:00，已经过了」
    private let pastOriginal: String?

    init(parsed: ParsedAlarm, utterance: String, now: Date, calendar: Calendar, id: UUID = UUID()) {
        self.id = id
        self.utterance = utterance
        flags = parsed.flags
        let p = parsed.parts
        task = parsed.task ?? ""
        weekdayMask = p.weekdayMask ?? 0
        if p.timerMinutes != nil || parsed.flags.contains(.durationOutOfRange) {
            kind = .timer
            timerMinutes = p.timerMinutes.flatMap { (1...1440).contains($0) ? $0 : nil }
        } else if p.weekdayMask != nil {
            kind = .weekly
        } else {
            kind = .once
        }
        parsedKind = kind
        if let h = p.hour, let m = p.minute { time = Clock(hour: h, minute: m) }
        var parsedDay: Day?
        if let y = p.year, let mo = p.month, let d = p.day { parsedDay = Day(year: y, month: mo, day: d) }

        var invalid = Set<Field>()
        if parsed.flags.contains(.invalidDateTime) {
            if time == nil { invalid.insert(.time) }
            if parsedDay == nil, kind == .once { invalid.insert(.date) }
        }
        invalidFields = invalid
        // 没明说日期才跟着钟点走；不合法时空着的日期不许自动补（5.3 第 2 条）
        dateFollowsClock = !p.dateIsExplicit && !parsed.flags.contains(.invalidDateTime) && !parsed.flags.contains(.pastTime)

        var past: String?
        if parsed.flags.contains(.pastTime), let d = parsedDay, let t = time {
            past = "原来说的是 \(d.month)月\(d.day)日 \(Formatting.hhmm(t.hour, t.minute))，已经过了"
            // 选择器限定了不能早于今天，过去的日期不塞进去
            if d < Self.today(now, calendar) { parsedDay = nil }
        }
        pastOriginal = past
        day = dateFollowsClock ? nil : parsedDay
    }

    // MARK: - 用户的修改

    mutating func setTime(_ c: Clock) {
        time = c
        touched.insert(.time)
    }

    /// 亲手选过日期之后按「明说了」处理
    mutating func setDay(_ d: Day) {
        day = d
        dateFollowsClock = false
        touched.insert(.date)
    }

    mutating func setWeekdays(_ mask: Int) {
        weekdayMask = mask
        touched.insert(.weekdays)
    }

    mutating func setTimerMinutes(_ minutes: Int) {
        timerMinutes = minutes
        touched.insert(.duration)
    }

    // MARK: - 推导

    /// 一次性闹钟实际用的日期：跟着钟点走时是「下一个该钟点」所在的那天
    func day(now: Date, calendar: Calendar) -> Day? {
        guard dateFollowsClock else { return day }
        guard let time else { return nil }
        let today = Self.today(now, calendar)
        if let fire = Self.fire(today, time, calendar), fire > now.addingTimeInterval(AlarmService.minimumLead) { return today }
        return Self.adding(1, to: today, calendar)
    }

    /// 各栏的标注。规矩：同一栏既该红又该黄显示红的；用户亲手改过的栏去掉解析器给的标注
    func marks(now: Date, calendar: Calendar) -> [Field: Mark] {
        var m: [Field: Mark] = [:]
        func untouched(_ f: Field) -> Bool { !touched.contains(f) }

        // 黄：猜的
        if flags.contains(.ampmGuessed), untouched(.time), let t = time {
            m[.time] = .warn("我猜是\(Self.periodName(t.hour))，点时间可改")
        }
        if flags.contains(.timeGuessed), untouched(.time), let t = time {
            m[.time] = .warn("没听到几点，先填了 \(t.hour):\(String(format: "%02d", t.minute))")
        }
        if flags.contains(.dateGuessed), kind == parsedKind {
            if kind == .weekly, untouched(.weekdays) {
                m[.weekdays] = .warn("星期是按听到的数字猜的，核对一下")
            } else if kind == .once, untouched(.date), let d = day(now: now, calendar: calendar) {
                m[.date] = .warn("猜的日期：\(Self.fullDate(d, now: now, calendar: calendar))，核对一下")
            }
        }

        // 红：缺的、不合法的、过了的
        switch kind {
        case .once, .weekly:
            if time == nil {
                m[.time] = .error(invalidFields.contains(.time) ? "没有这个时间，请重新选" : "没听到几点，请选一个时间")
            }
            if kind == .once {
                if invalidFields.contains(.date), untouched(.date) {
                    m[.date] = .error("没有这个日期，请重新选")
                } else if let pastOriginal, untouched(.date), day == nil {
                    m[.date] = .error(pastOriginal + "，请重新选日期")
                }
                if time != nil, m[.time]?.isError != true, let d = day(now: now, calendar: calendar),
                   let t = time, let fire = Self.fire(d, t, calendar), fire <= now.addingTimeInterval(AlarmService.minimumLead) {
                    // 明说了日期的不自动改日期，只标红
                    let text = (pastOriginal != nil && untouched(.time) && untouched(.date)) ? pastOriginal! : "这个时间已经过了"
                    m[.time] = .error(text)
                }
            }
        case .timer:
            if timerMinutes.map({ !(1...1440).contains($0) }) ?? true {
                m[.duration] = .error(Self.durationMessage)
            }
        }
        return m
    }

    /// 主按钮能不能点（5.3 第 4 条），和 AlarmService 的校验一致
    func canSave(now: Date, calendar: Calendar) -> Bool {
        guard !marks(now: now, calendar: calendar).values.contains(where: \.isError) else { return false }
        return schedule(now: now, calendar: calendar).map { Self.serviceAccepts($0, now: now, calendar: calendar) } ?? false
    }

    /// 生成的排程；缺项时为 nil
    func schedule(now: Date, calendar: Calendar) -> DraftSchedule? {
        switch kind {
        case .timer:
            return timerMinutes.map { .timer(minutes: $0) }
        case .weekly:
            guard let time else { return nil }
            return .weekly(weekdayMask: weekdayMask, hour: time.hour, minute: time.minute)
        case .once:
            guard let time, let d = day(now: now, calendar: calendar) else { return nil }
            return .once(year: d.year, month: d.month, day: d.day, hour: time.hour, minute: time.minute)
        }
    }

    /// 和 AlarmService.validate 同样的口径：星期不空、时长 1 到 1440、一次性晚于「现在 + 5 秒」
    static func serviceAccepts(_ s: DraftSchedule, now: Date, calendar: Calendar) -> Bool {
        switch s {
        case let .weekly(mask, h, mi):
            return mask & 0x7F != 0 && (0...23).contains(h) && (0...59).contains(mi)
        case let .timer(minutes):
            return (1...1440).contains(minutes)
        case let .once(y, mo, d, h, mi):
            guard let fire = ClockFace.date(year: y, month: mo, day: d, hour: h, minute: mi, calendar: calendar) else { return false }
            return fire > now.addingTimeInterval(AlarmService.minimumLead)
        }
    }

    /// 倒计时一行：「倒计时 · 15分钟后（约 10:15）响一次」。卡片开着时随时间刷新
    func timerLine(now: Date) -> String? {
        guard kind == .timer, let minutes = timerMinutes, (1...1440).contains(minutes) else { return nil }
        let fire = ClockFace.timerFireDate(startedAt: now, minutes: minutes)
        return "倒计时 · \(Self.durationText(minutes))后（约 \(Formatting.time(fire))）响一次"
    }

    // MARK: - 小工具

    static func durationText(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m)分钟" }
        return m == 0 ? "\(h)小时" : "\(h)小时\(m)分钟"
    }

    static func periodName(_ hour: Int) -> String {
        switch hour {
        case 0..<12: return "上午"
        case 12: return "中午"
        case 13..<18: return "下午"
        default: return "晚上"
        }
    }

    /// 写出完整日期，不在今年的带年份：「1月3日 周日」「2028年2月29日 周二」
    static func fullDate(_ d: Day, now: Date, calendar: Calendar) -> String {
        let year = d.year == calendar.component(.year, from: now) ? "" : "\(d.year)年"
        var weekday = ""
        if let date = calendar.date(from: DateComponents(year: d.year, month: d.month, day: d.day)) {
            weekday = " 周" + Formatting.weekdayChars[(calendar.component(.weekday, from: date) + 5) % 7]
        }
        return "\(year)\(d.month)月\(d.day)日\(weekday)"
    }

    static func today(_ now: Date, _ calendar: Calendar) -> Day {
        let c = calendar.dateComponents([.year, .month, .day], from: now)
        return Day(year: c.year!, month: c.month!, day: c.day!)
    }

    static func adding(_ n: Int, to d: Day, _ calendar: Calendar) -> Day {
        let start = calendar.date(from: DateComponents(year: d.year, month: d.month, day: d.day))!
        return today(calendar.date(byAdding: .day, value: n, to: start)!, calendar)
    }

    static func fire(_ d: Day, _ t: Clock, _ calendar: Calendar) -> Date? {
        ClockFace.date(year: d.year, month: d.month, day: d.day, hour: t.hour, minute: t.minute, calendar: calendar)
    }
}

/// 确认卡的保存（5.3 第 7 条）：沿用后台任务包装的 saveFromApp。
/// 返回「没有闹钟权限」时卡片照样关掉，不让用户停在卡片上反复点；其他失败留在卡片上显示原因。
enum VoiceCardSubmit {
    enum Result: Equatable { case close, stay(String) }

    @MainActor
    static func run(_ draft: AlarmDraft, alarms: AlarmService) async -> Result {
        do {
            _ = try await withBackgroundTask("保存闹钟") { try await alarms.saveFromApp(draft) }
            return .close
        } catch let e as AlarmServiceError {
            return e == .notAuthorized ? .close : .stay(e.message)
        } catch {
            return .stay("没做成，请再试一次")
        }
    }
}
