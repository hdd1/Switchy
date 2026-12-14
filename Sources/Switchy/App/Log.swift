import Foundation
import os

/// Журнал Switchy (на английском, как и код). Пишет только служебные события, числа и длительности —
/// **никогда набранный текст**.
///
/// Читать: `log show --last 1h --info --predicate 'subsystem == "app.switchy.Switchy"'`
enum Log {
    static let logger = Logger(subsystem: "app.switchy.Switchy", category: "core")

    static func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    /// Выполняет `work` и пишет в журнал, если оно заняло дольше `threshold` секунд.
    @discardableResult
    static func timed<T>(_ name: String, threshold: TimeInterval = 0.05, _ work: () throws -> T) rethrows -> T {
        let start = ProcessInfo.processInfo.systemUptime
        defer {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            if elapsed >= threshold {
                notice("slow: \(name) — \(Int(elapsed * 1000)) ms")
            }
        }
        return try work()
    }
}
