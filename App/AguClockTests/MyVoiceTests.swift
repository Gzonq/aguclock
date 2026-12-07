import AguCore
import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import AguClock

// MARK: - 假的底层

/// 假的 ZipVoice 底层：记下每次生成收到的参数；可让加载返回空句柄、生成返回 0 个采样、生成卡住。
final class FakeZipVoiceRuntime: ZipVoiceRuntime, @unchecked Sendable {
    struct Call { var text: String; var referenceRate: Int; var referenceCount: Int; var referenceText: String; var numSteps: Int }
    private let lock = NSLock()
    var loadReturnsNil = false
    var emptyAudio = false
    var amplitude: Float = 0.3
    var gate: DispatchSemaphore?
    var onGenerate: (() -> Void)?
    private var _loads = 0
    private var _calls: [Call] = []
    var loads: Int { lock.withLock { _loads } }
    var calls: [Call] { lock.withLock { _calls } }

    func load(modelDir: URL, threads: Int) -> ZipVoiceModel? {
        lock.withLock { _loads += 1 }
        return loadReturnsNil ? nil : FakeZipVoiceModel(owner: self)
    }

    fileprivate func record(_ call: Call) -> (empty: Bool, gate: DispatchSemaphore?, amplitude: Float) {
        let hook = lock.withLock { () -> (() -> Void)? in
            _calls.append(call)
            return onGenerate
        }
        hook?()
        return lock.withLock { (emptyAudio, gate, amplitude) }
    }
}

private final class FakeZipVoiceModel: ZipVoiceModel {
    let owner: FakeZipVoiceRuntime
    init(owner: FakeZipVoiceRuntime) { self.owner = owner }
    var sampleRate: Int { 24_000 }
    func generate(text: String, referenceAudio: [Float], referenceSampleRate: Int, referenceText: String, numSteps: Int) -> [Float] {
        let (empty, gate, amplitude) = owner.record(.init(text: text, referenceRate: referenceSampleRate, referenceCount: referenceAudio.count,
                                                          referenceText: referenceText, numSteps: numSteps))
        gate?.wait()
        if empty { return [] }
        return (0..<2400).map { amplitude * sinf(2 * .pi * 300 * Float($0) / 24_000) }
    }
}

/// 真的 lexicon.txt（模型文件，git 忽略）。不在时跟真词典有关的用例跳过。
enum RealLexicon {
    static let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("ModelAssets/zipvoice/lexicon.txt")
    static let characters: Set<Character>? = {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ZipVoiceTextFallback.lexiconCharacters(fromLexiconText: text)
    }()
    static var present: Bool { characters != nil }
}

/// 一个临时的 ZipVoice 模型目录：5 个必需文件。lexicon.txt 有真的就拷真的，没有就写一份够测试用的小词典。
struct FakeZipModelDir {
    let url: URL
    init(realLexicon: Bool = false) throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("agu-zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for name in ZipVoiceFiles.all where name != ZipVoiceFiles.lexicon {
            FileManager.default.createFile(atPath: url.appendingPathComponent(name).path, contents: Data([0]))
        }
        let lexicon = url.appendingPathComponent(ZipVoiceFiles.lexicon)
        if realLexicon {
            try FileManager.default.copyItem(at: RealLexicon.url, to: lexicon)
        } else {
            let chars = Set("零一二两三四五六七八九十百千点到分之摄氏度了该起床吃药片做会开小王踢欧恩歪屁今天气不错完早饭我想出去走健身闹钟钱块买水"
                            + ZipVoiceTextFallback.letterReadings.values.joined())
            try chars.map { "\($0) x0 x1" }.joined(separator: "\n").write(to: lexicon, atomically: true, encoding: .utf8)
        }
    }
    func remove(_ name: String) throws { try FileManager.default.removeItem(at: url.appendingPathComponent(name)) }
}

/// 一段 24kHz 单声道的「人声」（正弦波），文件名带样本版本
enum SampleFile {
    static func make(in dir: URL, name: String = MyVoiceScript.newFileName(), seconds: Double = 5,
                     amplitude: Float = 0.3, sampleRate: Double = 24_000, leadingSilence: Double = 0) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        let silent = Int(leadingSilence * sampleRate)
        let samples = [Float](repeating: 0, count: silent)
            + (0..<Int(seconds * sampleRate)).map { amplitude * sinf(2 * .pi * 220 * Float($0) / Float(sampleRate)) }
            + [Float](repeating: 0, count: silent)
        try MonoWAV.write(samples, sampleRate: Int(sampleRate), to: url)
        return url
    }
}

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("agu-ztmp-\(UUID().uuidString)")
}

private func files(in dir: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }
}

// MARK: - LocalModelQueue

/// 假的模型句柄：记下同时活着的有几个
final class FakeHandle {
    static let lock = NSLock()
    nonisolated(unsafe) static var alive = 0
    let model: LocalModelQueue.Model
    init(_ model: LocalModelQueue.Model) {
        self.model = model
        FakeHandle.lock.withLock { FakeHandle.alive += 1 }
    }
    deinit { FakeHandle.lock.withLock { FakeHandle.alive -= 1 } }
    static var aliveNow: Int { lock.withLock { alive } }
}

extension ServiceTests {
    @MainActor @Suite("端侧模型队列", .timeLimit(.minutes(1)))
    struct ModelQueue {
        /// 在队列上要一次模型，返回这次有没有加载、加载时还活着几个旧句柄
        private func use(_ q: LocalModelQueue, _ model: LocalModelQueue.Model, loads: LoadLog) async {
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                q.submit {
                    _ = q.acquire(model) {
                        loads.add(model, aliveAtLoad: FakeHandle.aliveNow)
                        return FakeHandle(model)
                    }
                    c.resume()
                }
            }
        }

