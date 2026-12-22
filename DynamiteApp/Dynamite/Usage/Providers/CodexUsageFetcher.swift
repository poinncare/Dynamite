import Foundation

enum CodexUsageFetcher {
    static func fetchAll(signal: CancellationToken? = nil) async -> [ProviderRateLimits] {
        let nativeHome = UsagePaths.codexHome
        let active = identity(in: nativeHome)
        let profiles = CodexManagedAccounts.load(activeID: active?.id)
        let activeProfile = profiles.first(where: { $0.account.isActive })

        var results: [String: ProviderRateLimits] = [:]
        await withTaskGroup(of: ProviderRateLimits.self) { group in
            group.addTask {
                var result = await fetch(signal: signal)
                if let activeProfile {
                    result.account = activeProfile.account
                } else if let active {
                    result.account = UsageAccount(id: "native:" + active.id, label: active.label ?? "Codex", isActive: true)
                }
                if identity(in: nativeHome)?.id != active?.id {
                    var failure = failure("Codex account changed. Refresh to read the active account.")
                    failure.account = result.account
                    result = failure
                }
                return result
            }
            for profile in profiles where !profile.account.isActive {
                group.addTask {
                    var result = await fetchManaged(profile, signal: signal)
                    result.account = profile.account
                    return result
                }
            }
            for await result in group {
                results[result.id] = result
            }
        }

        let registered = profiles.compactMap { results["codex:" + $0.account.id] }
        let extra = results.values.filter { candidate in !registered.contains(where: { $0.id == candidate.id }) }
        return (registered + extra).sorted {
            let left = $0.account?.isActive == true
            let right = $1.account?.isActive == true
            if left != right { return left }
            return ($0.account?.label ?? $0.id).localizedStandardCompare($1.account?.label ?? $1.id) == .orderedAscending
        }
    }

    private static func fetchManaged(_ profile: CodexManagedAccounts.Profile, signal: CancellationToken?) async -> ProviderRateLimits {
        guard let home = profile.home,
              let identity = identity(in: home),
              profile.providerIDs.contains(identity.id) else {
            return failure("The saved Codex account is unavailable", status: .unavailable)
        }
        // Read a valid saved session without changing the profile; let Codex CLI
        // renew this profile only if its OAuth session has actually expired.
        let initial = await readFileSession(directory: home, expectedIDs: profile.providerIDs)
        guard initial.status == .unavailable, signal?.isCancelled != true else { return initial }
        if let result = readCLI(signal: signal, directory: home, expectedIDs: profile.providerIDs, refreshToken: true) {
            return result
        }
        return await readFileSession(directory: home, expectedIDs: profile.providerIDs)
    }

    static func fetch(signal: CancellationToken? = nil) async -> ProviderRateLimits {
        if let result = readCLI(signal: signal, expectedIDs: identity(in: UsagePaths.codexHome).map { [$0.id] }) { return result }
        guard signal?.isCancelled != true else { return failure("Rate-limit fetch aborted") }
        return await readFileSession(directory: UsagePaths.codexHome)
    }

