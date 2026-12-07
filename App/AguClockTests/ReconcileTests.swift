import Foundation
import SwiftData
import Testing
@testable import AguClock

// MARK: - ensureScheduled

extension ServiceTests {
    @MainActor @Suite("ensureScheduled")
    struct Ensure {
        @Test("换新 id 的那次保存之后、预约之前，状态已经是 pending")
        func pendingBeforeSchedule() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            h.gateway.removeAll()                                       // 系统里丢了
            var seen: (AlarmStatus, Bool)?
            h.gateway.onSchedule = { req in
                let item = h.item(s.id)!
                seen = (item.status, item.systemAlarmID == req.id)
            }
            await h.service.reconcileNow()
            #expect(seen?.0 == .pending)
            #expect(seen?.1 == true)
            #expect(h.item(s.id)?.status == .active)
        }

        @Test("补排抛错：记录是 pending + notScheduled，不是 active；过点后判「已过期」而不是「已响过」")
        func failedRescheduleThenExpired() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            h.gateway.removeAll()
            h.gateway.scheduleError = InjectedError()
            await h.service.reconcileNow()
            let item = try #require(h.item(s.id))
            #expect(item.status == .pending)
            #expect(item.issue == .notScheduled)
            h.gateway.scheduleError = nil
            h.gateway.removeAll()
            h.clock = h.clock.addingTimeInterval(2 * 3600)
            await h.service.reconcileNow()
            #expect(item.status == .ended)
            #expect(item.endReason == .expired)
        }

        @Test("合成花掉时间后，预约紧前的时间检查生效")
        func slowSynthesisPastTime() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.system.onSynthesize = { h.clock = h.clock.addingTimeInterval(180) }   // 合成「花了」3 分钟
            await #expect(throws: AlarmServiceError.pastTime) {
                try await h.service.save(h.once(minutesFromNow: 2), deadline: .app())
            }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.items.isEmpty)
            #expect(h.soundFiles.isEmpty)
        }
    }
}

// MARK: - 对账

extension ServiceTests {
    @MainActor @Suite("对账")
    struct Reconcile {
        @Test("缺失的补排：换新 id，旧 id 查过后回收，出提示")
        func missingRescheduled() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let old = try #require(h.item(s.id)?.systemAlarmID)
            h.gateway.removeAll()
            await h.service.reconcileNow()
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(item.systemAlarmID != old)
            #expect(Set(h.gateway.stored.keys) == [item.systemAlarmID!])
            #expect(h.service.status.banner != nil)
            #expect(h.isClean())
        }

