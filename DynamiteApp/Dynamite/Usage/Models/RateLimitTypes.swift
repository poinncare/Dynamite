//
//  RateLimitTypes.swift
//  Dynamite — ported from Orca src/shared/rate-limit-types.ts
//

import CoreFoundation
import Foundation
import SwiftUI

struct RateLimitWindow: Equatable, Sendable, Codable {
    /// Percentage of the window consumed (0–100).
    var usedPercent: Double
    /// Window duration in minutes: 300 (5h) or 10080 (7d).
    var windowMinutes: Int
    /// Unix ms timestamp when the window resets, if known.
    var resetsAt: Int64?
    /// Human-readable reset description, e.g. "2:30 PM" or "Thu".
    var resetDescription: String?
}

enum ProviderRateLimitStatus: String, Equatable, Sendable, Codable {
    case idle
    case fetching
    case ok
    case partial
    case error
    case unavailable
}

struct RateLimitBucket: Equatable, Sendable, Codable {
    var name: String
    var usedPercent: Double
    var windowMinutes: Int
    var resetsAt: Int64?
    var resetDescription: String?

    var asWindow: RateLimitWindow {
        RateLimitWindow(
            usedPercent: usedPercent,
            windowMinutes: windowMinutes,
            resetsAt: resetsAt,
            resetDescription: resetDescription
        )
    }
}

enum UsageRateLimitSource: String, Equatable, Sendable, Codable {
    case oauth
    case cli
    case web
}

enum UsageRateLimitFailureKind: String, Equatable, Sendable, Codable {
    case missingCredentials = "missing-credentials"
    case staleToken = "stale-token"
    case refreshableCredentialsWithoutToken = "refreshable-credentials-without-token"
    case delegatedRefreshRequired = "delegated-refresh-required"
    case deferredByLiveSession = "deferred-by-live-session"
    case keychainUnavailable = "keychain-unavailable"
    case missingScope = "missing-scope"
    case network
    case server
    case parse
    case rateLimited = "rate-limited"
    case cliUnavailable = "cli-unavailable"
    case usageUnavailable = "usage-unavailable"
    case unknown
}

struct UsageRateLimitMetadata: Equatable, Sendable, Codable {
    var source: UsageRateLimitSource?
    var attemptedSources: [UsageRateLimitSource]?
    var failureKind: UsageRateLimitFailureKind?
    var credentialSource: String?
    var authProvenance: String?
    var deferredByLiveClaudeSession: Bool?
    var lastSuccessfulSource: UsageRateLimitSource?
}

enum UsageProviderID: String, CaseIterable, Identifiable, Sendable, Codable {
    case claude
    case codex
    case gemini
    case opencodeGo = "opencode-go"
    case kimi
    case minimax
    case grok
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .opencodeGo: return "OpenCode Go"
        case .kimi: return "Kimi"
        case .minimax: return "MiniMax"
        case .grok: return "Grok Build"
        case .antigravity: return "Antigravity"
        }
    }

    /// SF Symbol used when no custom logo asset is available.
    var systemImage: String {
        switch self {
        case .claude: return "brain.head.profile"
        case .codex: return "terminal"
        case .gemini: return "sparkles"
        case .opencodeGo: return "chevron.left.forwardslash.chevron.right"
        case .kimi: return "moon.stars"
        case .minimax: return "waveform"
        case .grok: return "x.circle"
        case .antigravity: return "atom"
        }
    }
}

struct UsageAccount: Equatable, Sendable, Codable {
    var id: String
    var label: String
    var isActive: Bool
    var managedProviderID: String?
}

struct ProviderRateLimits: Equatable, Sendable, Identifiable, Codable {
    var provider: UsageProviderID
    var session: RateLimitWindow?
    var weekly: RateLimitWindow?
    var fableWeekly: RateLimitWindow?
    var monthly: RateLimitWindow?
    var buckets: [RateLimitBucket]?
    var updatedAt: Int64
    var error: String?
    var status: ProviderRateLimitStatus
    var usageMetadata: UsageRateLimitMetadata?
    var account: UsageAccount? = nil
    var billingResetAt: Int64? = nil
    var sampleExpiresAt: Int64? = nil

    var id: String { account.map { "\(provider.rawValue):\($0.id)" } ?? provider.rawValue }

    var hasUsableWindows: Bool {
        session != nil || weekly != nil || monthly != nil || fableWeekly != nil
            || (buckets?.isEmpty == false)
    }