        @Test("连续要同一个模型：只加载一次")
        func sameModelLoadsOnce() async {
            let q = LocalModelQueue()
            let loads = LoadLog()
            for _ in 0..<3 { await use(q, .zipvoice, loads: loads) }
            #expect(loads.count == 1)
            #expect(q.loadedModel == .zipvoice)
        }

        @Test("加载失败（句柄为空）：不算加载着；下次重新加载")
        func nilHandle() async {
            let q = LocalModelQueue()
            let (gotHandle, gotMs) = await withCheckedContinuation { (c: CheckedContinuation<(Bool, Bool), Never>) in
                q.submit {
                    let (h, ms) = q.acquire(.zipvoice) { nil }
                    c.resume(returning: (h != nil, ms != nil))
                }
            }
            #expect(gotHandle == false)
            #expect(gotMs)
            #expect(q.loadedModel == nil)
        }

        @Test("空闲按所有引擎合计：预设在跑、我的声音在排时进后台不释放；都跑完才释放；两者共用一次加载")
        func idleCountsAllEngines() async throws {
            let modelQueue = LocalModelQueue()
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            let tmp = tempDir()
            let samples = tempDir()
            let zip = ZipVoiceEngine(modelDir: try FakeZipModelDir().url, samplesDir: samples, tempDir: tmp,
                                     runtime: runtime, queue: modelQueue)
            let presets = PresetVoiceEngine(presetsDir: try FakePresetsDir().url, zipVoice: zip)
            let sample = try SampleFile.make(in: samples)

            let p = Task { try await presets.synthesize(SynthesisRequest(text: "七点了", voiceRef: "yujie.wav")) }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            let z = Task { try await zip.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent)) }
            while modelQueue.pendingJobs < 2 { try await Task.sleep(for: .milliseconds(10)) }
            modelQueue.setInBackground(true)                     // 进后台：还有活，不释放
            hold.signal(); hold.signal()
            _ = try await p.value
            _ = try await z.value
            await modelQueue.drain()
            #expect(runtime.calls.count == 2)
            #expect(runtime.loads == 1)                          // 我的声音接着用预设加载好的同一个模型
            #expect(modelQueue.loadedModel == nil)               // 最后一个活跑完后才释放
            #expect(zip.currentMetrics.loaded == false)
        }

        @Test("已经在后台时才提交的活：跑完后释放")
        func submittedWhileInBackground() async throws {
            let modelQueue = LocalModelQueue()
            let samples = tempDir()
            let zip = ZipVoiceEngine(modelDir: try FakeZipModelDir().url, samplesDir: samples, tempDir: tempDir(),
                                     runtime: FakeZipVoiceRuntime(), queue: modelQueue)
            let sample = try SampleFile.make(in: samples)
            modelQueue.setInBackground(true)
            await modelQueue.drain()
            _ = try await zip.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            await modelQueue.drain()
            #expect(modelQueue.loadedModel == nil)
        }

        @Test("前台、空闲：不自动释放；进后台且空闲：立刻释放")
        func backgroundIdleReleases() async throws {
            let modelQueue = LocalModelQueue()
            let samples = tempDir()
            let zip = ZipVoiceEngine(modelDir: try FakeZipModelDir().url, samplesDir: samples, tempDir: tempDir(),
                                     runtime: FakeZipVoiceRuntime(), queue: modelQueue)
            let sample = try SampleFile.make(in: samples)
            _ = try await zip.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            await modelQueue.drain()
            #expect(zip.currentMetrics.loaded)
            modelQueue.setInBackground(true)
            await modelQueue.drain()
            #expect(modelQueue.loadedModel == nil)
        }
    }
}

final class LoadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [(LocalModelQueue.Model, Int)] = []
    func add(_ m: LocalModelQueue.Model, aliveAtLoad: Int) { lock.withLock { entries.append((m, aliveAtLoad)) } }
    var count: Int { lock.withLock { entries.count } }
    var maxAliveAtLoad: Int { lock.withLock { entries.map(\.1).max() ?? 0 } }
}

// MARK: - ZipVoiceEngine

extension ServiceTests {
    @MainActor @Suite("ZipVoice 引擎", .timeLimit(.minutes(1)))
    struct ZipEngine {
        private func make(_ runtime: FakeZipVoiceRuntime = FakeZipVoiceRuntime(), dir: FakeZipModelDir? = nil,
                          tmp: URL = tempDir()) throws -> (ZipVoiceEngine, URL) {
            let samples = tempDir()
            let engine = ZipVoiceEngine(modelDir: try (dir ?? FakeZipModelDir()).url, samplesDir: samples, tempDir: tmp,
                                        runtime: runtime, queue: LocalModelQueue())
            return (engine, samples)
        }

