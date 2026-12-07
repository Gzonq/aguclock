#if DEBUG
import Foundation

/// 调试页专用的动作（仅 Debug 构建，9.10）。这些动作故意绕过正常流程，用来在真机上制造验收场景。
extension AlarmService {
    /// 「制造缺失」：直接取消一个系统闹钟，库里的记录不动。重开 App 后对账应把它补回（A16）。
    func debugCancelSystemAlarm(_ id: UUID) {
        do { try gateway.cancel(id: id); log.add(.debugAction, system: id) }
        catch { log.add(.debugAction, system: id, error: error) }
    }

    /// 「塞一个未知系统闹钟」：7 天后响一次，不登记任何记录。对账应只报告、不删除（A16）。
    func debugInjectUnknownAlarm() async {
        let id = UUID()
        let req = ScheduleRequest(id: id, when: .fixed(now().addingTimeInterval(7 * 24 * 3600)),
                                  title: "调试：不认识的闹钟", soundFileName: nil)
        do { try await gateway.schedule(req); log.add(.debugAction, system: id) }
        catch { log.add(.debugAction, system: id, error: error) }
    }

    /// V17：把 .fixed 设到 1 分钟前，看系统怎么反应。先登记进待回收，所以无论结果如何都会被对账清掉。
    func debugSchedulePastTime() async -> String {
        let id = UUID()
        let req = ScheduleRequest(id: id, when: .fixed(now().addingTimeInterval(-60)), title: "调试：过去的时刻", soundFileName: nil)
        var result: String
        do {
            // 登记和预约在同一次闸门里，对账插不进来
            result = try await gate.run {
                self.context.insert(RetiredResource(systemAlarmID: id, createdAt: self.now()))
                try self.commit()
                do {
                    try await self.gateway.schedule(req)
                    return "系统接受了预约，没有抛错"
                } catch {
                    let ns = error as NSError
                    return "系统抛错：\(ns.domain)#\(ns.code)"
                }
            }
        } catch { return "登记失败，没有预约" }
        if let listed = try? gateway.alarms().first(where: { $0.id == id }) {
            result += "；列表里有它，状态 \(listed.state)"
        } else {
            result += "；列表里没有它"
        }
        log.add(.debugAction, system: id)
        return result
    }

    /// V15：1 分钟倒计时（B1a 不做倒计时界面）
    func debugOneMinuteTimer() async -> String {
        let draft = AlarmDraft(id: UUID(), schedule: .timer(minutes: 1), task: nil)
        do {
            let s = try await saveFromApp(draft)
            return "已排上，\(s.fireDate.map(Formatting.absolute) ?? "")"
        } catch {
            return (error as? AlarmServiceError)?.message ?? "没设成"
        }
    }

    /// V4：用默认声音合成一句试听，只在 tmp/agu 里（3.5）
    func debugPreviewDefaultVoice(text: String) async -> URL? {
        guard let voice = profile.defaultVoiceID.flatMap(fetchVoice) ?? catalog.bestSystemVoice(context: context),
              let engine = engines.engine(for: voice.engineKindRaw) else { return nil }
        guard let request = try? makeRequest(voice, text: text) else { return nil }   // 克隆类声音照样查同意
        return try? await engine.synthesize(request).fileURL
    }
}
#endif
