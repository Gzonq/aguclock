import Foundation
import SwiftData

/// 一个可选的声音（第 3.3 节）。系统声音和端侧预设行由 VoiceCatalog 维护。
@Model
final class Voice {
    @Attribute(.unique) var id: UUID
    var name: String
    var engineKindRaw: String       // system / localModel（端侧预设）/ localClone / cloudClone
    var engineVoiceRef: String      // 系统声音 identifier、端侧预设的说话人编号、克隆样本文件名或百炼 voice_id
    var stateRaw: String            // ready / unavailable / deploying / pendingDeletion
    var consentAt: Date?
    var sampleFile: String?
    var createdAt: Date

    init(name: String, engineKindRaw: String, engineVoiceRef: String, createdAt: Date) {
        self.id = UUID()
        self.name = name
        self.engineKindRaw = engineKindRaw
        self.engineVoiceRef = engineVoiceRef
        self.stateRaw = VoiceState.ready.rawValue
        self.createdAt = createdAt
    }
}

enum VoiceState: String { case ready, unavailable, deploying, pendingDeletion }

extension Voice {
    var isReady: Bool { stateRaw == VoiceState.ready.rawValue }
}