        @Test("成功：numSteps 传 4；参考文字稿是样本版本对应的固定句；参考采样是 24kHz；交出 24kHz WAV")
        func success() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples, seconds: 4.5)
            let audio = try await engine.synthesize(SynthesisRequest(text: "七点了，该起床了", voiceRef: sample.lastPathComponent))
            let file = try AVAudioFile(forReading: audio.fileURL)
            #expect(file.fileFormat.sampleRate == 24_000)
            #expect(file.length == 2400)
            let call = try #require(runtime.calls.first)
            #expect(call.numSteps == 4)
            #expect(call.referenceText == MyVoiceScript.currentSentence)
            #expect(call.referenceRate == 24_000)
            #expect(call.referenceCount == 108_000)              // 4.5 秒 × 24kHz
            #expect(engine.currentMetrics.lastSynthMs != nil)
            #expect(await engine.builtinVoices().isEmpty)           // 不是引擎自带的声音
        }

        @Test("交给生成接口的文本：数字、字母都转成汉字，不认识的去掉")
        func textGoesThroughFallback() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples)
            _ = try await engine.synthesize(SynthesisRequest(text: "7点了，小王该吃2片药，做PPT了😀", voiceRef: sample.lastPathComponent))
            #expect(runtime.calls.first?.text == "七点了，小王该吃两片药，做屁屁踢了")
        }

        @Test("交给生成接口的文本只含真词典认识的字符（真 lexicon.txt）", .enabled(if: RealLexicon.present))
        func onlyLexiconCharacters() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime, dir: try FakeZipModelDir(realLexicon: true))
            let sample = try SampleFile.make(in: samples)
            let known = try #require(RealLexicon.characters)
            let texts = ["七点了，Tony该做PPT了", "该吃2片药了", "电量还剩50%，温度36℃", "打电话给13800138000",
                         "ＰＰＴ２０度", "版本3.5.1、存了1,000块", "hello, world! 早上好", "Ω≈ç√∫˜µ≤ 起床"]
            for text in texts {
                _ = try await engine.synthesize(SynthesisRequest(text: text, voiceRef: sample.lastPathComponent))
            }
            #expect(runtime.calls.count == texts.count)
            for call in runtime.calls {
                let bad = call.text.filter { !known.contains($0) && !ZipVoiceTextFallback.basicPunctuation.contains($0) }
                #expect(bad.isEmpty, "「\(call.text)」里有词典不认识的：\(bad)")
            }
        }

        @Test("整句念不了：抛 cannotSpeak，不碰底层")
        func cannotSpeak() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples)
            await #expect(throws: ZipVoiceEngine.Failure.cannotSpeak) {
                try await engine.synthesize(SynthesisRequest(text: "😀😀", voiceRef: sample.lastPathComponent))
            }
            #expect(runtime.loads == 0)
        }

        @Test("样本文件不在：失败、不崩、不碰底层")
        func sampleMissing() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, _) = try make(runtime)
            await #expect(throws: ZipVoiceEngine.Failure.sampleMissing) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: MyVoiceScript.newFileName()))
            }
            await #expect(throws: ZipVoiceEngine.Failure.sampleMissing) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: "../x.wav"))
            }
            #expect(runtime.loads == 0)
        }

        @Test("样本版本认不出：失败；样本状态是 unknownVersion")
        func unknownVersion() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples, name: "v99-\(UUID().uuidString).wav")
            await #expect(throws: ZipVoiceEngine.Failure.unknownSampleVersion) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            }
            #expect(ZipVoiceEngine.sampleStatus(fileName: sample.lastPathComponent, in: samples) == .unknownVersion)
            #expect(runtime.loads == 0)
        }

        @Test("模型文件缺任何一个：失败、不崩、不碰底层", arguments: ZipVoiceFiles.all)
        func missingModelFile(_ name: String) async throws {
            let dir = try FakeZipModelDir()
            try dir.remove(name)
            let runtime = FakeZipVoiceRuntime()
            let (engine, samples) = try make(runtime, dir: dir)
            let sample = try SampleFile.make(in: samples)
            #expect(engine.filesPresent == false)
            await #expect(throws: ZipVoiceEngine.Failure.modelMissing) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            }
            #expect(runtime.loads == 0)
        }

        @Test("加载返回空句柄：算失败")
        func nilHandle() async throws {
            let runtime = FakeZipVoiceRuntime()
            runtime.loadReturnsNil = true
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples)
            await #expect(throws: ZipVoiceEngine.Failure.loadFailed) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            }
        }

        @Test("采样数为 0：算失败，不交出空文件")
        func zeroSamples() async throws {
            let runtime = FakeZipVoiceRuntime()
            runtime.emptyAudio = true
            let tmp = tempDir()
            let (engine, samples) = try make(runtime, tmp: tmp)
            let sample = try SampleFile.make(in: samples)
            await #expect(throws: ZipVoiceEngine.Failure.noAudio) {
                try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            }
            #expect(files(in: tmp).isEmpty)
        }

        @Test("生成途中被取消：立刻抛 CancellationError；跑完的结果丢弃，临时文件不留")
        func cancel() async throws {
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            let tmp = tempDir()
            let (engine, samples) = try make(runtime, tmp: tmp)
            let sample = try SampleFile.make(in: samples)
            let job = Task { try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent)) }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            let clock = ContinuousClock()
            let started = clock.now
            job.cancel()
            await #expect(throws: CancellationError.self) { try await job.value }
            #expect(clock.now - started < .milliseconds(500))
            hold.signal()
            await engine.modelQueue.drain()
            #expect(files(in: tmp).isEmpty)
        }

        @Test("输出峰值超过满幅：整体缩到 -1 dBFS 再写文件")
        func peakLimited() async throws {
            let runtime = FakeZipVoiceRuntime()
            runtime.amplitude = 2.0
            let (engine, samples) = try make(runtime)
            let sample = try SampleFile.make(in: samples)
            let audio = try await engine.synthesize(SynthesisRequest(text: "七点了", voiceRef: sample.lastPathComponent))
            let peak = try MonoWAV.read(audio.fileURL).samples.map(abs).max() ?? 0
            #expect(peak > 0.85 && peak < 0.9)
        }

        @Test("按样本文件地址合成（候选）：不要求样本在 VoiceSamples 里")
        func bySampleURL() async throws {
            let runtime = FakeZipVoiceRuntime()
            let (engine, _) = try make(runtime)
            let candidate = try SampleFile.make(in: tempDir())
            let audio = try await engine.synthesize(text: "七点了", sampleURL: candidate)
            #expect(FileManager.default.fileExists(atPath: audio.fileURL.path))
            #expect(runtime.calls.count == 1)
        }
    }
}

// MARK: - 样本把关

