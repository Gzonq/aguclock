import AguCore
import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import AguClock

/// 一个临时的预设参考音目录：PresetVoices 的四个文件（24kHz 单声道正弦波），可指定缺哪几个
struct FakePresetsDir {
    let url: URL
    init(missing: Set<String> = []) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("agu-presets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for p in PresetVoices.all where !missing.contains(p.file) { _ = try SampleFile.make(in: url, name: p.file, seconds: 4) }
    }
    func remove(_ file: String) throws { try FileManager.default.removeItem(at: url.appendingPathComponent(file)) }
}

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("agu-ptmp-\(UUID().uuidString)")
}

private func files(in dir: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }
}

/// 收集 ZipVoice 引擎的日志回调（任意线程）
final class ZipLogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [ZipVoiceEngine.LogEntry] = []
    func add(_ e: ZipVoiceEngine.LogEntry) { lock.withLock { entries.append(e) } }
    var okCount: Int {
        lock.withLock { entries.filter { if case .synthOK = $0 { return true }; return false }.count }
    }
    var firstLoadMs: Int? {
        lock.withLock {
            for e in entries { if case let .synthOK(_, load) = e { return load } }
            return nil
        }
    }
}

// MARK: - 引擎本身

extension ServiceTests {
    @MainActor @Suite("端侧预设引擎（ZipVoice + 参考声音）", .timeLimit(.minutes(1)))
    struct PresetEngine {
        private struct Rig {
            let engine: PresetVoiceEngine
            let zip: ZipVoiceEngine
            let runtime: FakeZipVoiceRuntime
            let presets: FakePresetsDir
            let zipDir: FakeZipModelDir
            let tmp: URL
        }

        private func make(missing: Set<String> = [], runtime: FakeZipVoiceRuntime = FakeZipVoiceRuntime(),
                          onLog: @escaping @Sendable (ZipVoiceEngine.LogEntry) -> Void = { _ in }) throws -> Rig {
            let tmp = tempDir()
            let zipDir = try FakeZipModelDir()
            let zip = ZipVoiceEngine(modelDir: zipDir.url, samplesDir: tempDir(), tempDir: tmp, runtime: runtime,
                                     queue: LocalModelQueue(), onLog: onLog)
            let presets = try FakePresetsDir(missing: missing)
            return Rig(engine: PresetVoiceEngine(presetsDir: presets.url, zipVoice: zip), zip: zip, runtime: runtime,
                       presets: presets, zipDir: zipDir, tmp: tmp)
        }

        @Test("模型和四个参考音都在：报四个预设，顺序和文件名来自 PresetVoices")
        func presetsWhenFilesPresent() async throws {
            let voices = await (try make()).engine.builtinVoices()
            #expect(voices.map(\.name) == ["御姐", "萝莉", "青年", "中年"])
            #expect(voices.map(\.ref) == ["yujie.wav", "loli.wav", "qingnian.wav", "zhongnian.wav"])
            #expect(voices.map(\.rank) == [0, 1, 2, 3])
        }

        @Test("缺某个参考音：只是那个预设不报，其余照报（rank 不变）", arguments: PresetVoices.all.map(\.file))
        func missingPresetFile(_ file: String) async throws {
            let voices = await (try make(missing: [file])).engine.builtinVoices()
            #expect(voices.map(\.ref) == PresetVoices.all.map(\.file).filter { $0 != file })
            #expect(voices.map(\.rank) == PresetVoices.all.indices.filter { PresetVoices.all[$0].file != file })
        }

        @Test("ZipVoice 模型缺任何一个文件：一个预设都不报；合成失败、不碰底层", arguments: ZipVoiceFiles.all)
        func missingModelFile(_ name: String) async throws {
            let rig = try make()
            try rig.zipDir.remove(name)
            #expect(await rig.engine.builtinVoices().isEmpty)
            await #expect(throws: ZipVoiceEngine.Failure.modelMissing) {
                try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav"))
            }
            #expect(rig.runtime.loads == 0)
        }

