import Foundation
import SwiftData

/// 内置声音行的维护（3.3、7.3、7.6）。只改模型、不保存：由 AlarmService 在闸门里调用并保存。
///
/// - 系统声音按 engineVoiceRef 匹配；端侧预设按**显示名**匹配（名字是固定槽位，换参考音文件只更新 engineVoiceRef，id 不变）。
/// - 已有行保留 id；引擎这次没报的只标 unavailable，不删行；再出现标回 ready；新出现的才插入。
/// - ZipVoice 模型文件不全时预设引擎报空、某个参考音缺时不报那一个，对应的预设行就按同一条规则被标成 unavailable。
/// - 所有引擎的声音登记完之后才决定默认声音：还没有默认时，排第一的可用预设优先，其次最好的系统声音。已有默认的不动。
@MainActor
final class VoiceCatalog {
    /// 归目录维护的引擎种类。「我的声音」、云端克隆是用户建的行，不归这里管（引擎报空不代表它们没了）。
    static let builtinKinds: Set<String> = [SystemVoiceEngine.kind, PresetVoiceEngine.kind]

    /// 最近一次同步时设备上的系统声音，最好的在前
    private(set) var rankedSystemRefs: [String] = []

    /// voicesByKind：每个内置引擎这次报上来的声音（报空 = 一个都没有）
    func apply(_ voicesByKind: [String: [EngineVoice]], context: ModelContext, profile: UserProfile, now: Date) {
        var firstPreset: Voice?
        for (kind, voices) in voicesByKind where Self.builtinKinds.contains(kind) {
            let rows = apply(voices, kind: kind, byName: kind == PresetVoiceEngine.kind, context: context, now: now)
            if kind == SystemVoiceEngine.kind {
                rankedSystemRefs = voices.sorted { $0.rank < $1.rank }.map(\.ref)
            } else if kind == PresetVoiceEngine.kind, let best = voices.min(by: { $0.rank < $1.rank }) {
                firstPreset = rows[best.name]
            }
        }
        guard profile.defaultVoiceID == nil else { return }
        if let firstPreset {
            profile.defaultVoiceID = firstPreset.id
        } else if let best = bestSystemVoice(context: context) {
            profile.defaultVoiceID = best.id
        }
    }

    /// 一个引擎的行。返回「匹配键 → 行」。
    private func apply(_ voices: [EngineVoice], kind: String, byName: Bool, context: ModelContext, now: Date) -> [String: Voice] {
        let rows = (try? context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { $0.engineKindRaw == kind }))) ?? []
        let key: (Voice) -> String = byName ? { $0.name } : { $0.engineVoiceRef }
        var byKey = Dictionary(rows.map { (key($0), $0) }, uniquingKeysWith: { a, _ in a })
        let present = Set(voices.map { byName ? $0.name : $0.ref })

        for voice in voices {
            let k = byName ? voice.name : voice.ref
            if let row = byKey[k] {
                if !row.isReady { row.stateRaw = VoiceState.ready.rawValue }
                if row.engineVoiceRef != voice.ref { row.engineVoiceRef = voice.ref }   // 预设换了参考音文件
            } else {
                let row = Voice(name: voice.name, engineKindRaw: kind, engineVoiceRef: voice.ref, createdAt: now)
                context.insert(row)
                byKey[k] = row
            }
        }
        for row in rows where !present.contains(key(row)) && row.isReady {
            row.stateRaw = VoiceState.unavailable.rawValue
        }
        return byKey
    }

    /// 当前最佳的、可用的系统声音（兜底用）
    func bestSystemVoice(context: ModelContext) -> Voice? {
        let kind = SystemVoiceEngine.kind
        let rows = ((try? context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { $0.engineKindRaw == kind }))) ?? []).filter(\.isReady)
        for ref in rankedSystemRefs {
            if let row = rows.first(where: { $0.engineVoiceRef == ref }) { return row }
        }
        return rows.sorted { $0.createdAt < $1.createdAt }.first
    }
}