extension ServiceTests {
    @MainActor @Suite("样本处理与把关")
    struct SampleChecks {
        @Test("5 秒、够响：通过；转成 24kHz 单声道；首尾静音切掉；峰值归一")
        func ok() throws {
            let dir = tempDir()
            let input = try SampleFile.make(in: dir, name: "raw.caf.wav", seconds: 5, amplitude: 0.1, sampleRate: 48_000, leadingSilence: 1)
            let out = dir.appendingPathComponent(MyVoiceScript.newFileName())
            try SampleProcessor.process(input: input, output: out)
            let (samples, rate) = try MonoWAV.read(out)
            #expect(rate == 24_000)
            let seconds = Double(samples.count) / rate
            #expect(seconds > 4.9 && seconds < 5.4)               // 1 秒的首尾静音切掉了，只留 100ms
            let peak = samples.map(abs).max() ?? 0
            #expect(peak > 0.85)
        }

        @Test("短于 3 秒、长于 8 秒、峰值低于 -30 dBFS 的被拒，不写文件", arguments: [
            (2.5, Float(0.3), SampleProcessor.Failure.tooShort),
            (8.6, Float(0.3), SampleProcessor.Failure.tooLong),
            (5.0, Float(0.02), SampleProcessor.Failure.tooQuiet),   // 约 -34 dBFS
            (5.0, Float(0), SampleProcessor.Failure.tooQuiet),
        ])
        func rejected(_ seconds: Double, _ amplitude: Float, _ expected: SampleProcessor.Failure) throws {
            let dir = tempDir()
            let input = try SampleFile.make(in: dir, name: "raw.wav", seconds: seconds, amplitude: amplitude)
            let out = dir.appendingPathComponent("out.wav")
            #expect(throws: expected) { try SampleProcessor.process(input: input, output: out) }
            #expect(!FileManager.default.fileExists(atPath: out.path))
        }
    }
}

// MARK: - 服务：同意、落盘、重录、删除、清理、念不了、分组

extension Harness {
    /// 注册真的 ZipVoiceEngine（假底层）作为「我的声音」引擎
    func withMyVoiceEngine(_ runtime: FakeZipVoiceRuntime = FakeZipVoiceRuntime(), dir: FakeZipModelDir? = nil) throws -> ZipVoiceEngine {
        let engine = ZipVoiceEngine(modelDir: try (dir ?? FakeZipModelDir()).url, samplesDir: store.samplesDir,
                                    tempDir: store.tempDir, runtime: runtime, queue: LocalModelQueue())
        extraEngines.append(engine)
        replaceService()
        return engine
    }

    func candidate(seconds: Double = 5) throws -> URL { try SampleFile.make(in: store.tempDir, seconds: seconds) }
    var sampleFiles: [String] { files(in: store.samplesDir) }
}

extension ServiceTests {
    @MainActor @Suite("我的声音")
    struct MyVoice {
        @Test("makeRequest：克隆类声音没有 consentAt 抛错；有了就行；系统声音不查")
        func consent() throws {
            let h = try Harness()
            let local = Voice(name: "我的声音", engineKindRaw: ZipVoiceEngine.kind, engineVoiceRef: "v1-a.wav", createdAt: h.clock)
            let cloud = Voice(name: "云", engineKindRaw: "cloudClone", engineVoiceRef: "x", createdAt: h.clock)
            let system = Voice(name: "婷婷", engineKindRaw: SystemVoiceEngine.kind, engineVoiceRef: "sys", createdAt: h.clock)
            #expect(throws: AlarmServiceError.noConsent) { try h.service.makeRequest(local, text: "七点了") }
            #expect(throws: AlarmServiceError.noConsent) { try h.service.makeRequest(cloud, text: "七点了") }
            #expect(try h.service.makeRequest(system, text: "七点了").voiceRef == "sys")
            local.consentAt = h.clock
            let request = try h.service.makeRequest(local, text: "七点了")
            #expect(request.text == "七点了")
            #expect(request.voiceRef == "v1-a.wav")
        }

        @Test("没有同意时间的「我的声音」当默认：保存闹钟落到系统声音，引擎没被调用")
        func noConsentFallsBack() async throws {
            let h = try Harness()
            let runtime = FakeZipVoiceRuntime()
            _ = try h.withMyVoiceEngine(runtime)
            try await h.setUpVoices()
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            let row = try #require(h.service.myVoice())
            row.consentAt = nil                                    // 模拟一行没有同意时间的克隆声音
            h.service.profile.defaultVoiceID = row.id
            try h.service.context.save()
            await h.service.waitForPendingReconcile()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            #expect(s.sound == .systemVoice)
            #expect(runtime.calls.isEmpty)
        }

        @Test("saveMyVoice：候选复制进 VoiceSamples，行带同意时间、ready；样本目录不进备份")
        func saveNew() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let candidate = try h.candidate()
            let consent = h.clock
            let id = try await h.service.saveMyVoice(candidate: candidate, consentAt: consent)
            let row = try #require(h.service.myVoice())
            #expect(row.id == id)
            #expect(row.engineKindRaw == ZipVoiceEngine.kind)
            #expect(row.engineVoiceRef == row.sampleFile)
            #expect(row.consentAt == consent)
            #expect(row.isReady)
            #expect(h.sampleFiles == [row.sampleFile!])
            #expect(MyVoiceScript.version(ofFileName: row.sampleFile!) == MyVoiceScript.currentVersion)
            let values = try h.store.samplesDir.resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(values.isExcludedFromBackup == true)
            await h.service.waitForPendingReconcile()              // 别让对账跑到 Harness 释放之后
        }

        @Test("saveMyVoice：保存失败时新文件被删、旧样本和旧行原样")
        func saveFailureKeepsOld() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            let row = try #require(h.service.myVoice())
            let oldRef = row.engineVoiceRef
            await h.service.waitForPendingReconcile()

