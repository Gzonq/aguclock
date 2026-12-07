import AlarmKit
import Foundation
import Testing
@testable import AguClock

/// 所有服务层单测串行执行（截止时间相关的用例对时序敏感）。
@MainActor @Suite(.serialized)
struct ServiceTests {}

// MARK: - 新建、编辑、删除

extension ServiceTests {
    @MainActor @Suite("新建与编辑")
    struct CreateEdit {
        @Test("新建一次性闹钟：排上、铃声文件存在、用的是目标声音")
        func createOnce() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(s.sound == .target)
            #expect(item.voiceFallback == false)
            #expect(item.displayText == "9点了，该健身了")
            #expect(h.gateway.stored.keys.contains(item.systemAlarmID!))
            #expect(h.soundFiles == [item.soundFileName!])
            #expect(item.renderKey!.contains("|sys.best|九点了，该健身了"))
            #expect(h.gateway.requests[item.systemAlarmID!]?.soundFileName == item.soundFileName)
        }

        @Test("新建每周闹钟：用 weekly 预约")
        func createWeekly() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(h.gateway.requests[item.systemAlarmID!]?.when == .weekly(mask: 0b10101, hour: 7, minute: 0))
        }

        @Test("新建时非权限失败：不留记录，资源被回收")
        func createFailureLeavesNothing() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.scheduleError = InjectedError()
            h.gateway.scheduleLandsDespiteError = true            // 抛错但其实落地了
            await #expect(throws: AlarmServiceError.scheduleFailed) {
                try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            }
            #expect(h.items.isEmpty)
            #expect(h.gateway.stored.isEmpty)                      // 落地的那个被待回收撤掉
            #expect(h.retired.isEmpty)
            #expect(h.soundFiles.isEmpty)
        }

        @Test("新建时没权限：记录保留为 pending + notAuthorized，开了权限后对账排上")
        func createWithoutAuthorizationKeepsPending() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.authorization = .denied
            let draft = h.once(minutesFromNow: 60)
            await #expect(throws: AlarmServiceError.notAuthorized) {
                try await h.service.save(draft, deadline: .app())
            }
            let item = try #require(h.item(draft.id))
            #expect(item.status == .pending)
            #expect(item.issue == .notAuthorized)
            #expect(h.gateway.scheduleCalls.isEmpty)
            h.gateway.authorization = .authorized
            await h.service.reconcileNow()
            #expect(item.status == .active)
            #expect(item.issue == nil)
        }

        @Test("界面保存：还没问过权限时先申请再保存")
        func appSaveRequestsAuthorizationFirst() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.authorization = .notDetermined
            let s = try await h.service.saveFromApp(h.once(minutesFromNow: 60))
            #expect(h.item(s.id)?.status == .active)
        }

        @Test("倒计时的任何失败都不留记录（没权限、预约失败）")
        func timerFailuresLeaveNothing() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.gateway.authorization = .denied
            await #expect(throws: AlarmServiceError.notAuthorized) {
                try await h.service.save(h.timer(15), deadline: .timer())
            }
            #expect(h.items.isEmpty)
            h.gateway.authorization = .authorized
            h.gateway.scheduleError = InjectedError()
            await #expect(throws: AlarmServiceError.scheduleFailed) {
                try await h.service.save(h.timer(15), deadline: .timer())
            }
            #expect(h.items.isEmpty)
            #expect(h.soundFiles.isEmpty)
        }

        @Test("校验：星期为空、时长越界、时刻已过都被拒绝")
        func validation() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            await #expect(throws: AlarmServiceError.invalid) { try await h.service.save(h.weekly(mask: 0), deadline: .app()) }
            await #expect(throws: AlarmServiceError.invalid) { try await h.service.save(h.timer(0), deadline: .timer()) }
            await #expect(throws: AlarmServiceError.invalid) { try await h.service.save(h.timer(1441), deadline: .timer()) }
            await #expect(throws: AlarmServiceError.pastTime) { try await h.service.save(h.once(minutesFromNow: -1), deadline: .app()) }
            #expect(h.items.isEmpty)
            #expect(h.gateway.scheduleCalls.isEmpty)
        }

        @Test("手写整句只有标点或空白：拒绝（念不出声）")
        func punctuationOnlySentenceRejected() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            for text in ["！！！", "……", "  ", "?!"] {
                var d = h.once(minutesFromNow: 60)
                d.sentence = .custom(text)
                await #expect(throws: AlarmServiceError.invalid) { try await h.service.save(d, deadline: .app()) }
            }
            var ok = h.once(minutesFromNow: 60)
            ok.sentence = .custom("快起床！")
            _ = try await h.service.save(ok, deadline: .app())
            #expect(h.items.count == 1)
        }

        @Test("同 id 同配置再保存一次：不产生任何预约、取消或合成")
        func idempotentSave() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let draft = h.once(minutesFromNow: 60)
            _ = try await h.service.save(draft, deadline: .app())
            h.gateway.resetCounters()
            let calls = h.system.calls
            _ = try await h.service.save(draft, deadline: .app())
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(h.system.calls == calls)
        }

        @Test("用户删除正在响的闹钟：先 stop，再确认不在，文件删掉")
        func deleteRingingStopsFirst() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            let sid = try #require(h.item(s.id)?.systemAlarmID)
            h.gateway.setAlerting(sid)
            try await h.service.delete(id: s.id)
            #expect(h.gateway.stopCalls == [sid])
            #expect(h.gateway.stored.isEmpty)
            #expect(h.items.isEmpty)
            #expect(h.retired.isEmpty)
            #expect(h.soundFiles.isEmpty)
        }

        @Test("关开关：取消系统闹钟、保留铃声文件；正在响的先 stop")
        func toggleOffKeepsFile() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let item = try #require(h.item(s.id))
            let sid = try #require(item.systemAlarmID)
            let file = try #require(item.soundFileName)
            h.gateway.setAlerting(sid)
            try await h.service.setEnabled(id: s.id, false, deadline: .app())
            #expect(h.gateway.stopCalls == [sid])
            #expect(h.gateway.stored.isEmpty)
            #expect(item.isEnabled == false && item.status == .pending && item.systemAlarmID == nil)
            #expect(h.soundFiles == [file])
            // 再打开：文件和指纹都对，不重新合成
            let calls = h.system.calls
            try await h.service.setEnabled(id: s.id, true, deadline: .app())
            #expect(item.status == .active)
            #expect(item.soundFileName == file)
            #expect(h.system.calls == calls)
        }

        @Test("打开开关失败（非权限）：isEnabled 回到 false，新 id 被回收")
        func toggleOnFailureReverts() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            try await h.service.setEnabled(id: s.id, false, deadline: .app())
            h.gateway.scheduleError = InjectedError()
            h.gateway.scheduleLandsDespiteError = true
            await #expect(throws: AlarmServiceError.scheduleFailed) {
                try await h.service.setEnabled(id: s.id, true, deadline: .app())
            }
            let item = try #require(h.item(s.id))
            #expect(item.isEnabled == false)
            #expect(item.systemAlarmID == nil)
            #expect(h.gateway.stored.isEmpty)
            #expect(h.retired.isEmpty)
        }

        @Test("原声闹钟：母带复制进 Recordings、从母带生成铃声；删除后母带被回收")
        func recordingAlarm() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let tmp = try ToneFile.make(in: h.store.tempDir, seconds: 1, sampleRate: 44_100, channels: 2).fileURL
            var draft = h.once(minutesFromNow: 60)
            draft.sound = .recording(tmp)
            let s = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(s.id))
            let rec = try #require(item.recordingFile)
            #expect(h.store.recordingExists(rec))
            #expect(FileManager.default.fileExists(atPath: tmp.path))    // 复制不是移动
            #expect(item.renderKey == "rec|\(rec)")
            #expect(item.status == .active)
            try await h.service.delete(id: s.id)
            #expect(!h.store.recordingExists(rec))
            #expect(h.soundFiles.isEmpty)
        }
    }
}