        @Test("包里根本没有参考音文件夹：不报预设；合成失败")
        func noPresetsDir() async throws {
            let rig = try make()
            let engine = PresetVoiceEngine(presetsDir: nil, zipVoice: rig.zip)
            #expect(await engine.builtinVoices().isEmpty)
            await #expect(throws: ZipVoiceEngine.Failure.sampleMissing) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav"))
            }
        }

        @Test("voiceRef 不是 PresetVoices 里的文件名（旧的说话人编号、路径、别的文件）：badVoiceRef，不碰底层",
              arguments: ["13", "../yujie.wav", "v1-abc.wav", ""])
        func badRef(_ ref: String) async throws {
            let rig = try make()
            await #expect(throws: PresetVoiceEngine.Failure.badVoiceRef) {
                try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: ref))
            }
            #expect(rig.runtime.loads == 0)
            #expect(rig.runtime.calls.isEmpty)
        }

        @Test("参考音文件在合成前被删：sampleMissing，不碰底层")
        func presetFileGoneAtSynthesis() async throws {
            let rig = try make()
            try rig.presets.remove("loli.wav")
            await #expect(throws: ZipVoiceEngine.Failure.sampleMissing) {
                try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "loli.wav"))
            }
            #expect(rig.runtime.loads == 0)
        }

        @Test("委托给 ZipVoice：参考音是那个预设的文件，文字稿钉死固定句第 1 版；交出 24kHz 单声道 WAV")
        func delegatesToZipVoice() async throws {
            let rig = try make()
            // 让「中年」的参考音和其余三个长度不同，确认读的就是它
            try rig.presets.remove("zhongnian.wav")
            _ = try SampleFile.make(in: rig.presets.url, name: "zhongnian.wav", seconds: 3)
            let audio = try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "zhongnian.wav"))
            let call = try #require(rig.runtime.calls.first)
            #expect(call.referenceText == "今天天气真不错，吃完早饭我想到楼下的公园里走走。")
            #expect(call.referenceText == MyVoiceScript.sentences[1])
            #expect(call.referenceRate == 24_000)
            #expect(call.referenceCount == 3 * 24_000)
            #expect(call.numSteps == ZipVoiceEngine.numSteps)
            #expect(call.text == "七点了")
            let file = try AVAudioFile(forReading: audio.fileURL)
            #expect(file.fileFormat.sampleRate == 24_000)
            #expect(file.fileFormat.channelCount == 1)
        }

        @Test("文本照样过 ZipVoice 的兜底：数字转汉字；整句念不了抛 cannotSpeak")
        func textFallbackApplies() async throws {
            let rig = try make()
            _ = try await rig.engine.synthesize(SynthesisRequest(text: "7点了", voiceRef: "yujie.wav"))
            #expect(rig.runtime.calls.first?.text == "七点了")
            await #expect(throws: ZipVoiceEngine.Failure.cannotSpeak) {
                try await rig.engine.synthesize(SynthesisRequest(text: "😀😀", voiceRef: "yujie.wav"))
            }
        }

        @Test("成功：模型只加载一次；释放后下次重新加载；成功也记日志")
        func successAndRelease() async throws {
            let logs = ZipLogSink()
            let rig = try make(onLog: { logs.add($0) })
            _ = try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav"))
            _ = try await rig.engine.synthesize(SynthesisRequest(text: "八点了", voiceRef: "loli.wav"))
            #expect(rig.runtime.loads == 1)
            #expect(rig.zip.currentMetrics.loaded)
            #expect(rig.zip.currentMetrics.lastLoadMs != nil)
            #expect(rig.zip.currentMetrics.lastSynthMs != nil)

            rig.zip.modelQueue.release()
            await rig.zip.modelQueue.drain()
            #expect(rig.zip.currentMetrics.loaded == false)
            _ = try await rig.engine.synthesize(SynthesisRequest(text: "九点了", voiceRef: "yujie.wav"))
            #expect(rig.runtime.loads == 2)
            await rig.zip.modelQueue.drain()
            #expect(logs.okCount == 3)
            #expect(logs.firstLoadMs != nil)          // 第一次成功带加载耗时
        }

        @Test("释放检查排到时后面还排着活：不释放，后面的活不用重新加载")
        func releaseIfIdleSkipsWhenWorkQueued() async throws {
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            let rig = try make(runtime: runtime)
            let queue = rig.zip.modelQueue
            let first = Task { try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav")) }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }   // 第一句在跑
            queue.releaseIfIdle()                                               // 检查排在第一句后面
            let second = Task { try await rig.engine.synthesize(SynthesisRequest(text: "八点了", voiceRef: "yujie.wav")) }
            while queue.pendingJobs < 2 { try await Task.sleep(for: .milliseconds(10)) }   // 第二句排在检查后面
            hold.signal(); hold.signal()
            _ = try await first.value
            _ = try await second.value
            await queue.drain()
            #expect(runtime.loads == 1)
            #expect(rig.zip.currentMetrics.loaded)
        }

        @Test("进后台时有活在跑：最后一个活跑完后释放；回前台后跑完不释放")
        func backgroundReleasesAfterLastJob() async throws {
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            let rig = try make(runtime: runtime)
            let queue = rig.zip.modelQueue
            let job = Task { try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav")) }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            queue.setInBackground(true)
            hold.signal()
            _ = try await job.value
            await queue.drain()
            #expect(rig.zip.currentMetrics.loaded == false)

            queue.setInBackground(false)
            runtime.gate = nil
            _ = try await rig.engine.synthesize(SynthesisRequest(text: "八点了", voiceRef: "yujie.wav"))
            await queue.drain()
            #expect(rig.zip.currentMetrics.loaded)
        }

        @Test("排在队里时被取消：立刻抛 CancellationError；排到队头先查取消，不调底层")
        func cancelWhileQueued() async throws {
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            let rig = try make(runtime: runtime)
            let first = Task { try await rig.engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav")) }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }   // 第一句占住队列
            let second = Task { try await rig.engine.synthesize(SynthesisRequest(text: "八点了", voiceRef: "yujie.wav")) }
            try await Task.sleep(for: .milliseconds(50))
            let clock = ContinuousClock()
            let started = clock.now
            second.cancel()
            await #expect(throws: CancellationError.self) { try await second.value }
            #expect(clock.now - started < .milliseconds(500))      // 不等队列上的活
            hold.signal()
            _ = try await first.value
            await rig.zip.modelQueue.drain()
            #expect(runtime.calls.count == 1)                       // 第二句没进底层
            #expect(files(in: rig.tmp).count == 1)                  // 只有第一句的产物
        }
    }
}

// MARK: - 声音目录、默认声音、试听

extension ServiceTests {
    @MainActor @Suite("端侧预设与默认声音")
    struct PresetCatalog {
        private func preset(_ h: Harness, _ name: String) throws -> Voice {
            let kind = PresetVoiceEngine.kind
            let rows = try h.service.context.fetch(FetchDescriptor<Voice>(predicate: #Predicate { $0.engineKindRaw == kind }))
            return try #require(rows.first { $0.name == name })
        }

        /// 真的预设引擎（假底层）注册进 Harness
        private func withRealPresets(_ h: Harness, missing: Set<String> = []) throws -> (FakePresetsDir, FakeZipModelDir) {
            let zipDir = try FakeZipModelDir()
            let zip = ZipVoiceEngine(modelDir: zipDir.url, samplesDir: h.store.samplesDir, tempDir: h.store.tempDir,
                                     runtime: FakeZipVoiceRuntime(), queue: LocalModelQueue())
            let dir = try FakePresetsDir(missing: missing)
            h.extraEngines = [zip, PresetVoiceEngine(presetsDir: dir.url, zipVoice: zip)]
            h.replaceService()
            return (dir, zipDir)
        }

        @Test("两类声音在同一次登记里：默认声音落在第一个预设（御姐）")
        func defaultIsFirstPreset() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            #expect(h.service.profile.defaultVoiceID == (try preset(h, "御姐")).id)
            let count = try h.service.context.fetchCount(FetchDescriptor<Voice>())
            #expect(count == 6)                                   // 4 个预设 + 2 个系统声音
        }

        @Test("已有默认声音（系统声音）的不被改")
        func existingDefaultKept() async throws {
            let h = try Harness()
            await h.service.syncVoices()
            let systemDefault = try #require(h.service.profile.defaultVoiceID)
            h.extraEngines = [h.presets]                          // 升级到带预设的版本
            h.replaceService()
            await h.service.syncVoices()
            #expect(h.service.profile.defaultVoiceID == systemDefault)
            #expect(try preset(h, "御姐").isReady)
        }

        @Test("从 Kokoro 升级：旧行（ref 是说话人编号）按名字认领，id 不变、ref 换成参考音文件名、默认声音不变")
        func upgradeFromKokoroKeepsRows() async throws {
            let h = try Harness()
            let old = Voice(name: "御姐", engineKindRaw: PresetVoiceEngine.kind, engineVoiceRef: "13", createdAt: h.clock)
            h.service.context.insert(old)
            h.service.profile.defaultVoiceID = old.id
            try h.service.context.save()
            _ = try withRealPresets(h)
            await h.service.syncVoices()
            let row = try preset(h, "御姐")
            #expect(row.id == old.id)
            #expect(row.engineVoiceRef == "yujie.wav")
            #expect(row.isReady)
            #expect(h.service.profile.defaultVoiceID == old.id)
        }

        @Test("显示名匹配：换参考音文件后行 id 不变、engineVoiceRef 变；跟随默认的闹钟在对账时重新合成")
        func renameStableByName() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            let before = try preset(h, "御姐")
            let id = before.id
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.renderKey?.contains("|yujie.wav|") == true)
            let oldSystemID = item.systemAlarmID

            h.presets.voices[0] = EngineVoice(ref: "yujie-v2.wav", name: "御姐", rank: 0)   // 换了参考音
            await h.service.syncVoices()
            let after = try preset(h, "御姐")
            #expect(after.id == id)
            #expect(after.engineVoiceRef == "yujie-v2.wav")
            #expect(try h.service.context.fetchCount(FetchDescriptor<Voice>()) == 6)

            await h.service.reconcileNow()
            #expect(item.renderKey?.contains("|yujie-v2.wav|") == true)
            #expect(item.systemAlarmID != oldSystemID)
            #expect(h.isClean())
        }

        @Test("删掉一个参考音：只有那个预设标 unavailable；默认（御姐）不被改，保存闹钟落到系统声音")
        func missingPresetFileMarksUnavailable() async throws {
            let h = try Harness()
            let (dir, _) = try withRealPresets(h)
            await h.service.syncVoices()
            let yujie = try preset(h, "御姐")
            #expect(h.service.profile.defaultVoiceID == yujie.id)

            try dir.remove("yujie.wav")
            await h.service.syncVoices()
            #expect(try preset(h, "御姐").stateRaw == VoiceState.unavailable.rawValue)
            for name in ["萝莉", "青年", "中年"] { #expect(try preset(h, name).isReady) }
            #expect(h.service.profile.defaultVoiceID == yujie.id)
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(s.sound == .systemVoice)
            #expect(item.voiceFallback)
            #expect(item.renderKey?.contains("|sys.best|") == true)
        }

        @Test("首次启动就缺御姐的参考音：默认落在下一个可用预设（萝莉）")
        func firstLaunchSkipsMissingPreset() async throws {
            let h = try Harness()
            _ = try withRealPresets(h, missing: ["yujie.wav"])
            await h.service.syncVoices()
            #expect(h.service.profile.defaultVoiceID == (try preset(h, "萝莉")).id)
        }

        @Test("ZipVoice 模型缺一个文件：四个预设行都标 unavailable、不崩")
        func missingModelMarksAllUnavailable() async throws {
            let h = try Harness()
            let (_, zipDir) = try withRealPresets(h)
            await h.service.syncVoices()
            try zipDir.remove(ZipVoiceFiles.vocoder)
            await h.service.syncVoices()
            for slot in PresetVoices.all {
                #expect(try preset(h, slot.name).stateRaw == VoiceState.unavailable.rawValue)
            }
        }

        @Test("引擎失败：兜底系统声音；之后连续两轮对账对系统闹钟零改动")
        func engineFailureNoChurn() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            h.presets.behavior = .fail
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(s.sound == .systemVoice)
            #expect(item.voiceFallback)
            h.gateway.resetCounters()
            await h.service.reconcileNow()
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(h.presets.calls >= 3)                         // 每轮都试过目标声音
        }

        @Test("setDefaultVoice：对账把跟随默认的闹钟换成新声音；单独指定声音的不动")
        func setDefaultVoiceReplacesFollowers() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            let s1 = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            let follower = try #require(h.item(s1.id))
            var pinnedDraft = h.weekly()
            pinnedDraft.sound = .voice(try preset(h, "中年").id)
            let s2 = try await h.service.save(pinnedDraft, deadline: .app())
            let pinned = try #require(h.item(s2.id))
            let pinnedKey = pinned.renderKey
            let pinnedSys = pinned.systemAlarmID
            #expect(follower.renderKey?.contains("|yujie.wav|") == true)

            let rounds = h.service.reconcileRounds
            try await h.service.setDefaultVoice(id: try preset(h, "萝莉").id)
            await h.service.waitForPendingReconcile()      // 只等 setDefaultVoice 自己触发的那一轮
            #expect(h.service.reconcileRounds > rounds)
            #expect(h.service.profile.defaultVoiceID == (try preset(h, "萝莉")).id)
            #expect(follower.renderKey?.contains("|loli.wav|") == true)
            #expect(pinned.renderKey == pinnedKey)
            #expect(pinned.systemAlarmID == pinnedSys)
            #expect(h.isClean())
        }

        @Test("setDefaultVoice：不可用的声音被拒，默认不变")
        func setDefaultVoiceRejectsUnavailable() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            let before = h.service.profile.defaultVoiceID
            h.presets.voices = []                                 // 模型没了
            await h.service.syncVoices()
            await #expect(throws: AlarmServiceError.voiceUnavailable) {
                try await h.service.setDefaultVoice(id: try preset(h, "萝莉").id)
            }
            #expect(h.service.profile.defaultVoiceID == before)
        }

        @Test("preview：不占闸门——闸门被占着时照样出结果；产物在临时目录")
        func previewBypassesGate() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            let busy = Task { try await h.service.gate.run { try await Task.sleep(for: .seconds(2)) } }
            try await Task.sleep(for: .milliseconds(50))
            let clock = ContinuousClock()
            let started = clock.now
            let url = try await h.service.preview(voiceID: try preset(h, "青年").id, text: "七点了")
            #expect(clock.now - started < .seconds(1))
            #expect(url.deletingLastPathComponent().standardizedFileURL == h.store.tempDir.standardizedFileURL)
            #expect(FileManager.default.fileExists(atPath: url.path))
            busy.cancel()
            await h.service.gate.idle()
        }

        @Test("preview：引擎卡住也不理取消时，到时限照样返回失败")
        func previewTimesOut() async throws {
            let h = try Harness(presets: true)
            await h.service.syncVoices()
            h.presets.behavior = .hangIgnoringCancel
            h.service.previewTimeout = .milliseconds(300)
            let clock = ContinuousClock()
            let started = clock.now
            await #expect(throws: AlarmServiceError.previewFailed) {
                try await h.service.preview(voiceID: try preset(h, "御姐").id, text: "七点了")
            }
            #expect(clock.now - started < .seconds(2))
        }
    }
}
