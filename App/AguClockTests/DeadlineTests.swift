import AVFoundation
import Foundation
import Testing
@testable import AguClock

// MARK: - 截止时间与闸门

extension ServiceTests {
    @MainActor @Suite("截止时间与闸门")
    struct Deadlines {
        /// 目标 0.2 秒、系统声音 0.4 秒、总共 0.8 秒
        func short() -> Deadline { Deadline(target: .milliseconds(200), system: .milliseconds(400), total: .milliseconds(800)) }

        @Test("目标引擎超时 → 改用系统声音")
        func targetTimeoutFallsBackToSystem() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .delay(.seconds(2))
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: short())
            #expect(s.sound == .systemVoice)
            #expect(h.item(s.id)?.voiceFallback == true)
            #expect(h.item(s.id)?.status == .active)
        }

        @Test("系统声音也超时 → 用系统默认铃声，照样排上")
        func bothTimeoutUsesDefaultRingtone() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .delay(.seconds(2))
            h.system.behavior = .delay(.seconds(2))
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: short())
            let item = try #require(h.item(s.id))
            #expect(s.sound == .defaultRingtone)
            #expect(item.soundFileName == nil && item.voiceFallback == true)
            #expect(item.status == .active)
            #expect(h.gateway.requests[item.systemAlarmID!]?.soundFileName == nil)
            #expect(h.soundFiles.isEmpty)
        }

        @Test("排队耗尽预算：轮到自己时已过 end，不发起预约，记录删除")
        func queueExhaustsBudget() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .delay(.milliseconds(700))
            let first = Task { try await h.service.save(h.once(minutesFromNow: 60), deadline: .app()) }
            await Task.yield()
            let second = h.once(minutesFromNow: 90)
            await #expect(throws: AlarmServiceError.timeout) {
                try await h.service.save(second, deadline: Deadline(target: .milliseconds(100), system: .milliseconds(200), total: .milliseconds(300)))
            }
            _ = try await first.value
            #expect(h.item(second.id) == nil)
            #expect(h.gateway.scheduleCalls.count == 1)
            #expect(h.isClean())
        }

        @Test("迟到的合成结果不落地")
        func lateResultDoesNotLand() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .lateIgnoringCancel(0.4)
            let s = try await h.service.save(h.once(minutesFromNow: 60),
                                             deadline: Deadline(target: .milliseconds(100), system: .seconds(5), total: .seconds(10)))
            #expect(s.sound == .systemVoice)
            try await Task.sleep(for: .milliseconds(800))           // 等迟到的结果送来
            let item = try #require(h.item(s.id))
            #expect(h.soundFiles == [item.soundFileName!])
            #expect(h.tempFiles.isEmpty)
        }

        @Test("到了 end 还没发起预约 → 不发起")
        func noScheduleAfterEnd() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let draft = h.once(minutesFromNow: 60)
            await #expect(throws: AlarmServiceError.timeout) {
                try await h.service.save(draft, deadline: Deadline(target: .zero, system: .zero, total: .zero))
            }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.item(draft.id) == nil)
        }

        @Test("已经发起的预约即使超过 end 也等到返回")
        func waitsForScheduleBeyondEnd() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.scheduleDelay = .milliseconds(1500)
            let start = ContinuousClock.now
            let s = try await h.service.save(h.once(minutesFromNow: 60),
                                             deadline: Deadline(target: .seconds(1), system: .seconds(1), total: .seconds(1)))
            #expect(ContinuousClock.now - start >= .milliseconds(1500))
            #expect(h.item(s.id)?.status == .active)
        }

        @Test("不响应取消的引擎（永不返回）：保存仍在截止时间内返回，下一次保存能进闸门")
        func unresponsiveEngine() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .hangIgnoringCancel
            let start = ContinuousClock.now
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: short())
            #expect(ContinuousClock.now - start < .seconds(2))
            #expect(s.sound == .systemVoice)
            h.clone.behavior = .ok
            let s2 = try await h.service.save(h.once(minutesFromNow: 90), deadline: .app())
            #expect(s2.sound == .target)
        }

        @Test("调用方任务被取消：闸门里的操作照样跑完")
        func callerCancellationDoesNotStopOperation() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .delay(.milliseconds(200))
            var cancelledInside: Bool?
            h.gateway.onSchedule = { _ in cancelledInside = Task.isCancelled }
            let draft = h.once(minutesFromNow: 60)
            let task = Task { try await h.service.save(draft, deadline: .app()) }
            await Task.yield()
            task.cancel()
            await h.service.gate.idle()
            #expect(task.isCancelled)
            #expect(cancelledInside == false)                       // 闸门里的操作没有继承调用方的取消
            let item = try #require(h.item(draft.id))
            #expect(item.status == .active)
            #expect(item.voiceFallback == false)                    // 目标引擎没被调用方的取消打断
        }
    }
}

// MARK: - 保存失败注入