// MARK: - 替换流程

extension ServiceTests {
    @MainActor @Suite("替换流程")
    struct Replace {
        /// 建一个 60 分钟后的闹钟，返回 (harness, draft, 旧系统 id, 旧文件)
        func setUp() async throws -> (Harness, AlarmDraft, UUID, String) {
            let h = try Harness()
            try await h.setUpVoices()
            let draft = h.once(minutesFromNow: 60)
            _ = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(draft.id))
            h.gateway.resetCounters()
            return (h, draft, item.systemAlarmID!, item.soundFileName!)
        }

        func edited(_ d: AlarmDraft) -> AlarmDraft {
            var e = d
            e.task = "跑步"
            return e
        }

        /// 旧闹钟原封不动
        func expectOldIntact(_ h: Harness, _ d: AlarmDraft, _ s1: UUID, _ f1: String) throws {
            let item = try #require(h.item(d.id))
            #expect(item.systemAlarmID == s1)
            #expect(item.soundFileName == f1)
            #expect(item.task == "健身")
            #expect(item.status == .active)
            #expect(Set(h.gateway.stored.keys) == [s1])
            #expect(h.soundFiles == [f1])
            #expect(h.retired.isEmpty)
        }

        @Test("成功：先排新的、再撤旧的，旧文件删掉")
        func success() async throws {
            let (h, d, s1, f1) = try await setUp()
            _ = try await h.service.save(edited(d), deadline: .app())
            let item = try #require(h.item(d.id))
            #expect(item.task == "跑步")
            #expect(item.systemAlarmID != s1)
            #expect(Set(h.gateway.stored.keys) == [item.systemAlarmID!])
            #expect(h.gateway.cancelCalls == [s1])
            #expect(!h.soundFiles.contains(f1))
            #expect(h.soundFiles == [item.soundFileName!])
            #expect(h.retired.isEmpty)
        }

