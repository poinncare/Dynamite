import Foundation

func check(_ condition: @autoclosure () -> Bool, _ description: String) {
    guard condition() else { fatalError(description) }
    print("PASS", description)
}

func json(_ string: String) -> Data { Data(string.utf8) }

let codex = CodexUsageFetcher.parseHTTP(json("""
{"rate_limit":{"primary_window":{"used_percent":32,"limit_window_seconds":2592000},"secondary_window":{"used_percent":55,"limit_window_seconds":604800}},"additional_rate_limits":[{"limit_name":"Review","rate_limit":{"primary_window":{"used_percent":62,"limit_window_seconds":86400}}}]}
"""), status: 200)
check(codex.monthly?.usedPercent == 32 && codex.weekly?.usedPercent == 55, "Codex monthly and weekly classification")
check(codex.buckets?.first?.name == "Review", "Codex retains extra usage buckets")
check(CodexUsageFetcher.parseHTTP(json("{\"rate_limit\":null}"), status: 200).status == .error, "empty Codex response is an error")
check(CodexUsageFetcher.parseHTTP(json("{}"), status: 401).status == .unavailable, "expired Codex login has no quota")
check(RateLimitFormatting.parseResetTimestamp("1e200") == nil, "out-of-range timestamps do not crash")
check(RateLimitFormatting.percent(true) == nil, "boolean values are not counts")
let now: Int64 = 1_800_000_000_000
let claude = ClaudeUsageFetcher.parse(json("""
{"updatedAt":\(now - 1000),"five_hour":{"used_percentage":37,"resets_at":1800000200}}
"""), now: now)
check(claude.session?.usedPercent == 37, "Claude percentage and timestamp")
check(claude.presenting(at: Date(timeIntervalSince1970: 1_800_000_300)).status == .error, "expired window disappears")
check(ClaudeUsageFetcher.parse(json("{\"updatedAt\":\(now - 1000)}"), now: now).status == .error, "no Claude limits is an error")
check(ClaudeUsageFetcher.parse(json("{\"updatedAt\":\(now - 1_000_000),\"five_hour\":{\"used_percentage\":23}}"), now: now).status == .error, "Claude sample older than 15 minutes is hidden")
let week = GrokUsageFetcher.parseBilling(["config": ["currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY"], "creditUsagePercent": 0]], source: .cli)
check(week.weekly?.usedPercent == 0, "genuine Grok zero is a valid usage sample")
let grokReset = "2035-12-25T21:08:37.569670+00:00"
let unknown = GrokUsageFetcher.parseBilling(["config": [
    "currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "end": grokReset],
    "prepaidBalance": ["val": 0],
    "onDemandCap": ["val": 0],
]], source: .cli)
check(unknown.status == .partial && !unknown.hasUsableWindows, "Grok billing without a percentage stays connected")
check(unknown.billingResetAt == RateLimitFormatting.parseResetTimestamp(grokReset), "Grok preserves the reset date without a percentage")
check(unknown.presenting(at: Date()).status == .partial, "the notch preserves Grok's partial status")
check(GrokUsageFetcher.parseBilling([:], source: .cli).status == .error, "an empty Grok response stays an error")
let known = GrokUsageFetcher.parseBilling(["config": [
    "currentPeriod": ["type": "USAGE_PERIOD_TYPE_WEEKLY", "end": grokReset],
    "creditUsagePercent": 31,
]], source: .oauth)
check(known.weekly?.usedPercent == 31 && known.status == .ok, "Grok's reported quota uses the shared weekly window")
var snapshots = RateLimitState.empty
var accountSample = codex
accountSample.account = UsageAccount(id: "native:test", label: "Test", isActive: true)
snapshots[.codex] = [accountSample]
snapshots[.grok] = [known]
snapshots.beginRefresh(for: [UsageProviderID.claude, .codex, .grok])
check(snapshots[.claude].first?.status == .fetching && snapshots[.grok].first?.weekly == nil,
      "shared refresh initializes every provider and clears stale windows")
check(snapshots[.codex].first?.account == accountSample.account, "shared refresh preserves account rows")

if CommandLine.arguments.count == 2 {
    let path = CommandLine.arguments[1]
    let captured = try Data(contentsOf: URL(fileURLWithPath: path))
    let sample = ClaudeUsageFetcher.parse(captured)
    check(sample.session?.usedPercent == 37, "Status Line output can be read by Dynamite")
    let raw = try JSONSerialization.jsonObject(with: captured) as? [String: Any]
    check(Set(raw?.keys.map { $0 } ?? []) == ["updatedAt", "five_hour"], "Status Line discards unrelated input")
}