            h.failSave(after: 1)
            await #expect(throws: AlarmServiceError.saveFailed) {
                try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            }
            #expect(h.service.myVoice()?.engineVoiceRef == oldRef)
            #expect(h.sampleFiles == [oldRef])
        }

        @Test("saveMyVoice：第一次保存就失败 → 不留行、不留文件")
        func firstSaveFailure() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            h.failSave(after: 1)
            await #expect(throws: AlarmServiceError.saveFailed) {
                try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            }
            #expect(h.service.myVoice() == nil)
            #expect(h.sampleFiles.isEmpty)
        }

        @Test("重录：engineVoiceRef 变、行 id 不变、旧样本被删；用它的闹钟在对账后重新合成")
        func rerecord() async throws {
            let h = try Harness()
            let runtime = FakeZipVoiceRuntime()
            _ = try h.withMyVoiceEngine(runtime)
            try await h.setUpVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            await h.service.waitForPendingReconcile()
            let oldRef = try #require(h.service.myVoice()).engineVoiceRef
            var draft = h.once(minutesFromNow: 120)
            draft.sound = .voice(id)
            let s = try await h.service.save(draft, deadline: .app())
            #expect(s.sound == .target)
            let item = try #require(h.item(s.id))
            #expect(item.renderKey?.contains(oldRef) == true)
            let oldSystemID = item.systemAlarmID

            let id2 = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            await h.service.waitForPendingReconcile()
            let newRef = try #require(h.service.myVoice()).engineVoiceRef
            #expect(id2 == id)
            #expect(newRef != oldRef)
            #expect(h.sampleFiles == [newRef])
            #expect(item.renderKey?.contains(newRef) == true)
            #expect(item.systemAlarmID != oldSystemID)
            #expect(runtime.calls.count == 2)
            #expect(h.isClean())
        }

        @Test("deleteMyVoice：还是默认声音时抛错，什么都不动")
        func deleteDefaultRejected() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            try await h.service.setDefaultVoice(id: id)
            await #expect(throws: AlarmServiceError.voiceIsDefault) { try await h.service.deleteMyVoice() }
            #expect(h.service.myVoice() != nil)
            #expect(h.sampleFiles.count == 1)
            await h.service.waitForPendingReconcile()
        }

        @Test("deleteMyVoice：单独指定它的闹钟（含关着的）回到跟随默认；样本文件被删；对账后换成默认声音")
        func delete() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            await h.service.waitForPendingReconcile()
            var d1 = h.once(minutesFromNow: 120)
            d1.sound = .voice(id)
            let on = try #require(h.item(try await h.service.save(d1, deadline: .app()).id))
            var d2 = h.weekly()
            d2.sound = .voice(id)
            let off = try #require(h.item(try await h.service.save(d2, deadline: .app()).id))
            try await h.service.setEnabled(id: off.id, false, deadline: .app())
            let untouched = try #require(h.item(try await h.service.save(h.once(minutesFromNow: 90), deadline: .app()).id))

            try await h.service.deleteMyVoice()
            await h.service.waitForPendingReconcile()
            #expect(h.service.myVoice() == nil)
            #expect(on.voiceID == nil)
            #expect(off.voiceID == nil)
            #expect(untouched.voiceID == nil)
            #expect(h.sampleFiles.isEmpty)
            #expect(on.renderKey?.contains("|sys.best|") == true)   // 默认是系统声音
            #expect(h.isClean())
        }

        @Test("启动清理：不被引用的样本删掉，被引用的不动（保存或删除中途崩溃的残留）")
        func orphanCleanup() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            let kept = try #require(h.service.myVoice()?.sampleFile)
            await h.service.waitForPendingReconcile()
            _ = try SampleFile.make(in: h.store.samplesDir)        // 第 ① 步之后崩溃留下的新文件
            _ = try SampleFile.make(in: h.store.samplesDir)        // 删除第 ② 步之后崩溃留下的旧文件
            #expect(h.sampleFiles.count == 3)
            h.replaceService()                                    // 冷启动
            await h.service.cleanUpOrphanSamples()
            #expect(h.sampleFiles == [kept])
        }

        @Test("样本版本认不出、样本丢了、模型文件缺：同步后「我的声音」标 unavailable 并说明原因")
        func availability() async throws {
            let h = try Harness()
            let dir = try FakeZipModelDir()
            _ = try h.withMyVoiceEngine(dir: dir)
            try await h.setUpVoices()
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            let row = try #require(h.service.myVoice())
            await h.service.waitForPendingReconcile()
            await h.service.syncVoices()
            #expect(row.isReady)

            try dir.remove(ZipVoiceFiles.vocoder)
            await h.service.syncVoices()
            #expect(!row.isReady)
            #expect(h.service.myVoiceProblem(row) == .modelMissing)

            FileManager.default.createFile(atPath: dir.url.appendingPathComponent(ZipVoiceFiles.vocoder).path, contents: Data([0]))
            let renamed = "v99-\(UUID().uuidString).wav"           // 比如装了旧版 App
            try FileManager.default.moveItem(at: h.store.sampleURL(row.sampleFile!), to: h.store.sampleURL(renamed))
            row.sampleFile = renamed
            row.engineVoiceRef = renamed
            try h.service.context.save()
            await h.service.syncVoices()
            #expect(!row.isReady)
            #expect(h.service.myVoiceProblem(row) == .needsRerecord)

            try FileManager.default.removeItem(at: h.store.sampleURL(renamed))
            await h.service.syncVoices()
            #expect(h.service.myVoiceProblem(row) == .needsRerecord)
        }

        @Test("整句念不了：闹钟用系统声音排上，issue 是 voiceCannotSpeak；连续两轮对账对系统闹钟零改动")
        func cannotSpeak() async throws {
            let h = try Harness()
            let runtime = FakeZipVoiceRuntime()
            _ = try h.withMyVoiceEngine(runtime)
            try await h.setUpVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            try await h.service.setDefaultVoice(id: id)
            await h.service.waitForPendingReconcile()

            var draft = h.once(minutesFromNow: 120)
            draft.sentence = .custom("あいうえお")                 // 有字，但没有一个是 ZipVoice 认识的
            let s = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(s.sound == .systemVoice)
            #expect(item.voiceFallback)
            #expect(item.issue == .voiceCannotSpeak)
            #expect(Formatting.issue(item) == "这句话选的声音念不了，用的是系统声音")
            #expect(Formatting.sound(item) == nil)
            #expect(runtime.calls.isEmpty)

            h.gateway.resetCounters()
            await h.service.reconcileNow()
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(item.issue == .voiceCannotSpeak)

            // 改成念得出来的句子：用上我的声音，issue 清掉
            draft.sentence = .custom("该起床了")
            _ = try await h.service.save(draft, deadline: .app())
            #expect(item.issue == nil)
            #expect(item.voiceFallback == false)
        }

        @Test("关掉再打开一个念不了的闹钟：issue 留着")
        func cannotSpeakSurvivesToggle() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            try await h.service.setDefaultVoice(id: id)
            await h.service.waitForPendingReconcile()
            var draft = h.weekly()
            draft.sentence = .custom("あいうえお")
            let item = try #require(h.item(try await h.service.save(draft, deadline: .app()).id))
            try await h.service.setEnabled(id: item.id, false, deadline: .app())
            #expect(item.issue == .voiceCannotSpeak)               // 关掉时就不清
            try await h.service.setEnabled(id: item.id, true, deadline: .app())
            #expect(item.issue == .voiceCannotSpeak)
        }

        @Test("previewCandidate：不占闸门，产物在临时目录；不建行、不落盘")
        func previewCandidate() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let candidate = try h.candidate()
            let busy = Task { try await h.service.gate.run { try await Task.sleep(for: .seconds(2)) } }
            try await Task.sleep(for: .milliseconds(50))
            let clock = ContinuousClock()
            let started = clock.now
            let url = try await h.service.previewCandidate(sampleURL: candidate, text: "七点了，该做PPT了", consentAt: h.clock)
            #expect(clock.now - started < .seconds(1))
            #expect(url.deletingLastPathComponent().standardizedFileURL == h.store.tempDir.standardizedFileURL)
            #expect(h.service.myVoice() == nil)
            #expect(h.sampleFiles.isEmpty)
            busy.cancel()
            await h.service.gate.idle()
        }

        /// 默认 = 我的声音，建一个念不了的闹钟
        private func unspeakable(_ h: Harness, weekly: Bool = false) async throws -> AlarmItem {
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            try await h.service.setDefaultVoice(id: id)
            await h.service.waitForPendingReconcile()
            var draft = weekly ? h.weekly() : h.once(minutesFromNow: 120)
            draft.sentence = .custom("あいうえお")
            let item = try #require(h.item(try await h.service.save(draft, deadline: .app()).id))
            #expect(item.issue == .voiceCannotSpeak)
            return item
        }

        @Test("念不了的闹钟铃声文件丢了：对账退到系统声音补上，issue 仍是 voiceCannotSpeak")
        func cannotSpeakFileMissing() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let item = try await unspeakable(h)
            try FileManager.default.removeItem(at: h.store.soundURL(item.soundFileName!))
            await h.service.reconcileNow()
            #expect(h.store.soundExists(item.soundFileName))
            #expect(item.issue == .voiceCannotSpeak)
        }

        @Test("念不了的每周闹钟只改星期：替换后 issue 仍是 voiceCannotSpeak")
        func cannotSpeakKeptOnReplace() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let item = try await unspeakable(h, weekly: true)
            let oldSystemID = item.systemAlarmID
            var draft = AlarmDraft(id: item.id, schedule: .weekly(weekdayMask: 0b1111111, hour: 7, minute: 0), task: "健身")
            draft.sentence = .custom("あいうえお")
            _ = try await h.service.save(draft, deadline: .app())
            #expect(item.systemAlarmID != oldSystemID)
            #expect(item.weekdayMask == 0b1111111)
            #expect(item.issue == .voiceCannotSpeak)
        }

        @Test("念不了且系统声音也失败：文案说只能响普通铃声")
        func cannotSpeakDefaultRingtoneText() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            h.system.behavior = .fail
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            try await h.service.setDefaultVoice(id: id)
            await h.service.waitForPendingReconcile()
            var draft = h.once(minutesFromNow: 120)
            draft.sentence = .custom("あいうえお")
            let item = try #require(h.item(try await h.service.save(draft, deadline: .app()).id))
            #expect(item.soundFileName == nil)
            #expect(item.issue == .voiceCannotSpeak)
            #expect(Formatting.issue(item) == "这句话选的声音念不了，这次只能响普通铃声")
        }

        @Test("模型文件不全时保存：同一次保存里就标 unavailable；声音页不给录音入口")
        func saveWithoutModel() async throws {
            let h = try Harness()
            let dir = try FakeZipModelDir()
            try dir.remove(ZipVoiceFiles.decoder)
            _ = try h.withMyVoiceEngine(dir: dir)
            try await h.setUpVoices()
            #expect(h.service.myVoiceModelPresent == false)
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            #expect(h.service.myVoice()?.isReady == false)
            await h.service.waitForPendingReconcile()
        }

        @Test("对账真的按分组顺序合成：预设和我的声音的闹钟交替建，换声后合成调用只切换一次引擎")
        func reconcileSynthesizesInGroups() async throws {
            let h = try Harness(presets: true)
            let order = OrderLog()
            let runtime = FakeZipVoiceRuntime()
            runtime.onGenerate = { order.add("z") }
            _ = try h.withMyVoiceEngine(runtime)
            await h.service.syncVoices()
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            await h.service.waitForPendingReconcile()
            for i in 0..<6 {
                var d = h.once(minutesFromNow: 60 + i)
                if i % 2 == 1 { d.sound = .voice(id) }
                _ = try await h.service.save(d, deadline: .app())
            }
            h.presets.onSynthesize = { order.add("k") }
            order.reset()
            h.presets.voices[0] = EngineVoice(ref: "yujie-v2.wav", name: "御姐", rank: 0)   // 预设的三个过期
            await h.service.syncVoices()
            try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)   // 我的声音的三个过期，并触发对账
            await h.service.waitForPendingReconcile()
            let seq = order.items
            #expect(seq.count == 6)
            #expect(zip(seq, seq.dropFirst()).filter { $0 != $1 }.count == 1, "合成顺序：\(seq)")
        }

        @Test("对账第 2 步按目标引擎种类分组：同一种引擎的挨在一起，组内保持创建顺序")
        func reconcileGroupsByEngine() async throws {
            let h = try Harness(presets: true)
            _ = try h.withMyVoiceEngine()
            await h.service.syncVoices()                           // 默认 = 御姐（端侧预设）
            let id = try await h.service.saveMyVoice(candidate: try h.candidate(), consentAt: h.clock)
            await h.service.waitForPendingReconcile()
            var ids: [UUID] = []
            for i in 0..<6 {
                var d = h.once(minutesFromNow: 60 + i)
                if i % 2 == 1 { d.sound = .voice(id) }               // 预设、我的声音交替
                ids.append(try await h.service.save(d, deadline: .app()).id)
            }
            let ordered = h.service.itemIDsGroupedByEngine()
            let kinds = ordered.map { id -> String in
                let item = h.item(id)!
                return item.voiceID == nil ? PresetVoiceEngine.kind : ZipVoiceEngine.kind
            }
            let transitions = zip(kinds, kinds.dropFirst()).filter { $0 != $1 }.count
            #expect(transitions == 1)
            #expect(ordered.filter { h.item($0)!.voiceID == nil } == [ids[0], ids[2], ids[4]])
            #expect(ordered.filter { h.item($0)!.voiceID != nil } == [ids[1], ids[3], ids[5]])
        }
    }
}