        @Test("预约新的抛错（其实落地了）：旧的原样，新 id 被待回收撤掉")
        func scheduleThrows() async throws {
            let (h, d, s1, f1) = try await setUp()
            h.gateway.scheduleError = InjectedError()
            h.gateway.scheduleLandsDespiteError = true
            await #expect(throws: AlarmServiceError.scheduleFailed) { try await h.service.save(edited(d), deadline: .app()) }
            let s2 = try #require(h.gateway.scheduleCalls.last?.id)
            #expect(h.gateway.cancelCalls == [s2])
            try expectOldIntact(h, d, s1, f1)
        }

        @Test("交换保存失败：回滚，旧的原样，新的被撤掉")
        func swapSaveFails() async throws {
            let (h, d, s1, f1) = try await setUp()
            h.failSave(after: 2)                       // 第 1 次：登记回滚凭据；第 2 次：交换
            await #expect(throws: AlarmServiceError.saveFailed) { try await h.service.save(edited(d), deadline: .app()) }
            #expect(h.gateway.scheduleCalls.count == 1)
            try expectOldIntact(h, d, s1, f1)
        }

        @Test("取消旧的抛错且仍在：新的生效，旧的留在待回收，下轮对账撤掉")
        func cancelOldFails() async throws {
            let (h, d, s1, f1) = try await setUp()
            h.gateway.cancelFails = [s1]
            _ = try await h.service.save(edited(d), deadline: .app())
            let item = try #require(h.item(d.id))
            #expect(item.task == "跑步")
            #expect(Set(h.gateway.stored.keys) == [s1, item.systemAlarmID!])
            #expect(h.retired.count == 1 && h.retired.first?.systemAlarmID == s1)
            #expect(h.soundFiles.contains(f1))         // 旧预约没确认不在，旧文件不删
            h.gateway.cancelFails = []
            await h.service.reconcileNow()
            #expect(h.isClean())
        }

        @Test("到上限：抛 limitReached，旧的原样")
        func limitReached() async throws {
            let (h, d, s1, f1) = try await setUp()
            h.gateway.scheduleError = AlarmManager.AlarmError.maximumLimitReached
            await #expect(throws: AlarmServiceError.limitReached) { try await h.service.save(edited(d), deadline: .app()) }
            try expectOldIntact(h, d, s1, f1)
        }