extension ServiceTests {
    @MainActor @Suite("保存失败注入")
    struct SaveFailures {
        @Test("新建：任何一处保存失败后，下一轮对账都能收拾干净", arguments: 1...6)
        func create(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.failSave(after: n)
            _ = try? await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            h.failSaveAt = []
            await h.service.reconcileNow()
            #expect(h.isClean())
        }

        @Test("编辑（替换）：任何一处保存失败后，下一轮对账都能收拾干净", arguments: 1...5)
        func edit(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            var draft = h.once(minutesFromNow: 60)
            _ = try await h.service.save(draft, deadline: .app())
            draft.task = "跑步"
            h.failSave(after: n)
            _ = try? await h.service.save(draft, deadline: .app())
            h.failSaveAt = []
            await h.service.reconcileNow()
            #expect(h.isClean())
            #expect(h.items.count == 1)
        }

        @Test("对账补排：任何一处保存失败后，下一轮对账都能收拾干净", arguments: 1...4)
        func reconcile(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            h.gateway.removeAll()
            h.service.fetchItem(s.id)?.renderKey = "stale"           // 让补排也要重新合成
            try h.service.context.save()
            h.failSave(after: n)
            await h.service.reconcileNow()
            h.failSaveAt = []
            await h.service.reconcileNow()
            #expect(h.isClean())
        }

        @Test("关开关和删除：保存失败后重试能完成，对账收拾干净", arguments: 1...2)
        func toggleAndDelete(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            h.failSave(after: n)
            try? await h.service.setEnabled(id: s.id, false, deadline: .app())
            h.failSaveAt = []
            try await h.service.setEnabled(id: s.id, false, deadline: .app())   // 重试
            #expect(h.item(s.id)?.isEnabled == false)
            await h.service.reconcileNow()
            #expect(h.isClean())
            h.failSave(after: n)
            try? await h.service.delete(id: s.id)
            h.failSaveAt = []
            try await h.service.delete(id: s.id)                             // 重试
            await h.service.reconcileNow()
            #expect(h.items.isEmpty)
            #expect(h.isClean())
        }

        @Test("打开开关：任何一处保存失败后，下一轮对账都能收拾干净", arguments: 1...5)
        func toggleOn(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            try await h.service.setEnabled(id: s.id, false, deadline: .app())
            h.service.fetchItem(s.id)?.renderKey = "stale"                 // 打开时也要重新合成
            try h.service.context.save()
            h.failSave(after: n)
            try? await h.service.setEnabled(id: s.id, true, deadline: .app())
            h.failSaveAt = []
            await h.service.reconcileNow()
            #expect(h.isClean())
        }

        @Test("编辑 pending 的闹钟：任何一处保存失败后，下一轮对账都能收拾干净", arguments: 1...5)
        func editPending(failAt n: Int) async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.authorization = .denied
            var draft = h.once(minutesFromNow: 60)
            _ = try? await h.service.save(draft, deadline: .app())
            #expect(h.item(draft.id)?.status == .pending)
            h.gateway.authorization = .authorized
            draft.task = "跑步"
            h.failSave(after: n)
            _ = try? await h.service.save(draft, deadline: .app())
            h.failSaveAt = []
            await h.service.reconcileNow()
            #expect(h.isClean())
            #expect(h.items.count == 1)
        }
    }
}

// MARK: - AudioFinalizer

extension ServiceTests {
    @MainActor @Suite("AudioFinalizer")
    struct Finalizer {
        @Test("立体声 22.05kHz 输入 → CAF 16-bit 单声道 44.1kHz，末尾约 2 秒静音")
        func outputFormat() throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agu-fin-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let raw = try ToneFile.make(in: dir, seconds: 1, sampleRate: 22_050, channels: 2)
            try AudioFinalizer.finalize(input: raw.fileURL, soundsDir: dir, fileName: "out.caf")
            let file = try AVAudioFile(forReading: dir.appendingPathComponent("out.caf"))
            let fmt = file.fileFormat.streamDescription.pointee
            #expect(fmt.mFormatID == kAudioFormatLinearPCM)
            #expect(fmt.mBitsPerChannel == 16)
            #expect(fmt.mChannelsPerFrame == 1)
            #expect(fmt.mSampleRate == 44_100)
            let seconds = Double(file.length) / 44_100
            #expect(seconds > 2.9 && seconds < 3.3)                  // 1 秒声音 + 2 秒静音（首尾各留 80ms 内）
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".tmp-") }
            #expect(leftovers.isEmpty)
        }

        @Test("超过 29 秒报 tooLong，且不留下目标文件")
        func errors() throws {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agu-fin-\(UUID().uuidString)")
            let long = try ToneFile.make(in: dir, seconds: 28)
            #expect(throws: AudioFinalizer.Failure.tooLong) {
                try AudioFinalizer.finalize(input: long.fileURL, soundsDir: dir, fileName: "long.caf")
            }
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("long.caf").path))
        }
    }
}
