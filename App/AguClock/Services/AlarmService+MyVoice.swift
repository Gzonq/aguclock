import AguCore
import Foundation
import SwiftData

/// 「我的声音」（7.7）：试听候选、落盘、重录、删除、启动清理、可用性。
/// 落盘和删除都进闸门（界面发起的包后台任务）；试听候选不进闸门。
extension AlarmService {
    /// 「我的声音」那一行（最多一行，用户录了样本才有）
    func myVoice() -> Voice? {
        let kind = ZipVoiceEngine.kind
        return (try? context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { $0.engineKindRaw == kind })))?.first
    }

    /// 试听还没落盘的候选样本（`tmp/agu/v<版本>-<uuid>.wav`）。**不进闸门**，和定时器赛跑，固定时限同 preview。
    /// 候选还没有 Voice 行，所以不经 makeRequest；同意的第二道检查是这里必须交来勾选同意的时间（第一道在界面）。
    func previewCandidate(sampleURL: URL, text: String, consentAt: Date) async throws -> URL {
        guard let engine = engines.engine(for: ZipVoiceEngine.kind) as? ZipVoiceEngine else { throw AlarmServiceError.voiceUnavailable }
        return try await previewRace(ZipVoiceEngine.kind) { try await engine.synthesize(text: text, sampleURL: sampleURL) }
    }

    /// 用户点「用这个声音」：新建或重录（7.7）。返回「我的声音」那一行的 id（界面要「设为默认」时用）。
    /// 顺序：① 候选复制成 `VoiceSamples/v<版本>-<新 uuid>.wav` ② 同一次保存里建或改那一行
    /// ③ 保存成功后删旧样本 ④ 对账（renderKey 里带着 engineVoiceRef，用它的旧铃声会被重新合成）。
    /// 第 ② 步失败 → 删掉第 ① 步的新文件，旧的原样。①③ 之间崩溃留下的文件由启动清理收拾。
    @discardableResult
    func saveMyVoice(candidate: URL, consentAt: Date) async throws -> UUID {
        let id = try await gate.run { () -> UUID in
            let fm = FileManager.default
            guard let version = MyVoiceScript.version(ofFileName: candidate.lastPathComponent),
                  MyVoiceScript.sentences[version] != nil, fm.fileExists(atPath: candidate.path) else {
                throw AlarmServiceError.sampleFailed
            }
            let newName = MyVoiceScript.newFileName(version: version)
            let newURL = self.store.sampleURL(newName)
            do {
                try fm.createDirectory(at: self.store.samplesDir, withIntermediateDirectories: true)
                try fm.copyItem(at: candidate, to: newURL)
            } catch {
                throw AlarmServiceError.sampleFailed
            }

            let row: Voice
            if let existing = self.myVoice() {
                row = existing
            } else {
                row = Voice(name: "我的声音", engineKindRaw: ZipVoiceEngine.kind, engineVoiceRef: newName, createdAt: self.now())
                self.context.insert(row)
            }
            let oldFile = row.sampleFile
            row.engineVoiceRef = newName
            row.sampleFile = newName
            row.consentAt = consentAt
            row.stateRaw = VoiceState.ready.rawValue
            self.refreshMyVoiceState()                       // 模型文件不全时同一次保存里就标 unavailable
            do {
                try self.commit()                            // 失败时已回滚：行和旧样本原样
            } catch {
                try? fm.removeItem(at: newURL)
                throw error
            }
            if let oldFile, oldFile != newName { try? fm.removeItem(at: self.store.sampleURL(oldFile)) }
            self.log.add(.myVoiceSaved)
            return row.id
        }
        requestReconcile()
        return id
    }

    /// 删除「我的声音」（7.7）。顺序：① 还是全局默认 → 抛错 ② 同一次保存里删这一行、
    /// 所有没结束的闹钟（包括关着的）里单独指定它的回到跟随默认 ③ 保存成功后删样本 ④ 对账。
    func deleteMyVoice() async throws {
        try await gate.run {
            guard let row = self.myVoice() else { return }
            guard self.profile.defaultVoiceID != row.id else { throw AlarmServiceError.voiceIsDefault }
            let id = row.id
            let file = row.sampleFile
            for item in self.allItems() where item.status != .ended && item.voiceID == id {
                item.voiceID = nil
            }
            self.context.delete(row)
            try self.commit()
            if let file { try? FileManager.default.removeItem(at: self.store.sampleURL(file)) }
            self.log.add(.myVoiceDeleted)
        }
        requestReconcile()
    }

    /// 启动时清一次无主样本（在闸门内）：`VoiceSamples/` 里不被任何 Voice 行引用的文件删掉。
    /// 读库失败时什么都不删。
    func cleanUpOrphanSamples() async {
        try? await gate.run {
            guard let voices = try? self.context.fetch(FetchDescriptor<Voice>()) else { return }
            var referenced = Set(voices.compactMap(\.sampleFile))
            for v in voices where Self.cloneKinds.contains(v.engineKindRaw) { referenced.insert(v.engineVoiceRef) }
            var removed = 0
            for name in self.store.sampleFiles() where !referenced.contains(name) {
                if (try? FileManager.default.removeItem(at: self.store.sampleURL(name))) != nil { removed += 1 }
            }
            if removed > 0 { self.log.add(.orphanSamplesRemoved, count: removed) }
        }
    }

    /// 「我的声音」的 5 个模型文件在不在（声音页决定显不显示录音入口）
    var myVoiceModelPresent: Bool {
        guard let engine = engines.engine(for: ZipVoiceEngine.kind) else { return false }
        return (engine as? ZipVoiceEngine)?.filesPresent ?? true
    }

    /// 「我的声音」为什么用不了（界面用）；能用时为 nil
    enum MyVoiceProblem: Equatable { case modelMissing, needsRerecord }

    func myVoiceProblem(_ row: Voice) -> MyVoiceProblem? {
        guard myVoiceModelPresent else { return .modelMissing }
        guard let file = row.sampleFile,
              ZipVoiceEngine.sampleStatus(fileName: file, in: store.samplesDir) == .ok else { return .needsRerecord }
        return nil
    }

    /// 可用 = 5 个模型文件逐个都在、样本文件在、样本版本认得（7.7）。只改模型不保存，由调用方在闸门里保存。
    func refreshMyVoiceState() {
        guard let row = myVoice() else { return }
        let state = myVoiceProblem(row) == nil ? VoiceState.ready : VoiceState.unavailable
        if row.stateRaw != state.rawValue { row.stateRaw = state.rawValue }
    }
}