    func presenting(at date: Date) -> Self {
        guard status == .ok else { return self }
        let now = Int64(date.timeIntervalSince1970 * 1000)
        func current(_ window: RateLimitWindow?) -> RateLimitWindow? {
            if let sampleExpiresAt, sampleExpiresAt <= now { return nil }
            if let reset = window?.resetsAt, reset <= now { return nil }
            return window
        }
        var result = self
        result.session = current(session)
        result.weekly = current(weekly)
        result.fableWeekly = current(fableWeekly)
        result.monthly = current(monthly)
        result.buckets = buckets?.filter { current($0.asWindow) != nil }
        if result.hasUsableWindows { return result }
        result.status = .error
        result.error = "Waiting for updated usage after reset"
        return result
    }

    static func placeholder(
        provider: UsageProviderID,
        status: ProviderRateLimitStatus,
        error: String? = nil
    ) -> ProviderRateLimits {
        ProviderRateLimits(
            provider: provider,
            session: nil,
            weekly: nil,
            fableWeekly: nil,
            monthly: nil,
            buckets: nil,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
            error: error,
            status: status,
            usageMetadata: nil
        )
    }
}

struct RateLimitState: Equatable, Sendable {
    private var rowsByProvider: [UsageProviderID: [ProviderRateLimits]] = [:]

    static let empty = RateLimitState()

    subscript(provider: UsageProviderID) -> [ProviderRateLimits] {
        get { rowsByProvider[provider, default: []] }
        set { rowsByProvider[provider] = newValue }
    }

    mutating func beginRefresh(for providers: some Sequence<UsageProviderID>) {
        for provider in providers {
            let existing = self[provider]
            let loading = ProviderRateLimits.placeholder(provider: provider, status: .fetching)
            self[provider] = existing.isEmpty ? [loading] : existing.map { row in
                var pending = loading
                pending.account = row.account
                return pending
            }
        }
    }
}

enum RateLimitFormatting {
    static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func percent(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let used = number.doubleValue
        guard used.isFinite, used >= 0 else { return nil }
        return min(100, used)
    }

    static func window(used: Any?, minutes: Int?, reset: Any?, now: Int64 = nowMs) -> RateLimitWindow? {
        guard let usedPercent = percent(used) else { return nil }
        let resetTime = parseResetTimestamp(reset)
        if let resetTime, resetTime <= now { return nil }
        return .init(usedPercent: usedPercent, windowMinutes: max(0, minutes ?? 0),
                     resetsAt: resetTime, resetDescription: resetDescription(fromMs: resetTime))
    }

    static func parseResetTimestamp(_ value: Any?) -> Int64? {
        func milliseconds(_ number: Double) -> Int64? {
            guard number.isFinite, number > 0 else { return nil }
            let ms = number > 10_000_000_000 ? number : number * 1000
            // Reject unrepresentable values before converting from JSON numbers.
            guard ms < Double(Int64.max) else { return nil }
            return Int64(ms)
        }

        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return milliseconds(number.doubleValue)
        }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return nil }
            if let numeric = Double(trimmed) { return milliseconds(numeric) }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: trimmed) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: trimmed) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
            if let date = ISO8601DateFormatter().date(from: trimmed) {
                return Int64(date.timeIntervalSince1970 * 1000)
            }
        }
        return nil
    }

    static func resetDescription(fromMs ms: Int64?) -> String? {
        guard let ms else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let f = DateFormatter()
            f.dateStyle = .none
            f.timeStyle = .short
            return f.string(from: date)
        }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("E HH:mm")
        return f.string(from: date)
    }

    static func resetDescription(fromISO iso: String?) -> String? {
        guard let iso, let ms = parseResetTimestamp(iso) else { return nil }
        return resetDescription(fromMs: ms)
    }

    static func windowLabel(minutes: Int) -> String {
        switch minutes {
        case 300: return "5h"
        case 10_080: return "wk"
        case 43_200: return "mo"
        default:
            if minutes % (24 * 60) == 0 {
                return "\(minutes / (24 * 60))d"
            }
            if minutes % 60 == 0 {
                return "\(minutes / 60)h"
            }
            return "\(minutes)m"
        }
    }

    static func barColor(usedPercent: Double) -> Color {
        // Usage urgency colors
        if usedPercent < 60 { return Color(red: 0.22, green: 0.78, blue: 0.45) }
        if usedPercent < 80 { return Color(red: 0.92, green: 0.78, blue: 0.18) }
        return Color(red: 0.92, green: 0.28, blue: 0.28)
    }
}
