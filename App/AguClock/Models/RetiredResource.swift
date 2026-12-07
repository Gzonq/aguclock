import Foundation
import SwiftData

/// 待回收（第 3.2 节）：这些资源已经不属于任何闹钟，等确认安全后回收。全项目唯一的「可恢复提交」机制。
@Model
final class RetiredResource {
    @Attribute(.unique) var id: UUID
    var systemAlarmID: UUID?
    var soundFileName: String?
    var recordingFile: String?
    var createdAt: Date

    init(systemAlarmID: UUID?, soundFileName: String? = nil, recordingFile: String? = nil, createdAt: Date) {
        self.id = UUID()
        self.systemAlarmID = systemAlarmID
        self.soundFileName = soundFileName
        self.recordingFile = recordingFile
        self.createdAt = createdAt
    }

    var isEmpty: Bool { systemAlarmID == nil && soundFileName == nil && recordingFile == nil }
}