        @Test("旧的正在响：放弃，不预约")
        func oldRinging() async throws {
            let (h, d, s1, _) = try await setUp()
            h.gateway.setAlerting(s1)
            await #expect(throws: AlarmServiceError.ringing) { try await h.service.save(edited(d), deadline: .app()) }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(h.retired.isEmpty)
        }

        @Test("预约前复查：旧的 30 秒内要响就放弃")
        func precheckAboutToRing() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let draft = h.once(minutesFromNow: 1)          // 08:01
            _ = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(draft.id))
            let s1 = item.systemAlarmID!
            let f1 = item.soundFileName!
            h.gateway.resetCounters()
            h.clock = h.clock.addingTimeInterval(40)       // 还剩 20 秒
            var e = draft
            e.schedule = .once(year: 2026, month: 12, day: 5, hour: 9, minute: 0)
            await #expect(throws: AlarmServiceError.aboutToRing) { try await h.service.save(e, deadline: .app()) }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(item.systemAlarmID == s1)
            #expect(h.soundFiles == [f1])
            #expect(h.retired.isEmpty)
        }

        @Test("启用中的每周闹钟改成只响一次：按新配置预约，时刻等于目标时刻")
        func weeklyToOnce() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            var d = h.weekly()
            _ = try await h.service.save(d, deadline: .app())
            let old = try #require(h.item(d.id)?.systemAlarmID)
            h.gateway.resetCounters()
            d.schedule = .once(year: 2026, month: 12, day: 6, hour: 9, minute: 0)
            _ = try await h.service.save(d, deadline: .app())
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = h.tz
            let expected = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9, minute: 0)))
            let item = try #require(h.item(d.id))
            #expect(h.gateway.scheduleCalls.map(\.when) == [.fixed(expected)])
            #expect(item.kind == .once && item.status == .active)
            #expect(item.scheduledFireDate == expected)
            #expect(h.gateway.stored[old] == nil)
            h.gateway.resetCounters()
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.isClean())
        }

        @Test("启用中的只响一次改成每周：按新配置预约成 weekly，不报 pastTime")
        func onceToWeekly() async throws {
            let (h, d, s1, _) = try await setUp()
            var e = d
            e.schedule = .weekly(weekdayMask: 0b10101, hour: 7, minute: 0)
            _ = try await h.service.save(e, deadline: .app())
            let item = try #require(h.item(d.id))
            #expect(item.kind == .weekly && item.status == .active)
            #expect(item.scheduledFireDate == nil)
            #expect(h.gateway.scheduleCalls.map(\.when) == [.weekly(mask: 0b10101, hour: 7, minute: 0)])
            #expect(h.gateway.stored[s1] == nil)
            #expect(h.isClean())
        }

        @Test("改启用中的闹钟时没权限：提示没权限，什么都不留")
        func replaceWithoutAuthorization() async throws {
            let (h, d, s1, f1) = try await setUp()
            h.gateway.authorization = .denied
            await #expect(throws: AlarmServiceError.needsAuthorization) { try await h.service.save(edited(d), deadline: .app()) }
            h.gateway.authorization = .authorized
            #expect(h.gateway.scheduleCalls.isEmpty)
            try expectOldIntact(h, d, s1, f1)
        }

        @Test("只改日期：复用铃声文件，只换系统 id")
        func dateOnlyReusesFile() async throws {
            let (h, d, s1, f1) = try await setUp()
            var e = d
            e.schedule = .once(year: 2026, month: 12, day: 6, hour: 9, minute: 0)
            let calls = h.system.calls
            _ = try await h.service.save(e, deadline: .app())
            let item = try #require(h.item(d.id))
            #expect(item.soundFileName == f1)
            #expect(item.systemAlarmID != s1)
            #expect(h.system.calls == calls)
            #expect(h.soundFiles == [f1])
        }
    }
}