    private static func identity(in directory: URL) -> (id: String, label: String?)? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("auth.json")),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = auth["tokens"] as? [String: Any],
              let id = tokens["account_id"] as? String, !id.isEmpty else { return nil }
        let jwt = (tokens["id_token"] as? String ?? tokens["access_token"] as? String)?.split(separator: ".")
        let label: String? = jwt.flatMap { parts in
            guard parts.count >= 2 else { return nil }
            var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
            guard let data = Data(base64Encoded: payload),
                  let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return claims["email"] as? String ?? (claims["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String
        }
        return (id, label)
    }

    private static func readCLI(signal: CancellationToken?, directory: URL? = nil,
                                expectedIDs: Set<String>? = nil, refreshToken: Bool = false) -> ProviderRateLimits? {
        do {
            let cli = try UsageCLI(command: "codex", arguments: ["app-server"], signal: signal, codexHome: directory)
            try cli.send([
                "method": "initialize", "id": 1,
                "params": ["clientInfo": ["name": "dynamite", "title": "Dynamite", "version": "1.0.0"]]
            ])
            guard try cli.receive(id: 1)["result"] != nil else { return nil }
            try cli.send(["method": "initialized"])
            try cli.send(["method": "account/read", "id": 2, "params": ["refreshToken": refreshToken]])
            let accountReply = try cli.receive(id: 2)
            guard let accountResult = accountReply["result"] as? [String: Any] else { return nil }
            guard let account = accountResult["account"] as? [String: Any], account["type"] as? String == "chatgpt" else {
                return failure("Sign in to Codex with a ChatGPT subscription", status: .unavailable)
            }

            try cli.send(["method": "account/rateLimits/read", "id": 3, "params": NSNull()])
            guard let result = try cli.receive(id: 3)["result"] as? [String: Any] else {
                return failure("Codex CLI could not read limits")
            }
            if let expectedIDs {
                guard let accountID = result["accountId"] as? String, expectedIDs.contains(accountID) else {
                    return failure("The saved Codex account is unavailable", status: .unavailable)
                }
            }
            var parsed = parseCLI(result)
            if let id = result["accountId"] as? String, let email = account["email"] as? String {
                parsed.account = UsageAccount(id: "native:" + id, label: email, isActive: true)
            }
            return parsed
        } catch {
            return nil
        }
    }

    static func parseCLI(_ result: [String: Any]) -> ProviderRateLimits {
        let all = result["rateLimitsByLimitId"] as? [String: [String: Any]] ?? [:]
        let main = all["codex"] ?? result["rateLimits"] as? [String: Any] ?? [:]
        var limits = snapshot(source: .cli)
        appendWindows(to: &limits, primary: cliWindow(main["primary"]), secondary: cliWindow(main["secondary"]))
        for (id, group) in all.sorted(by: { $0.key < $1.key }) where id != "codex" && id != main["limitId"] as? String {
            let label = group["limitName"] as? String ?? id
            for window in [cliWindow(group["primary"]), cliWindow(group["secondary"])].compactMap({ $0 }) {
                addBucket(label, window, to: &limits)
            }
        }
        return limits.hasUsableWindows ? limits : failure("Codex did not report a usage window")
    }

    private static func readFileSession(directory: URL, expectedIDs: Set<String>? = nil) async -> ProviderRateLimits {
        let configURL = directory.appendingPathComponent("config.toml")
        let config: String
        do {
            config = try String(contentsOf: configURL, encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            config = ""
        } catch {
            return failure("Codex CLI and configuration are unavailable")
        }
        // An explicit store may leave an old auth.json behind. Only the file mode
        // can use that file if the CLI itself was unable to answer.
        let stores = config.split(separator: "\n")
            .map { $0.split(separator: "#", maxSplits: 1).first.map(String.init) ?? "" }
            .filter { $0.contains("cli_auth_credentials_store") }
        guard stores.isEmpty || stores.allSatisfy({
            $0.range(of: #"^\s*cli_auth_credentials_store\s*=\s*["']file["']\s*$"#, options: .regularExpression) != nil
        }) else {
            return failure("Codex CLI is required for the configured credential store")
        }

        let file = directory.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: file),
              let auth = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = auth["tokens"] as? [String: Any],
              let token = tokens["access_token"] as? String, !token.isEmpty,
              let account = tokens["account_id"] as? String, !account.isEmpty else {
            return failure("Sign in to Codex with a ChatGPT subscription", status: .unavailable)
        }
        if let expectedIDs, !expectedIDs.contains(account) {
            return failure("The saved Codex account is unavailable", status: .unavailable)
        }
        if let mode = auth["auth_mode"] as? String, mode != "chatgpt" {
            return failure("Codex CLI is required for the active login method")
        }

        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!, timeoutInterval: 8)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            guard (try? Data(contentsOf: file)) == data else {
                return failure("Codex account changed. Refresh to read the active account.")
            }
            return parseHTTP(body, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            return failure("Codex usage request failed")
        }
    }

    static func parseHTTP(_ data: Data, status: Int) -> ProviderRateLimits {
        if status == 401 || status == 403 {
            return failure("Open Codex to renew the active session", status: .unavailable)
        }
        guard status == 200 else { return failure("Codex usage request failed (HTTP \(status))") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return failure("Invalid Codex usage response")
        }
        var limits = snapshot(source: .oauth)
        let main = json["rate_limit"] as? [String: Any] ?? [:]
        appendWindows(to: &limits, primary: httpWindow(main["primary_window"]), secondary: httpWindow(main["secondary_window"]))
        for group in json["additional_rate_limits"] as? [[String: Any]] ?? [] {
            guard let windows = group["rate_limit"] as? [String: Any],
                  let label = group["limit_name"] as? String else { continue }
            for window in [httpWindow(windows["primary_window"]), httpWindow(windows["secondary_window"])].compactMap({ $0 }) {
                addBucket(label, window, to: &limits)
            }
        }
        return limits.hasUsableWindows ? limits : failure("Codex did not report a usage window")
    }

    private static func cliWindow(_ value: Any?) -> RateLimitWindow? {
        guard let raw = value as? [String: Any] else { return nil }
        return RateLimitFormatting.window(used: raw["usedPercent"], minutes: raw["windowDurationMins"] as? Int, reset: raw["resetsAt"])
    }

    private static func httpWindow(_ value: Any?) -> RateLimitWindow? {
        guard let raw = value as? [String: Any] else { return nil }
        let minutes = (raw["limit_window_seconds"] as? Int).flatMap { seconds in
            seconds > 0 ? 1 + (seconds - 1) / 60 : nil
        }
        return RateLimitFormatting.window(used: raw["used_percent"], minutes: minutes, reset: raw["reset_at"])
    }

    private static func appendWindows(to limits: inout ProviderRateLimits, primary: RateLimitWindow?, secondary: RateLimitWindow?) {
        for window in [primary, secondary].compactMap({ $0 }) {
            switch window.windowMinutes {
            case 300 where limits.session == nil: limits.session = window
            case 10_080 where limits.weekly == nil: limits.weekly = window
            case 40_320...44_640 where limits.monthly == nil: limits.monthly = window
            default: addBucket("Codex", window, to: &limits)
            }
        }
    }

    private static func addBucket(_ name: String, _ window: RateLimitWindow, to limits: inout ProviderRateLimits) {
        if limits.buckets == nil { limits.buckets = [] }
        limits.buckets?.append(.init(name: name, usedPercent: window.usedPercent, windowMinutes: window.windowMinutes,
                                    resetsAt: window.resetsAt, resetDescription: window.resetDescription))
    }

    private static func snapshot(source: UsageRateLimitSource) -> ProviderRateLimits {
        var limits = ProviderRateLimits.placeholder(provider: .codex, status: .ok)
        limits.usageMetadata = UsageRateLimitMetadata(source: source)
        return limits
    }

    private static func failure(_ message: String, status: ProviderRateLimitStatus = .error) -> ProviderRateLimits {
        .placeholder(provider: .codex, status: status, error: message)
    }
}
