/// 首页顶部问候语，随当前时间变化（UI 决定：早上好 / 下午好 / 晚上好）。
import Foundation
public enum Greeting {
    /// - Parameter hour: 0...23 的本地小时
    public static func text(hour: Int) -> String {
        switch hour {
        case 5..<12: return "早上好"
        case 12..<18: return "下午好"
        default: return "晚上好"
        }
    }

    /// 带称呼的问候；称呼为空（或全是空白）时只显示问候。
    public static func text(hour: Int, nickname: String) -> String {
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = text(hour: hour)
        return name.isEmpty ? base : "\(base)，\(name)"
    }
}
