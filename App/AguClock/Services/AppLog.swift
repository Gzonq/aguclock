import Foundation

/// 持久化本地日志（第 4.8 节），只在调试页可见。
/// **字段白名单**由接口形状保证：事件名是固定枚举，其余只收 id、引擎种类、耗时、数量、错误 domain/code。
/// 不收任何自由文本：原话、句子、称呼、事项、URL、key 都进不来。
@MainActor
final class AppLog {
    enum Event: String {
        case launch, createdFromApp, createdFromSiri, createdFromShortcut, createFailed, edited, editFailed, deleted, toggled, toggleFailed
        case scheduled, scheduleFailed, synthFailed, synthTimeout, finalizeFailed, usedSystemVoice, usedDefaultRingtone
        case retiredDone, retiredKept, cancelFailed, stopFailed, fileDeleteFailed
        case reconcileStart, reconcileEnd, reconcileAborted, reconcileItemFailed, archivedFired, archivedExpired, timerEnded
        case keepsOldTime, firedButStillListed, timeZoneReschedule, voiceRefreshed, replaceSkipped, replaceFailed
        case unknownAlarms, purgedEnded, saveFailed, voicesSynced, debugAction
        case synthOK, modelReleased
        case cannotSpeak, myVoiceSaved, myVoiceDeleted, orphanSamplesRemoved
    }

    private let defaults: UserDefaults
    private let key = "agu.applog"
    private let limit = 500
    private(set) var lines: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lines = defaults.stringArray(forKey: key) ?? []
    }

    func add(_ event: Event, alarm: UUID? = nil, system: UUID? = nil, engine: String? = nil,
             ms: Int? = nil, loadMs: Int? = nil, count: Int? = nil, error: Error? = nil) {
        var parts = ["[\(Self.formatter.string(from: Date()))]", event.rawValue]
        if let alarm { parts.append("alarm=\(alarm.uuidString.prefix(8))") }
        if let system { parts.append("sys=\(system.uuidString.prefix(8))") }
        if let engine { parts.append("engine=\(engine)") }
        if let ms { parts.append("ms=\(ms)") }
        if let loadMs { parts.append("loadMs=\(loadMs)") }
        if let count { parts.append("n=\(count)") }
        if let error {
            let ns = error as NSError
            parts.append("err=\(ns.domain)#\(ns.code)")
        }
        lines.insert(parts.joined(separator: " "), at: 0)
        if lines.count > limit { lines.removeLast(lines.count - limit) }
        defaults.set(lines, forKey: key)
    }

    func clear() {
        lines = []
        defaults.removeObject(forKey: key)
    }

    nonisolated static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()
}
