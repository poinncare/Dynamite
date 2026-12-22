import Foundation

enum GrokUsageFetcher {
    static func fetch(signal: CancellationToken? = nil) async -> ProviderRateLimits {
        let cli = readCLI(signal: signal).map { parseBilling($0, source: .cli) }
        if let cli, cli.hasUsableWindows { return cli }
        guard signal?.isCancelled != true else { return failure("Rate-limit fetch aborted") }

        let proxy = await readProxy()
        if let cli, cli.status == .partial, !proxy.hasUsableWindows { return cli }
        return proxy
    }

    private static func readProxy() async -> ProviderRateLimits {
        let file = UsagePaths.grokHome.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: file),
              let credentials = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            return failure("Sign in with grok login", status: .unavailable)
        }
        let sessions = credentials.filter { key, entry in
            (key == "https://auth.x.ai" || key.hasPrefix("https://auth.x.ai::"))
                && (entry["key"] as? String)?.isEmpty == false
        }
        guard sessions.count == 1, let entry = sessions.first?.value, let token = entry["key"] as? String else {
            return failure("Open Grok to select an active account", status: .unavailable)
        }
        if let expires = RateLimitFormatting.parseResetTimestamp(entry["expires_at"]), expires <= RateLimitFormatting.nowMs {
            return failure("Open Grok to renew the active session", status: .unavailable)
        }

        var request = URLRequest(url: URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!, timeoutInterval: 8)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(entry["user_id"] as? String, forHTTPHeaderField: "x-userid")
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            guard (try? Data(contentsOf: file)) == data else {
                return failure("Grok account changed. Refresh to read the active account.")
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 || status == 403 {
                return failure("Open Grok to check the current session", status: .unavailable)
            }
            guard status == 200 else { return failure("Grok usage request failed (HTTP \(status))") }
            guard let response = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                return failure("Invalid Grok usage response")
            }
            return parseBilling(response, source: .oauth)
        } catch {
            return failure("Grok usage request failed")
        }
    }

    private static func readCLI(signal: CancellationToken?) -> [String: Any]? {
        do {
            let cli = try UsageCLI(command: "grok", arguments: ["agent", "stdio"], signal: signal)
            try cli.send([
                "jsonrpc": "2.0", "method": "initialize", "id": 1,
                "params": ["protocolVersion": 1, "clientCapabilities": [:],
                           "clientInfo": ["name": "dynamite", "version": "1.0.0"]]
            ])
            guard try cli.receive(id: 1)["result"] != nil else { return nil }
            try cli.send(["jsonrpc": "2.0", "method": "_x.ai/billing", "id": 2, "params": [:]])
            return try cli.receive(id: 2)["result"] as? [String: Any]
        } catch {
            return nil
        }
    }

    static func parseBilling(_ data: [String: Any], source: UsageRateLimitSource) -> ProviderRateLimits {
        let config = data["config"] as? [String: Any] ?? data
        let period = config["currentPeriod"] as? [String: Any]
        let type = (period?["type"] as? String)?.lowercased()
        let start = RateLimitFormatting.parseResetTimestamp(period?["start"] ?? config["billingPeriodStart"])
        let reset = period?["end"] ?? config["billingPeriodEnd"]
        let end = RateLimitFormatting.parseResetTimestamp(reset)
        let duration = if let start, let end, end > start { Int((end - start) / 60_000) } else { 0 }

        var limits = ProviderRateLimits.placeholder(provider: .grok, status: .ok)
        limits.usageMetadata = UsageRateLimitMetadata(source: source)
        if let percent = RateLimitFormatting.percent(config["creditUsagePercent"]),
           let window = RateLimitFormatting.window(used: percent, minutes: duration, reset: reset) {
            switch type {
            case "weekly", "week", "usage_period_type_weekly": limits.weekly = window
            case "monthly", "month", "usage_period_type_monthly": limits.monthly = window
            default:
                limits.buckets = [.init(name: "Credits", usedPercent: window.usedPercent,
                                        windowMinutes: window.windowMinutes, resetsAt: window.resetsAt,
                                        resetDescription: window.resetDescription)]
            }
        }
        // Monetary prepaid balance and overage caps are separate from plan usage.
        let legacyUsage = (config["usage"] as? [String: Any])?["totalUsed"]
        if limits.monthly == nil,
           let cap = money(config["monthlyLimit"]), cap > 0,
           let used = money(config["used"] ?? legacyUsage) {
            limits.monthly = RateLimitFormatting.window(used: (used / cap) * 100, minutes: 43_200, reset: config["billingPeriodEnd"])
        }
        if limits.hasUsableWindows { return limits }
        if end != nil || money(config["prepaidBalance"]) != nil {
            limits.status = .partial
            limits.billingResetAt = end
            return limits
        }
        return failure("Grok did not report a usage window")
    }

    private static func money(_ value: Any?) -> Double? {
        let raw = (value as? [String: Any])?["val"] ?? value
        let numeric = (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init)
        guard let numeric, numeric.isFinite, numeric >= 0 else { return nil }
        return numeric
    }

    private static func failure(_ message: String, status: ProviderRateLimitStatus = .error) -> ProviderRateLimits {
        .placeholder(provider: .grok, status: status, error: message)
    }
}