let registryRoot = URL(fileURLWithPath: "/tmp/mock-orca", isDirectory: true)
let registry = json("""
{"settings":{"codexManagedAccounts":[
 {"id":"a","email":"first@example.test","providerAccountId":"one","workspaceAccountId":"one"},
 {"id":"b","email":"second@example.test","providerAccountId":"two","workspaceAccountId":"two"},
 {"id":"c","email":"third@example.test","providerAccountId":"three","workspaceAccountId":"three"},
 {"id":"unsafe","email":"bad@example.test","providerAccountId":"four","managedHomePath":"/tmp/elsewhere/home"}
]}}
""")
let profiles = CodexManagedAccounts.decode(registry, from: registryRoot, activeID: "two") ?? []
check(profiles.count == 4, "all registered accounts stay visible")
check(profiles.filter { $0.account.isActive }.map(\.account.id) == ["b"], "only the selected account is active")
check(profiles[0].home?.path.hasSuffix("/codex-accounts/a/home") == true, "managed account uses its canonical home")
check(profiles[3].home == nil, "unrelated credential paths are rejected")
var first = codex
first.account = profiles[0].account
var second = codex
second.account = profiles[1].account
check(first.id != second.id, "different Codex accounts have stable unique row IDs")
var state = RateLimitState.empty
state[.codex] = [first]
state[.codex] = [first, second]
check(state[.codex].map(\.id) == [first.id, second.id], "active account does not appear twice")

let fakeHome = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: fakeHome) }
func appBundle(_ name: String, identifier: String, version: String) throws -> URL {
    let app = fakeHome.appendingPathComponent(version, isDirectory: true).appendingPathComponent(name, isDirectory: true)
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = try PropertyListSerialization.data(
        fromPropertyList: ["CFBundleIdentifier": identifier, "CFBundlePackageType": "APPL",
                           "CFBundleShortVersionString": version],
        format: .xml,
        options: 0
    )
    try info.write(to: contents.appendingPathComponent("Info.plist"))
    return app
}
let grokBuild = try appBundle("Grok Build.app", identifier: "com.todesktop.230313mzl4w4u92", version: "3.35.4")
let cursor = try appBundle("Cursor.app", identifier: "com.todesktop.230313mzl4w4u92", version: "3.32.10")
let updatedCursor = try appBundle("Cursor.app", identifier: "com.todesktop.230313mzl4w4u92", version: "3.35.4")
let grokBot = try appBundle("Grok Bot.app", identifier: "com.anysphere.sand", version: "1.14.0")
check(UsageDesktopApp.registered[.grok]?.matches(grokBuild) == true, "Grok opens the Grok Build app")
check(UsageDesktopApp.registered[.grok]?.matches(cursor) == false, "Grok Build stays distinct from legacy Cursor")
check(UsageDesktopApp.registered[.grok]?.matches(updatedCursor) == true, "in-place Grok Build upgrades retain Cursor.app")
check(UsageDesktopApp.registered[.cursor]?.matches(updatedCursor) == false, "upgraded bundles are not also shown as legacy Cursor")
check(UsageDesktopApp.registered[.grok]?.matches(grokBot) == false, "Grok Bot is not a Grok Build fallback")
check(UsageAgentSelection.provider(for: .opencode) == nil && UsageDesktopApp.registered[.opencode] != nil,
      "desktop app support is independent of a quota adapter")

for (command, directory) in [("opencode", ".opencode/bin"), ("kimi", ".kimi-code/bin")] {
    let bin = fakeHome.appendingPathComponent(directory)
    try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
    let executable = bin.appendingPathComponent(command)
    try Data("#!/bin/sh".utf8).write(to: executable)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
}
let lookup = CliCommandResolver.resolveCliCommands(["opencode", "kimi"], pathEnv: "/usr/bin:/bin", homePath: fakeHome.path)
check(lookup["opencode"]?.hasPrefix(fakeHome.path) == true, "OpenCode detected with minimal GUI PATH")
check(lookup["kimi"]?.hasPrefix(fakeHome.path) == true, "Kimi detected with minimal GUI PATH")

let selectionSuite = "Dynamite.SelectionTests." + UUID().uuidString
let preferences = UserDefaults(suiteName: selectionSuite)!
defer { preferences.removePersistentDomain(forName: selectionSuite) }
preferences.set(false, forKey: "usageTabEnabled")
preferences.register(defaults: [UsageAgentSelection.key: UsageAgentSelection.defaults])
let initialIDs = preferences.stringArray(forKey: "usageAgentIDs")!
check(initialIDs == ["claude", "codex", "grok"], "legacy flag leaves default selection intact")
let addedIDs = UsageAgentSelection.toggling(.gemini, in: initialIDs)
check(addedIDs.contains("gemini") && UsageAgentSelection.toggling(.gemini, in: addedIDs) == initialIDs, "toggle detected agent")
preferences.set(addedIDs, forKey: UsageAgentSelection.key)
check(UserDefaults(suiteName: selectionSuite)?.stringArray(forKey: "usageAgentIDs") == addedIDs, "selection persists")
preferences.set([String](), forKey: UsageAgentSelection.key)
check(preferences.stringArray(forKey: "usageAgentIDs") == [], "empty selection survives defaults")
check(UsageAgentSelection.providerIDs(addedIDs + ["claude-agent-teams", "unknown"]) == [.codex, .claude, .grok], "provider order and deduplication")
check(UsageAgentSelection.providerIDs(["claude-agent-teams"]) == [.claude], "Teams alone maps to Claude")
check(AgentCatalog.catalog.filter { UsageAgentSelection.provider(for: $0.id) == .claude }.map(\.id) == [.claude], "Claude appears only once in the visible agent catalog")
check(UsageAgentSelection.providerIDs(["gemini", "cursor"]).isEmpty && UsageAgentSelection.unsupportedLabel == "Installed · limits unavailable", "unsupported agents have a label without quota")