        @Test("pending 的一律重新预约：旧 id（其实落地了）进待回收被撤掉")
        func pendingGetsNewIdOldCancelled() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let item = try #require(h.item(s.id))
            let s0 = try #require(item.systemAlarmID)
            item.status = .pending                                       // 模拟「预约成功后、写 active 前崩溃」
            try h.service.context.save()
            await h.service.reconcileNow()
            #expect(item.status == .active)
            #expect(item.systemAlarmID != s0)
            #expect(h.gateway.cancelCalls.contains(s0))
            #expect(h.isClean())
        }

        @Test("已响过：曾成功预约 + 时刻已过 + 系统里没了；归档时清空铃声和预约字段，文件最终删掉")
        func firedArchived() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 30), deadline: .app())
            let item = try #require(h.item(s.id))
            let file = try #require(item.soundFileName)
            h.gateway.remove(item.systemAlarmID)                         // 响完被系统移除
            h.clock = h.clock.addingTimeInterval(31 * 60)
            await h.service.reconcileNow()
            #expect(item.status == .ended)
            #expect(item.endReason == .fired)
            #expect(item.soundFileName == nil && item.renderKey == nil && item.systemAlarmID == nil)
            #expect(!h.soundFiles.contains(file))
            #expect(h.retired.isEmpty)
        }

        @Test("时区变了、钟面时间还在将来：按新时区重排，不受 10 分钟窗口限制")
        func timeZoneFutureReschedules() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 8), deadline: .app())   // 08:08 上海，8 分钟内
            let item = try #require(h.item(s.id))
            let oldFire = try #require(item.scheduledFireDate)
            let s1 = item.systemAlarmID
            h.tz = TimeZone(identifier: "Asia/Bangkok")!                  // 08:08 曼谷 = 09:08 上海
            await h.service.reconcileNow()
            #expect(item.scheduledFireDate == oldFire.addingTimeInterval(3600))
            #expect(item.systemAlarmID != s1)
            #expect(h.gateway.stored.count == 1)
            #expect(h.service.status.banner?.contains("时区") == true)
        }

        @Test("时区变了、钟面时间已过但原预约还没响：不动，标 keepsOldTime")
        func timeZonePastKeepsOldTime() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.onceAt(hour: 8, minute: 30), deadline: .app())
            h.gateway.resetCounters()
            h.tz = TimeZone(identifier: "Asia/Tokyo")!                    // 08:30 东京 = 07:30 上海，已过
            await h.service.reconcileNow()
            let item = try #require(h.item(s.id))
            #expect(item.status == .active)
            #expect(item.issue == .keepsOldTime)
            #expect(h.gateway.scheduleCalls.isEmpty && h.gateway.cancelCalls.isEmpty)
        }

        @Test("时区变了、原预约 30 秒内就要响：不动")
        func timeZoneWithin30sUntouched() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 1), deadline: .app())
            let item = try #require(h.item(s.id))
            let fire = item.scheduledFireDate
            h.gateway.resetCounters()
            h.clock = h.clock.addingTimeInterval(40)
            h.tz = TimeZone(identifier: "Asia/Bangkok")!
            await h.service.reconcileNow()
            #expect(item.scheduledFireDate == fire)
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.retired.isEmpty)
        }

        @Test("倒计时不因时区重排；响过后记录直接删除、铃声回收")
        func timerIgnoresTimeZoneAndIsDeletedAfterFire() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.timer(30), deadline: .timer())
            let item = try #require(h.item(s.id))
            let fire = item.scheduledFireDate
            #expect(fire == h.clock.addingTimeInterval(30 * 60))
            h.gateway.resetCounters()
            h.tz = TimeZone(identifier: "America/New_York")!
            await h.service.reconcileNow()
            #expect(item.scheduledFireDate == fire)
            #expect(h.gateway.scheduleCalls.isEmpty)
            h.gateway.remove(item.systemAlarmID)
            h.clock = h.clock.addingTimeInterval(31 * 60)
            await h.service.reconcileNow()
            #expect(h.items.isEmpty)
            #expect(h.soundFiles.isEmpty)
            #expect(h.retired.isEmpty)
        }

        @Test("关着且已过期的一次性闹钟被归档")
        func disabledExpiredArchived() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            try await h.service.setEnabled(id: s.id, false, deadline: .app())
            h.clock = h.clock.addingTimeInterval(2 * 3600)
            await h.service.reconcileNow()
            let item = try #require(h.item(s.id))
            #expect(item.status == .ended)
            #expect(item.endReason == .expired)
            #expect(h.soundFiles.isEmpty)
        }

        @Test("未知预约不被取消，只报告；用户手动清理才取消")
        func unknownNotCancelled() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            _ = try await h.service.save(h.weekly(), deadline: .app())
            let unknown = h.gateway.injectUnknown()
            await h.service.reconcileNow()
            #expect(!h.gateway.cancelCalls.contains(unknown))
            #expect(h.service.status.unknownAlarmIDs == [unknown])
            await h.service.cleanUpUnknownAlarms()
            #expect(h.gateway.stored[unknown] == nil)
            #expect(h.service.status.unknownAlarmIDs.isEmpty)
        }

        @Test("读列表失败：中止本轮，不改任何东西")
        func listFailureAborts() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            h.gateway.removeAll()
            h.gateway.listFails = true
            h.gateway.resetCounters()
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.item(s.id)?.status == .active)
            #expect(h.service.status.lastProblem != nil)
        }

        @Test("没权限：对账什么都不动")
        func notAuthorizedDoesNothing() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.once(minutesFromNow: 60), deadline: .app())
            let item = try #require(h.item(s.id))
            let sid = item.systemAlarmID
            h.gateway.authorization = .denied
            h.gateway.removeAll()
            h.gateway.resetCounters()
            h.clock = h.clock.addingTimeInterval(2 * 3600)
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty && h.gateway.cancelCalls.isEmpty)
            #expect(item.status == .active && item.systemAlarmID == sid)
        }

        @Test("不空转：目标声音一直不可用时，连续两轮对账预约和取消都是 0")
        func noSpinWhenTargetUnavailable() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .fail
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            #expect(s.sound == .systemVoice)
            #expect(h.item(s.id)?.voiceFallback == true)
            h.gateway.resetCounters()
            let tries = h.clone.calls
            await h.service.reconcileNow()
            await h.service.reconcileNow()
            #expect(h.clone.calls > tries)                          // 确实又试过目标声音
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(h.retired.isEmpty)
            #expect(h.soundFiles == [h.item(s.id)!.soundFileName!])
        }

        @Test("不空转：系统声音一直合成失败（默认铃声）时，连续多轮对账系统预约零变化")
        func noSpinDefaultRingtoneWhenSystemFails() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            h.system.behavior = .fail
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            #expect(s.sound == .defaultRingtone)
            h.gateway.resetCounters()
            for _ in 0..<3 { await h.service.reconcileNow() }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
            #expect(h.retired.isEmpty)
        }

        @Test("不空转：设备上没有任何系统声音时，连续多轮对账系统预约零变化")
        func noSpinWithoutAnySystemVoice() async throws {
            let h = try Harness()
            h.system.voices = []
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            #expect(s.sound == .defaultRingtone)
            h.gateway.resetCounters()
            for _ in 0..<3 { await h.service.reconcileNow() }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
        }

        @Test("不空转：母带丢了，第一轮换成默认铃声，之后连续多轮系统预约零变化")
        func noSpinWhenRecordingMissing() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let tmp = try ToneFile.make(in: h.store.tempDir, seconds: 1, sampleRate: 44_100).fileURL
            var draft = h.once(minutesFromNow: 120)
            draft.sound = .recording(tmp)
            let s = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(s.id))
            try FileManager.default.removeItem(at: h.store.recordingURL(item.recordingFile!))
            try FileManager.default.removeItem(at: h.store.soundURL(item.soundFileName!))
            await h.service.reconcileNow()
            #expect(item.soundFileName == nil && item.issue == .recordingMissing && item.status == .active)
            h.gateway.resetCounters()
            for _ in 0..<3 { await h.service.reconcileNow() }
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
        }

        @Test("铃声文件丢了、目标声音不可用：auto 退到系统声音补上文件")
        func autoFallbackOnlyWhenFileMissing() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            let item = try #require(h.item(s.id))
            #expect(item.voiceFallback == false)
            try FileManager.default.removeItem(at: h.store.soundURL(item.soundFileName!))
            h.clone.behavior = .fail
            await h.service.reconcileNow()
            #expect(item.voiceFallback == true)
            #expect(item.renderKey?.contains("|sys.best|") == true)
            #expect(h.store.soundExists(item.soundFileName))
            #expect(h.isClean())
        }

        @Test("时区改回来后 keepsOldTime 被清除")
        func keepsOldTimeClearedWhenTimeZoneRestored() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.onceAt(hour: 8, minute: 30), deadline: .app())
            h.tz = TimeZone(identifier: "Asia/Tokyo")!
            await h.service.reconcileNow()
            #expect(h.item(s.id)?.issue == .keepsOldTime)
            h.tz = TimeZone(identifier: "Asia/Shanghai")!
            await h.service.reconcileNow()
            #expect(h.item(s.id)?.issue == nil)
            #expect(h.item(s.id)?.status == .active)
        }

        @Test("结束满 30 天的记录被删除，母带一起回收")
        func purgeOldEnded() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let tmp = try ToneFile.make(in: h.store.tempDir, seconds: 1, sampleRate: 44_100).fileURL
            var draft = h.once(minutesFromNow: 30)
            draft.sound = .recording(tmp)
            let s = try await h.service.save(draft, deadline: .app())
            let item = try #require(h.item(s.id))
            let rec = try #require(item.recordingFile)
            h.gateway.remove(item.systemAlarmID)
            h.clock = h.clock.addingTimeInterval(31 * 60)
            await h.service.reconcileNow()
            #expect(item.status == .ended)
            #expect(h.store.recordingExists(rec))                      // 已结束的保留母带
            h.clock = h.clock.addingTimeInterval(29 * 24 * 3600)
            await h.service.reconcileNow()
            #expect(h.item(s.id) != nil)                               // 还没满 30 天
            h.clock = h.clock.addingTimeInterval(2 * 24 * 3600)
            await h.service.reconcileNow()
            #expect(h.item(s.id) == nil)
            #expect(!h.store.recordingExists(rec))
            #expect(h.retired.isEmpty)
        }

        @Test("目标声音恢复后，对账把系统声音换回目标声音")
        func fallbackRefreshedWhenTargetRecovers() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .fail
            let s = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            h.clone.behavior = .ok
            await h.service.reconcileNow()
            let item = try #require(h.item(s.id))
            #expect(item.voiceFallback == false)
            #expect(item.renderKey?.contains("|clone-1|") == true)
            #expect(h.isClean())
        }

        @Test("10 分钟内要响的不换声音")
        func noVoiceRefreshWithin10Minutes() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .fail
            let s = try await h.service.save(h.once(minutesFromNow: 5), deadline: .app())
            h.clone.behavior = .ok
            h.gateway.resetCounters()
            await h.service.reconcileNow()
            #expect(h.item(s.id)?.voiceFallback == true)
            #expect(h.gateway.scheduleCalls.isEmpty)
        }

        @Test("改全局称呼后对账：跟随全局的闹钟换成新句子")
        func nicknameChangeRerenders() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let rounds = h.service.reconcileRounds
            try await h.service.setNickname("小王")
            await h.service.waitForPendingReconcile()      // 只等 setNickname 自己触发的那一轮
            #expect(h.service.reconcileRounds > rounds)
            let item = try #require(h.item(s.id))
            #expect(item.displayText == "7点了，小王该健身了")
            #expect(item.renderKey?.hasSuffix("七点了，小王该健身了") == true)
            #expect(h.gateway.requests[item.systemAlarmID!]?.title == "7点了，小王该健身了")
            #expect(h.isClean())
        }

        @Test("合并：对账运行中被触发 5 次，结束后只补跑 1 轮")
        func coalescing() async throws {
            let h = try Harness()
            try await h.setUpVoices(cloneAsDefault: true)
            h.clone.behavior = .fail
            _ = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            h.clone.behavior = .delay(.milliseconds(300))           // 让第一轮忙一会儿
            let before = h.service.reconcileRounds
            h.service.requestReconcile()
            try await Task.sleep(for: .milliseconds(100))            // 第一轮正在跑（卡在 300ms 的合成里）
            for _ in 0..<5 { h.service.requestReconcile() }
            await h.service.reconcileNow()
            #expect(h.service.reconcileRounds - before == 2)
        }

        @Test("renderKey 是明文：两次「冷启动」之间算出的值相同，对账不产生替换")
        func renderKeyStableAcrossColdStart() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            _ = try await h.service.save(h.weekly(), deadline: .app())
            _ = try await h.service.save(h.once(minutesFromNow: 120), deadline: .app())
            h.replaceService()                                       // 新的服务实例
            await h.service.syncVoices()
            h.gateway.resetCounters()
            await h.service.reconcileNow()
            #expect(h.gateway.scheduleCalls.isEmpty)
            #expect(h.gateway.cancelCalls.isEmpty)
        }
    }
}

