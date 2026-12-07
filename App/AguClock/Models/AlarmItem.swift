import Foundation
import SwiftData

/// 一个闹钟或倒计时（第 3.1 节）。只有 AlarmService 能改它；界面只读。
@Model
final class AlarmItem {
    @Attribute(.unique) var id: UUID
    var kindRaw: String                 // once / weekly / timer
    var year: Int?
    var month: Int?
    var day: Int?
    var hour: Int?
    var minute: Int?
    var weekdayMask: Int                // 仅 weekly：bit0=周一 … bit6=周日
    var timerMinutes: Int?
    var timerStartedAt: Date?
    var task: String?
    var nicknameModeRaw: String         // inherit / custom
    var nicknameCustom: String?
    var sentenceModeRaw: String         // template / custom
    var customSentence: String?
    var displayText: String
    var spokenText: String
    var soundKindRaw: String            // voice / recording
    var voiceID: UUID?                  // nil = 跟随全局默认
    var recordingFile: String?
    var soundFileName: String?          // nil = 系统默认铃声
    var renderKey: String?              // 明文，见 3.1
    var voiceFallback: Bool
    var systemAlarmID: UUID?
    var scheduledFireDate: Date?
    var isEnabled: Bool
    var statusRaw: String               // pending / active / ended
    var endReasonRaw: String?           // fired / expired
    var issueRaw: String?               // notAuthorized / notScheduled / recordingMissing / keepsOldTime / voiceCannotSpeak
    var createdAt: Date

    init(id: UUID, createdAt: Date) {
        self.id = id
        self.kindRaw = AlarmKind.once.rawValue
        self.weekdayMask = 0
        self.nicknameModeRaw = "inherit"
        self.sentenceModeRaw = "template"
        self.displayText = ""
        self.spokenText = ""
        self.soundKindRaw = "voice"
        self.voiceFallback = false
        self.isEnabled = true
        self.statusRaw = AlarmStatus.pending.rawValue
        self.createdAt = createdAt
    }
}

enum AlarmKind: String { case once, weekly, timer }
enum AlarmStatus: String { case pending, active, ended }
enum EndReason: String { case fired, expired }
enum AlarmIssue: String { case notAuthorized, notScheduled, recordingMissing, keepsOldTime, voiceCannotSpeak }

extension AlarmItem {
    var kind: AlarmKind { AlarmKind(rawValue: kindRaw) ?? .once }
    var status: AlarmStatus {
        get { AlarmStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }
    var issue: AlarmIssue? {
        get { issueRaw.flatMap(AlarmIssue.init(rawValue:)) }
        set { issueRaw = newValue?.rawValue }
    }
    var endReason: EndReason? { endReasonRaw.flatMap(EndReason.init(rawValue:)) }
    /// once 和 timer 都用 `.fixed`，下文统称「一次性的」
    var isOneShot: Bool { kind != .weekly }
}
