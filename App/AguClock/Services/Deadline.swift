import Foundation

/// 一次保存的总截止时间（8.3）。三个时刻创建时一次算好，从发起方第一行代码开始算（含排队）。
struct Deadline {
    let targetEngineUntil: ContinuousClock.Instant   // 目标声音引擎最晚用到这里
    let systemVoiceUntil: ContinuousClock.Instant    // 系统声音最晚用到这里；之后只剩预约和保存
    let end: ContinuousClock.Instant                 // 到了还没发起预约就不再发起

    init(target: Duration, system: Duration, total: Duration, from start: ContinuousClock.Instant = .now) {
        targetEngineUntil = start + target
        systemVoiceUntil = start + system
        end = start + total
    }

    /// App 内保存闹钟：30 秒，目标引擎到第 22 秒，系统声音到第 27 秒
    static func app() -> Deadline { Deadline(target: .seconds(22), system: .seconds(27), total: .seconds(30)) }
    /// 倒计时（任何入口）：10 秒，5 / 8
    static func timer() -> Deadline { Deadline(target: .seconds(5), system: .seconds(8), total: .seconds(10)) }
    /// 维护（对账），每个闹钟各算各的
    static func maintenance() -> Deadline { Deadline(target: .seconds(22), system: .seconds(27), total: .seconds(30)) }
}

/// 串行闸门（4.1）：所有改库或改系统闹钟的操作排成一条任务链。
/// 每个操作跑在闸门自己起的任务里，不随调用方取消；调用方只是等结果。
@MainActor
final class SerialGate {
    private var tail: Task<Void, Never>?

    func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task<T, Error> { @MainActor in
            await previous?.value
            return try await operation()
        }
        tail = Task { @MainActor in _ = await task.result }
        return try await task.value
    }

    /// 等闸门里已排队的操作全部结束（测试和调试用）
    func idle() async {
        await tail?.value
    }
}
