import AguCore
import SwiftData
import SwiftUI

/// B1a 最简首页：系统样式的列表。正式界面在 B1b。
struct HomeView: View {
    let alarms: AlarmService
    @Query(sort: \AlarmItem.createdAt) private var items: [AlarmItem]
    @State private var creating = false
    @State private var editing: AlarmItem?
    @State private var errorText: String?
    /// 按住说话（B2）
    @State private var listening = ListeningSession.live()
    @State private var voiceCard: VoiceCard?
    @State private var prompt: VoicePrompt?
    /// 主按钮上方的一行短提示（没听清、按得太短、权限刚申请完），几秒后消失
    @State private var hint: String?

    private var live: [AlarmItem] {
        items.filter { $0.status != .ended }.sorted { a, b in
            if (a.kind == .timer) != (b.kind == .timer) { return a.kind == .timer }   // 倒计时置顶
            return (alarms.nextFire(of: a) ?? .distantFuture) < (alarms.nextFire(of: b) ?? .distantFuture)
        }
    }
    private var ended: [AlarmItem] { items.filter { $0.status == .ended } }

    var body: some View {
        List {
            statusSections
            Section {
                if live.isEmpty {
                    Text("按住下面的按钮，说一句「明早7点叫我起床」").foregroundStyle(.secondary)
                }
                ForEach(live) { item in
                    row(item)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if item.kind != .timer { editing = item }
                        }
                }
                .onDelete { offsets in delete(offsets.map { live[$0].id }) }
            }
            if !ended.isEmpty {
                Section("已结束") {
                    ForEach(ended) { row($0) }
                        .onDelete { offsets in delete(offsets.map { ended[$0].id }) }
                }
            }
        }
        // 聆听层盖在列表上、不拦触摸；主按钮在底部安全区里，全程同一个视图，不进列表（5.1）
        .overlay { ListeningOverlay(session: listening) }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let hint {
                    Text(hint).font(.subheadline).foregroundStyle(.secondary)
                }
                HoldToTalkButton(session: listening)
            }
            .padding(.top, 8)
            .background(.bar)
        }
        .onChange(of: listening.outcome) { _, outcome in handle(outcome) }
        // 短提示和聆听层状态读给 VoiceOver 用户听
        .onChange(of: hint) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
        // 聆听中的状态不播报（麦克风开着，旁白声会被录进去）；只播报收尾时的「正在识别…」，「可以说了」靠震动
        .onChange(of: listening.statusText) { _, text in
            if let text, listening.phase == .finishing { AccessibilityNotification.Announcement(text).post() }
        }
        .task { listening.prewarm() }
        .task(id: hint) {
            guard hint != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            hint = nil
        }
        .sheet(item: $voiceCard) { AlarmFormView(alarms: alarms, card: $0) }
        .alert(prompt?.title ?? "", isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } }),
               presenting: prompt) { p in
            switch p {
            case .unrecognized, .failed:
                Button("再说一次") { hint = "按住下面的按钮，再说一次" }
                Button("手动设") { creating = true }
                if case .unrecognized = p { Button("取消", role: .cancel) {} }
            case .denied:
                Button("去设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                Button("手动设") { creating = true }
                Button("取消", role: .cancel) {}
            case .unavailable:
                Button("手动设") { creating = true }
                Button("好", role: .cancel) {}
            }
        } message: { p in Text(p.message) }
        .navigationTitle(Greeting.text(hour: Calendar.current.component(.hour, from: Date()), nickname: alarms.profile.nickname))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { SettingsView(alarms: alarms) } label: { Image(systemName: "gearshape") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $creating) { AlarmFormView(alarms: alarms, item: nil) }
        .sheet(item: $editing) { AlarmFormView(alarms: alarms, item: $0) }
        .alert("没做成", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("好") {}
        } message: { Text(errorText ?? "") }
    }

    /// 一次聆听的结果 → 确认卡、提示或短提示（5.3）
    private func handle(_ outcome: ListeningOutcome?) {
        guard let outcome else { return }
        listening.outcome = nil
        switch outcome {
        case .heard(let text):
            let now = Date()
            let parsed = UtteranceParser.parse(text, context: ParseContext(now: now, timeZone: .current))
            if parsed.flags.contains(.unrecognized) {
                prompt = .unrecognized(text)
            } else {
                voiceCard = VoiceCard(parsed: parsed, utterance: text, now: now, calendar: AlarmFormView.calendar)
            }
        case .noSpeech: hint = "没听清，再按住说一次"
        case .tooShort: hint = "按住说话"
        case .permissionsReady: hint = "好了，再按住说一次"
        case .failed(let m): prompt = .failed(m)
        case .permissionDenied(let m): prompt = .denied(m)
        case .unavailable(let m): prompt = .unavailable(m)
        }
    }

    @ViewBuilder private var statusSections: some View {
        let status = alarms.status
        if status.authorization == .denied {
            Section {
                Label("闹钟权限没开，所有闹钟都不会响", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("去设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
        } else if status.authorization == .notDetermined {
            Section {
                Button("申请闹钟权限") { Task { await alarms.requestAuthorizationIfNeeded() } }
            }
        }
        if let banner = status.banner {
            Section {
                HStack {
                    Text(banner)
                    Spacer()
                    Button { status.banner = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                }
            }
        }
        if let problem = status.lastProblem {
            Section { Text(problem).foregroundStyle(.secondary) }
        }
    }

    private func row(_ item: AlarmItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Formatting.schedule(item)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if item.kind != .timer && item.status != .ended {
                    Toggle("开关", isOn: toggleBinding(item)).labelsHidden()
                    Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)   // 提示：点一下能改
                }
            }
            Text("「\(item.displayText)」").font(.body)
            if item.kind == .timer, item.status != .ended, let started = item.timerStartedAt {
                // 剩余时间用系统的计时文本，不自己每秒刷新（A23；圆环卡到 B1b）
                let fire = ClockFace.timerFireDate(startedAt: started, minutes: item.timerMinutes ?? 0)
                let now = Date()       // 只取一次，免得区间上下界倒置崩溃
                if fire > now {
                    Text("还剩 \(Text(timerInterval: now...fire, countsDown: true))")
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if let issue = Formatting.issue(item) {
                Text(issue).font(.footnote).foregroundStyle(item.status == .ended ? .secondary : Color.orange)
            }
            if let sound = Formatting.sound(item) {
                Text(sound).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .opacity(item.isEnabled || item.status == .ended ? 1 : 0.5)
    }

    private func toggleBinding(_ item: AlarmItem) -> Binding<Bool> {
        Binding(get: { item.isEnabled }, set: { on in
            let id = item.id
            Task {
                if on { await alarms.requestAuthorizationIfNeeded() }
                do { try await withBackgroundTask("开关闹钟") { try await alarms.setEnabled(id: id, on, deadline: .app()) } }
                catch { errorText = (error as? AlarmServiceError)?.message ?? "没做成，请再试一次" }
            }
        })
    }

    private func delete(_ ids: [UUID]) {
        Task {
            await withBackgroundTask("删除闹钟") {
                for id in ids { try? await alarms.delete(id: id) }
            }
        }
    }
}

/// 需要用户选一下的提示（5.3：没听懂、流错误、权限被拒、识别不可用）
enum VoicePrompt: Equatable {
    case unrecognized(String)
    case failed(String)
    case denied(String)
    case unavailable(String)

    var title: String {
        switch self {
        case .unrecognized: return "没听出要设闹钟"
        case .failed: return "这次没听成"
        case .denied: return "还不能听你说话"
        case .unavailable: return "现在没法识别说话"
        }
    }

    var message: String {
        switch self {
        case .unrecognized(let text): return "听到的是：「\(text)」"
        case .failed(let m): return m
        case .denied(let m): return m + "\n可以去设置里打开，或者用右上角的＋手动设。"
        case .unavailable(let m): return m
        }
    }
}
