import Foundation

/// 测试日志：存在 UserDefaults 里，重启手机后打开 App 还能看到之前做了什么。
@MainActor
final class TestLog: ObservableObject {
    static let shared = TestLog()
    private let key = "smoketest.log"
    @Published private(set) var lines: [String]

    private init() {
        lines = UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    func add(_ message: String) {
        let stamp = Self.formatter.string(from: Date())
        lines.insert("[\(stamp)] \(message)", at: 0)
        if lines.count > 300 { lines.removeLast(lines.count - 300) }
        UserDefaults.standard.set(lines, forKey: key)
    }

    func clear() {
        lines = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    nonisolated static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()
}
