import AguCore
import SwiftData
import SwiftUI

/// B1a 最简的新建和编辑表单（闹钟）。正式的 B 风格新建面板在 B1b。
/// B2 的语音确认卡也复用它（5.3）：传入 VoiceCard 时多出「你说」一行、预填、黄红标注和倒计时分支。
struct AlarmFormView: View {
    let alarms: AlarmService
    let item: AlarmItem?
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Voice.createdAt) private var voices: [Voice]

    @State private var draftID: UUID          // 草稿 id 生成一次，重试沿用
    @State private var weekly: Bool
    @State private var manualTimer = false     // 手动新建时选了「倒计时」（编辑时不出现：倒计时不能改）
    @State private var manualMinutes = 5
    @State private var date: Date
    @State private var weekdays: Set<Int>
    @State private var task: String
    @State private var useCustom: Bool
    @State private var custom: String
    @State private var voiceID: UUID?           // nil = 跟随默认
    @State private var saving = false
    @State private var errorText: String?
    @State private var dismissAfterError = false
    /// 语音确认卡的状态；nil = 手动新建或编辑
    @State private var card: VoiceCard?
    @State private var timeExpanded = false        // 时间没听到或不合法：自动展开时间选择
    @State private var durationExpanded = false
    @State private var pendingTime = Date()        // 还没选时间时滚轮上显示的值
    @State private var pendingMinutes = 15         // 还没选时长时滚轮上显示的值

    /// 语音之后的确认卡
    init(alarms: AlarmService, card: VoiceCard) {
        self.init(alarms: alarms, item: nil)
        _draftID = State(initialValue: card.id)
        _card = State(initialValue: card)
        _task = State(initialValue: card.task)
        _timeExpanded = State(initialValue: card.marks(now: Date(), calendar: Self.calendar)[.time]?.isError == true && card.kind != .timer)
        _durationExpanded = State(initialValue: card.kind == .timer && card.marks(now: Date(), calendar: Self.calendar)[.duration] != nil)
    }

    init(alarms: AlarmService, item: AlarmItem?) {
        self.alarms = alarms
        self.item = item
        let cal = Self.calendar
        _draftID = State(initialValue: item?.id ?? UUID())
        _weekly = State(initialValue: item?.kind == .weekly)
        var start = Date().addingTimeInterval(120)
        if let item, let h = item.hour, let m = item.minute {
            var c = cal.dateComponents([.year, .month, .day], from: Date())
            if item.kind == .once { c.year = item.year; c.month = item.month; c.day = item.day }
            c.hour = h; c.minute = m
            start = cal.date(from: c) ?? start
        }
        _date = State(initialValue: start)
        _weekdays = State(initialValue: Set((0..<7).filter { (item?.weekdayMask ?? 0) & (1 << $0) != 0 }))
        _task = State(initialValue: item?.task ?? "")
        _useCustom = State(initialValue: item?.sentenceModeRaw == "custom")
        _custom = State(initialValue: item?.customSentence ?? "")
        _voiceID = State(initialValue: item?.voiceID)
    }

    var body: some View {
        NavigationStack {
            // 卡片开着时每分钟重算一次：倒计时的「约 HH:mm」往后挪、过了的时间标红（5.3 第 6 条）
            TimelineView(.everyMinute) { _ in form(now: Date()) }
        }
        .interactiveDismissDisabled(saving)
    }

    private func form(now: Date) -> some View {
        Form {
            if let card {
                voiceSections(card, now: now)
            } else {
                manualSections
            }

            Section("事项") {
                TextField("比如：健身", text: $task)
            }
            Section("到点说的话") {
                Toggle("手写整句", isOn: $useCustom)
                if useCustom {
                    TextField("比如：快起床啦！（60 字以内，不能只有标点）", text: $custom)
                }
                Text("「\(preview)」").foregroundStyle(.secondary)
            }
            if !isRecordingAlarm {
                Section("声音") {
                    Picker("声音", selection: $voiceID) {
                        Text("跟随默认").tag(UUID?.none)
                        ForEach(selectableVoices) { v in Text(v.name).tag(UUID?.some(v.id)) }
                    }
                }
            }
        }
        .navigationTitle(card != nil ? "确认一下" : item == nil ? (manualTimer ? "新建倒计时" : "新建闹钟") : "编辑闹钟")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(card != nil ? "好，就这样" : "保存") { save() }.disabled(!isValid(now: now) || saving)
            }
        }
        .overlay {
            if saving {
                ProgressView("正在合成…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("没做成", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("好") { if dismissAfterError { dismiss() } }
        } message: { Text(errorText ?? "") }
    }

    // MARK: - 手动新建和编辑（B1a 原样）

    /// 手动表单的三种类型；倒计时只在新建时出现
    private enum ManualKind: Hashable { case once, weekly, timer }

    private var manualKind: Binding<ManualKind> {
        Binding(get: { manualTimer ? .timer : weekly ? .weekly : .once },
                set: { manualTimer = $0 == .timer; weekly = $0 == .weekly })
    }

    /// 倒计时的快捷时长（分钟）
    static let quickMinutes = [1, 3, 5, 10, 15, 20, 30, 60]

    @ViewBuilder private var manualSections: some View {
        Picker("类型", selection: manualKind) {
            Text("只响一次").tag(ManualKind.once)
            Text("每周重复").tag(ManualKind.weekly)
            if item == nil { Text("倒计时").tag(ManualKind.timer) }
        }
        .pickerStyle(.segmented)

        if manualTimer {
            Section("多久以后") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 8) {
                    ForEach(Self.quickMinutes, id: \.self) { m in
                        Button(m < 60 ? "\(m) 分钟" : "1 小时") { manualMinutes = m }
                            .buttonStyle(.bordered)
                            .tint(manualMinutes == m ? .accentColor : .gray)
                    }
                }
                HStack(spacing: 0) {
                    Picker("小时", selection: Binding(get: { manualMinutes / 60 },
                                                      set: { manualMinutes = $0 * 60 + manualMinutes % 60 })) {
                        ForEach(0...24, id: \.self) { Text("\($0) 小时").tag($0) }
                    }
                    Picker("分钟", selection: Binding(get: { manualMinutes % 60 },
                                                      set: { manualMinutes = manualMinutes / 60 * 60 + $0 })) {
                        ForEach(0...59, id: \.self) { Text("\($0) 分钟").tag($0) }
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 120)
            }
        } else if weekly {
            DatePicker("时间", selection: $date, displayedComponents: .hourAndMinute)
            weekdayButtons(isOn: { weekdays.contains($0) }) { i in
                if weekdays.contains(i) { weekdays.remove(i) } else { weekdays.insert(i) }
            }
        } else {
            DatePicker("时间", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
        }
    }

    private func weekdayButtons(isOn: @escaping (Int) -> Bool, toggle: @escaping (Int) -> Void) -> some View {
        HStack {
            ForEach(0..<7, id: \.self) { i in
                Button(Formatting.weekdayChars[i]) { toggle(i) }
                    .buttonStyle(.bordered)
                    .tint(isOn(i) ? .accentColor : .gray)
            }
        }
    }

    // MARK: - 语音确认卡（5.3）

    @ViewBuilder private func voiceSections(_ card: VoiceCard, now: Date) -> some View {
        let cal = Self.calendar
        let marks = card.marks(now: now, calendar: cal)
        Section {
            // 听到的原话，方便看出是听错还是解析错
            Text("你说：「\(card.utterance)」").font(.footnote).foregroundStyle(.secondary)
        }
        if card.kind == .timer {
            Section("多久以后") {
                if let line = card.timerLine(now: now) { Text(line).monospacedDigit() }
                if durationExpanded {
                    HStack(spacing: 0) {
                        Picker("小时", selection: durationBinding(hours: true)) {
                            ForEach(0...24, id: \.self) { Text("\($0) 小时").tag($0) }
                        }
                        Picker("分钟", selection: durationBinding(hours: false)) {
                            ForEach(0...59, id: \.self) { Text("\($0) 分钟").tag($0) }
                        }
                    }
                    .pickerStyle(.wheel)
                    if card.timerMinutes == nil {
                        Button("就用这个时长") { self.card?.setTimerMinutes(pendingMinutes) }
                    }
                } else {
                    Button("改时长") { durationExpanded = true }
                }
                markText(marks[.duration])
            }
            .listRowBackground(rowBackground(marks[.duration]))
        } else {
            Picker("类型", selection: Binding(get: { card.kind == .weekly },
                                            set: { self.card?.kind = $0 ? .weekly : .once })) {
                Text("只响一次").tag(false)
                Text("每周重复").tag(true)
            }
            .pickerStyle(.segmented)

            if card.kind == .weekly {
                Section {
                    weekdayButtons(isOn: { card.weekdayMask & (1 << $0) != 0 }) { i in
                        self.card?.setWeekdays(card.weekdayMask ^ (1 << i))
                    }
                    markText(marks[.weekdays])
                }
                .listRowBackground(rowBackground(marks[.weekdays]))
            } else {
                Section {
                    dateRow(card, now: now)
                    markText(marks[.date])
                }
                .listRowBackground(rowBackground(marks[.date]))
            }
            Section {
                timeRow(card)
                markText(marks[.time])
            }
            .listRowBackground(rowBackground(marks[.time]))
        }
    }

    @ViewBuilder private func dateRow(_ card: VoiceCard, now: Date) -> some View {
        let cal = Self.calendar
        if let day = card.day(now: now, calendar: cal) {
            DatePicker("日期", selection: Binding(get: { Self.date(of: day) }, set: { self.card?.setDay(Self.day(of: $0)) }),
                       in: cal.startOfDay(for: now)..., displayedComponents: .date)
        } else if card.dateFollowsClock {
            LabeledContent("日期", value: "选好时间后自动定")
        } else {
            // 空着的日期必须亲手选（不合法、或原来说的日子已经过了）
            Button("选日期（先填今天，再改）") { self.card?.setDay(VoiceCard.today(now, cal)) }
        }
    }

    @ViewBuilder private func timeRow(_ card: VoiceCard) -> some View {
        let binding = Binding<Date>(
            get: { card.time.map { Self.date(of: VoiceCard.today(Date(), Self.calendar), $0) } ?? pendingTime },
            set: { self.card?.setTime(Self.clock(of: $0)) })
        if timeExpanded {
            DatePicker("时间", selection: binding, displayedComponents: .hourAndMinute).datePickerStyle(.wheel)
            if card.time == nil {
                Button("就用这个时间") { self.card?.setTime(Self.clock(of: pendingTime)) }
            }
        } else {
            DatePicker("时间", selection: binding, displayedComponents: .hourAndMinute)
        }
    }

    private func durationBinding(hours: Bool) -> Binding<Int> {
        Binding(get: {
            let total = card?.timerMinutes ?? pendingMinutes
            return hours ? total / 60 : total % 60
        }, set: { v in
            let total = card?.timerMinutes ?? pendingMinutes
            self.card?.setTimerMinutes(hours ? v * 60 + total % 60 : total / 60 * 60 + v)
        })
    }

    @ViewBuilder private func markText(_ mark: VoiceCard.Mark?) -> some View {
        switch mark {
        case .warn(let t)?: Text(t).font(.footnote).foregroundStyle(Theme.warnText)
        case .error(let t)?: Text(t).font(.footnote).foregroundStyle(Theme.danger)
        case nil: EmptyView()
        }
    }

    /// 猜的栏底色标黄；红的只用红字（不能只靠颜色：标注本身就是文字）
    private func rowBackground(_ mark: VoiceCard.Mark?) -> Color? {
        if case .warn? = mark { return Theme.warnBg }
        return nil
    }

    private static func date(of day: VoiceCard.Day, _ time: VoiceCard.Clock = .init(hour: 12, minute: 0)) -> Date {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: time.hour, minute: time.minute)) ?? Date()
    }

    private static func day(of date: Date) -> VoiceCard.Day { VoiceCard.today(date, calendar) }

    private static func clock(of date: Date) -> VoiceCard.Clock {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return .init(hour: c.hour ?? 0, minute: c.minute ?? 0)
    }

    /// 钟面时间固定按公历 + 当前时区取（用户系统日历可能不是公历）
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    /// 排程：语音卡由 VoiceCard 给（缺项时为 nil），手动表单由滚轮给
    private func schedule(now: Date) -> DraftSchedule? {
        if let card { return card.schedule(now: now, calendar: Self.calendar) }
        if manualTimer { return .timer(minutes: manualMinutes) }
        let c = Self.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return weekly
            ? .weekly(weekdayMask: weekdays.reduce(0) { $0 | (1 << $1) }, hour: c.hour!, minute: c.minute!)
            : .once(year: c.year!, month: c.month!, day: c.day!, hour: c.hour!, minute: c.minute!)
    }

    private func draft(now: Date) -> AlarmDraft? {
        guard let schedule = schedule(now: now) else { return nil }
        var d = AlarmDraft(id: draftID, schedule: schedule, task: task)
        d.sentence = useCustom ? .custom(custom) : .template
        d.sound = voiceID.map { .voice($0) } ?? .defaultVoice
        if let item {
            // 编辑时称呼沿用原来的（改单个闹钟的称呼在 B1b）；原声闹钟的声音不在这里改（B3'b）
            let old = AlarmConfig(item: item)
            d.nickname = old.nickname
            if old.isRecording { d.sound = .recording(nil) }
        }
        return d
    }

    private var isRecordingAlarm: Bool { item?.soundKindRaw == "recording" }

    /// 可选的声音：可用的预设（按 PresetVoices 顺序）在前，系统声音在后；当前选中的即使不可用也列出来
    private var selectableVoices: [Voice] {
        VoiceList.ordered(voices).filter { $0.isReady || $0.id == voiceID }
    }

    private var preview: String {
        guard let d = draft(now: Date()) else { return "选好时间后显示" }
        return AlarmConfig(draft: d, existingRecording: nil).phrase(globalNickname: alarms.profile.nickname).display
    }

    private func isValid(now: Date) -> Bool {
        if useCustom {
            let t = custom.trimmingCharacters(in: .whitespacesAndNewlines)
            if !AlarmConfig.hasSpeakableContent(t) || t.count > 60 { return false }
        }
        if let card { return card.canSave(now: now, calendar: Self.calendar) }
        if manualTimer { return (1...1440).contains(manualMinutes) }
        return weekly ? !weekdays.isEmpty : date > Date().addingTimeInterval(AlarmService.minimumLead)
    }

    private func save() {
        guard let d = draft(now: Date()) else { return }
        saving = true
        Task {
            defer { saving = false }
            if card != nil {
                // 语音卡：没有闹钟权限时照样关掉（记录已留在库里，首页显示原因和去设置）
                switch await VoiceCardSubmit.run(d, alarms: alarms) {
                case .close: dismiss()
                case .stay(let message): errorText = message
                }
                return
            }
            do {
                _ = try await withBackgroundTask("保存闹钟") { try await alarms.saveFromApp(d) }
                dismiss()
            } catch let e as AlarmServiceError {
                dismissAfterError = e == .notAuthorized      // 没权限时记录已保存，关掉表单
                errorText = e.message
            } catch {
                errorText = "没做成，请再试一次"
            }
        }
    }
}
