import Foundation

enum ClaudeUsageFetcher {
    static let maxSampleAge: Int64 = 15 * 60 * 1000

    static func fetch() -> ProviderRateLimits {
        guard let data = try? Data(contentsOf: UsagePaths.claudeStatusFile) else {
            return .placeholder(provider: .claude, status: .unavailable,
                                error: "Waiting for a recent response in Claude Code")
        }
        return parse(data)
    }

    static func parse(_ data: Data, now: Int64 = RateLimitFormatting.nowMs) -> ProviderRateLimits {
        guard let snapshot = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let timestamp = snapshot["updatedAt"] as? Int64,
              timestamp > 0, timestamp <= now, now - timestamp < maxSampleAge else {
            return .placeholder(provider: .claude, status: .error, error: "Waiting for a recent response in Claude Code")
        }

        func read(_ key: String, minutes: Int) -> RateLimitWindow? {
            guard let raw = snapshot[key] as? [String: Any] else { return nil }
            return RateLimitFormatting.window(used: raw["used_percentage"], minutes: minutes, reset: raw["resets_at"], now: now)
        }

        var limits = ProviderRateLimits.placeholder(provider: .claude, status: .ok)
        limits.session = read("five_hour", minutes: 300)
        limits.weekly = read("seven_day", minutes: 10_080)
        limits.updatedAt = timestamp
        limits.sampleExpiresAt = timestamp + maxSampleAge
        limits.usageMetadata = UsageRateLimitMetadata(source: .cli)
        if limits.hasUsableWindows { return limits }
        return .placeholder(provider: .claude, status: .error, error: "Claude Code did not report subscription limits for this session")
    }
}

/// Cancellation for the shared polling cycle and its subprocesses.
final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
}
