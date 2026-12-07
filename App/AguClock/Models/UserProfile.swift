import Foundation
import SwiftData

/// 单行用户资料（第 3.4 节）。代码里没有任何默认称呼。API key 不在这里，只在 Keychain（B5）。
@Model
final class UserProfile {
    var nickname: String
    var hasOnboarded: Bool
    var defaultVoiceID: UUID?
    var bailianWorkspaceID: String?

    init() {
        nickname = ""
        hasOnboarded = false
    }
}