// MARK: - 录音流程

@MainActor
final class FakeMic: MicAccess {
    var permission: MicPermission
    var answer: Bool
    private(set) var requests = 0
    init(_ permission: MicPermission, answer: Bool = true) {
        self.permission = permission
        self.answer = answer
    }
    func request() async -> Bool {
        requests += 1
        permission = answer ? .granted : .denied
        return answer
    }
}

@MainActor
final class FakeRecorder: VoiceRecorder {
    var onInterrupted: (() -> Void)?
    var interrupted = false
    private(set) var url: URL?
    func start(to url: URL) throws {
        self.url = url
        interrupted = false
        _ = try SampleFile.make(in: url.deletingLastPathComponent(), name: url.lastPathComponent, seconds: 5)
    }
    func stop() -> Bool { !interrupted }
    func cancel() { if let url { try? FileManager.default.removeItem(at: url) } }
    func interrupt() {
        interrupted = true
        onInterrupted?()
    }
}

extension ServiceTests {
    @MainActor @Suite("录我的声音的流程")
    struct RecordFlow {
        private func make(_ h: Harness, mic: FakeMic, recorder: FakeRecorder? = nil) -> MyVoiceFlow {
            MyVoiceFlow(alarms: h.service, mic: mic, recorder: recorder ?? FakeRecorder(), tempDir: h.store.tempDir)
        }