// MARK: - 待回收与声音目录

extension ServiceTests {
    @MainActor @Suite("待回收与声音目录")
    struct RetiredAndCatalog {
        @Test("待回收里的文件仍被某个闹钟引用：文件不删，本行保留")
        func referencedFileKeepsRow() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let s = try await h.service.save(h.weekly(), deadline: .app())
            let file = try #require(h.item(s.id)?.soundFileName)
            let row = RetiredResource(systemAlarmID: nil, soundFileName: file, createdAt: h.clock)
            h.service.context.insert(row)
            try h.service.context.save()
            #expect(h.service.processRetired(row, userInitiated: false) == .kept)
            #expect(h.soundFiles.contains(file))
            #expect(h.retired.count == 1)
        }

        @Test("没权限时待回收不动")
        func retiredSkippedWithoutAuthorization() async throws {
            let h = try Harness()
            try await h.setUpVoices()
            let unknown = h.gateway.injectUnknown()
            let row = RetiredResource(systemAlarmID: unknown, createdAt: h.clock)
            h.service.context.insert(row)
            try h.service.context.save()
            h.gateway.authorization = .denied
            #expect(h.service.processRetired(row, userInitiated: true) == .kept)
            #expect(h.gateway.cancelCalls.isEmpty)
        }

        @Test("VoiceCatalog.sync：两次同步 id 不变；消失的标 unavailable 不删行；再出现标回 ready")
        func catalogSync() async throws {
            let h = try Harness()
            await h.service.syncVoices()
            let first = h.service.catalog.bestSystemVoice(context: h.service.context)
            let firstID = try #require(first?.id)
            #expect(h.service.profile.defaultVoiceID == firstID)
            await h.service.syncVoices()
            #expect(h.service.catalog.bestSystemVoice(context: h.service.context)?.id == firstID)

            h.system.voices = [EngineVoice(ref: "sys.other", name: "系统声音乙", rank: 2)]
            await h.service.syncVoices()
            let row = try #require(h.service.fetchVoice(firstID))
            #expect(row.stateRaw == VoiceState.unavailable.rawValue)

            h.system.voices = [EngineVoice(ref: "sys.best", name: "系统声音甲", rank: 0)]
            await h.service.syncVoices()
            #expect(h.service.fetchVoice(firstID)?.isReady == true)
            let count = try h.service.context.fetchCount(FetchDescriptor<Voice>())
            #expect(count == 2)
        }
    }
}
