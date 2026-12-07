import SwiftData
import SwiftUI

/// B1a 的设置：称呼、闹钟权限、待回收与未知预约两行提示、说明、调试入口。
struct SettingsView: View {
    let alarms: AlarmService
    @State private var nickname: String
    @State private var confirmClean = false
    @Query private var profiles: [UserProfile]
    @Query private var voices: [Voice]

    init(alarms: AlarmService) {
        self.alarms = alarms
        _nickname = State(initialValue: alarms.profile.nickname)
    }

    var body: some View {
        let status = alarms.status
        Form {
            Section("称呼") {
                TextField("我该怎么称呼你？（可留空）", text: $nickname)
                Button("保存称呼") { Task { try? await alarms.setNickname(nickname) } }
                    .disabled(nickname == alarms.profile.nickname)
            }
            Section("声音") {
                NavigationLink("默认声音：\(voices.first { $0.id == profiles.first?.defaultVoiceID }?.name ?? "未选")") {
                    VoicesView(alarms: alarms)
                }
            }
            Section("闹钟权限") {
                switch status.authorization {
                case .authorized: Text("已允许")
                case .notDetermined:
                    Button("申请闹钟权限") { Task { await alarms.requestAuthorizationIfNeeded() } }
                case .denied:
                    Text("没开，所有闹钟都不会响")
                    Button("去设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
            if status.retiredPendingCount > 0 {
                Section {
                    Text("有 \(status.retiredPendingCount) 个旧闹钟还没撤掉")
                    Button("重试") { alarms.requestReconcile() }
                }
            }
            if !status.unknownAlarmIDs.isEmpty {
                Section {
                    Text("系统里有 \(status.unknownAlarmIDs.count) 个不认识的闹钟")
                    Button("清理", role: .destructive) { confirmClean = true }
                }
            }
            Section("说明") {
                Text("别把本 App 设成「隐藏」或「需要面容 ID」，否则闹钟不会响")
                Text("出差换了时区，请打开一次 App")
            }
            Section("关于") {
                NavigationLink("开源许可与致谢") { LicensesView() }
            }
            #if DEBUG
            Section {
                NavigationLink("调试（仅 Debug 构建）") { DebugView(alarms: alarms) }
            }
            #endif
        }
        .navigationTitle("设置")
        .confirmationDialog("这些闹钟不是本 App 现在记着的，清理后它们不会再响。确定清理？",
                            isPresented: $confirmClean, titleVisibility: .visible) {
            Button("清理", role: .destructive) { Task { await alarms.cleanUpUnknownAlarms() } }
        }
    }
}