        @Test("不勾同意：下一步什么都不做，不问麦克风")
        func needsConsent() async throws {
            let h = try Harness()
            let mic = FakeMic(.undetermined)
            let flow = make(h, mic: mic)
            await flow.continueFromConsent()
            #expect(flow.step == .consent)
            #expect(mic.requests == 0)
        }

        @Test("麦克风已被拒：显示说明，不能录音")
        func denied() async throws {
            let h = try Harness()
            let flow = make(h, mic: FakeMic(.denied))
            flow.consented = true
            await flow.continueFromConsent()
            #expect(flow.step == .micDenied)
            flow.startRecording()
            #expect(flow.isRecording == false)
            #expect(h.tempFiles.isEmpty)
        }

        @Test("还没问过：先请求；用户拒绝 → 被拒页；同意 → 录音")
        func undetermined() async throws {
            let h = try Harness()
            let refuse = FakeMic(.undetermined, answer: false)
            let f1 = make(h, mic: refuse)
            f1.consented = true
            await f1.continueFromConsent()
            #expect(refuse.requests == 1)
            #expect(f1.step == .micDenied)

            let allow = FakeMic(.undetermined, answer: true)
            let f2 = make(h, mic: allow)
            f2.consented = true
            await f2.continueFromConsent()
            #expect(f2.step == .record)
        }

        @Test("录音被打断：这次作废，原始录音删掉，提示重录")
        func interrupted() async throws {
            let h = try Harness()
            let recorder = FakeRecorder()
            let flow = make(h, mic: FakeMic(.granted), recorder: recorder)
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            #expect(flow.isRecording)
            recorder.interrupt()
            #expect(flow.isRecording == false)
            #expect(flow.problem != nil)
            #expect(flow.candidate == nil)
            #expect(h.tempFiles.isEmpty)
        }

        @Test("录完：原始录音立刻删、候选在 tmp；点「用这个声音」之前离开，什么都不留")
        func leaveBeforeSave() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            #expect(flow.step == .review)
            let candidate = try #require(flow.candidate)
            #expect(h.tempFiles == [candidate.lastPathComponent])  // 原始录音已删
            await flow.makePreview(text: "七点了，该做PPT了")
            #expect(flow.previewURL != nil)
            #expect(h.sampleFiles.isEmpty)

            flow.leave()
            #expect(h.tempFiles.isEmpty)
            #expect(h.service.myVoice() == nil)
            #expect(h.sampleFiles.isEmpty)
        }

        @Test("重录：删掉候选和试听，回到录音")
        func rerecord() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            await flow.makePreview(text: "七点了")
            flow.rerecord()
            #expect(flow.step == .record)
            #expect(flow.candidate == nil)
            #expect(h.tempFiles.isEmpty)
        }

        @Test("太短：提示重录，原始录音和候选都不留")
        func tooShort() async throws {
            let h = try Harness()
            let flow = MyVoiceFlow(alarms: h.service, mic: FakeMic(.granted), recorder: FakeRecorder(), tempDir: h.store.tempDir,
                                   process: { _, _ in throw SampleProcessor.Failure.tooShort })
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            #expect(flow.step == .record)
            #expect(flow.problem == SampleProcessor.Failure.tooShort.message)
            #expect(h.tempFiles.isEmpty)
        }

        @Test("没经过同意那一步：有候选也不合成试听、不保存")
        func noConsentNoPreview() async throws {
            let h = try Harness()
            let runtime = FakeZipVoiceRuntime()
            _ = try h.withMyVoiceEngine(runtime)
            let flow = make(h, mic: FakeMic(.granted))
            await flow.checkMicrophone()                           // 绕过同意直接进录音
            flow.startRecording()
            await flow.stopRecording()
            #expect(flow.candidate != nil)
            await flow.makePreview(text: "七点了")
            #expect(flow.previewURL == nil)
            #expect(runtime.calls.isEmpty)
            try await flow.save(makeDefault: false)
            #expect(h.service.myVoice() == nil)
            flow.leave()
        }

        @Test("保存途中离开页面：候选不被提前删，保存照样成功，结束后临时文件清掉")
        func leaveWhileSaving() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            let candidate = try #require(flow.candidate)
            let busy = Task { try await h.service.gate.run { try await Task.sleep(for: .milliseconds(300)) } }
            try await Task.sleep(for: .milliseconds(20))
            let saving = Task { try await flow.save(makeDefault: false) }
            while !flow.saving { try await Task.sleep(for: .milliseconds(5)) }
            flow.leave()
            #expect(FileManager.default.fileExists(atPath: candidate.path))
            try await saving.value
            _ = try? await busy.value
            #expect(h.service.myVoice() != nil)
            #expect(h.tempFiles.isEmpty)
            await h.service.waitForPendingReconcile()
        }

        @Test("重录时作废在途的旧试听：新候选能马上合成，旧结果不留")
        func rerecordCancelsOldPreview() async throws {
            let h = try Harness()
            let runtime = FakeZipVoiceRuntime()
            let hold = DispatchSemaphore(value: 0)
            runtime.gate = hold
            _ = try h.withMyVoiceEngine(runtime)
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            let old = Task { await flow.makePreview(text: "七点了") }
            while runtime.calls.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            flow.rerecord()
            #expect(flow.previewing == false)
            flow.startRecording()
            await flow.stopRecording()
            let newCandidate = try #require(flow.candidate)
            runtime.gate = nil
            hold.signal()
            await old.value
            #expect(flow.previewURL == nil)                        // 旧试听已作废，结果不落到新候选上
            await flow.makePreview(text: "八点了")
            #expect(flow.previewURL != nil)
            #expect(runtime.calls.last?.text == "八点了")
            await h.service.gate.idle()
            try await Task.sleep(for: .milliseconds(100))           // 等旧的那次在队列上跑完、被丢弃
            let expected = Set([newCandidate.lastPathComponent, flow.previewURL!.lastPathComponent])
            #expect(Set(h.tempFiles) == expected)
            flow.leave()
        }

        @Test("保存成功但设默认失败：如实报 SavedButNotDefault，声音已经在")
        func savedButNotDefault() async throws {
            let h = try Harness()
            let dir = try FakeZipModelDir()
            _ = try h.withMyVoiceEngine(dir: dir)
            try await h.setUpVoices()
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            try dir.remove(ZipVoiceFiles.vocoder)                  // 保存后这一行会是 unavailable，设不成默认
            await #expect(throws: MyVoiceFlow.SavedButNotDefault.self) { try await flow.save(makeDefault: true) }
            #expect(h.service.myVoice() != nil)
            #expect(h.service.profile.defaultVoiceID != h.service.myVoice()?.id)
            #expect(h.tempFiles.isEmpty)
            await h.service.waitForPendingReconcile()
        }

        @Test("点「用这个声音」并设为默认：落盘、成为默认；临时文件清掉")
        func save() async throws {
            let h = try Harness()
            _ = try h.withMyVoiceEngine()
            try await h.setUpVoices()
            let flow = make(h, mic: FakeMic(.granted))
            flow.consented = true
            await flow.continueFromConsent()
            flow.startRecording()
            await flow.stopRecording()
            try await flow.save(makeDefault: true)
            let row = try #require(h.service.myVoice())
            #expect(row.consentAt == h.clock)
            #expect(h.service.profile.defaultVoiceID == row.id)
            #expect(h.sampleFiles == [row.sampleFile!])
            #expect(h.tempFiles.isEmpty)
            await h.service.waitForPendingReconcile()
        }
    }
}

final class OrderLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func add(_ e: String) { lock.withLock { entries.append(e) } }
    func reset() { lock.withLock { entries = [] } }
    var items: [String] { lock.withLock { entries } }
}
