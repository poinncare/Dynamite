import AppKit

struct UsageDesktopApp {
    enum LaunchMode {
        case currentAccount
        case codexAccount
    }

    private static let lastCursorVersion = "3.32.10"
    private static let cursorBundleNames = ["Cursor.app", "Cursor Nightly.app", "Cursor (Nightly).app"]

    static let registered: [TuiAgentID: Self] = [
        .claude: .init(bundleIdentifiers: ["com.anthropic.claudefordesktop"], bundleNames: ["Claude.app"]),
        .codex: .init(bundleIdentifiers: ["com.openai.codex"], bundleNames: ["ChatGPT.app", "Codex.app"],
                      launchMode: .codexAccount),
        // Upgrades to Grok Build keep the Cursor.app folder and the shared bundle identifiers.
        .grok: .init(bundleIdentifiers: ["com.todesktop.230313mzl4w4u92", "co.anysphere.cursor.nightly"],
                     bundleNames: ["Grok Build.app", "Grok Build Nightly.app", "Grok Build (Nightly).app"],
                     requiresBundleName: true, displayName: "Grok Build",
                     updatedBundleNames: cursorBundleNames, renamedAfterVersion: lastCursorVersion),
        .cursor: .init(bundleIdentifiers: ["com.todesktop.230313mzl4w4u92", "co.anysphere.cursor.nightly"],
                       bundleNames: cursorBundleNames, requiresBundleName: true,
                       lastSupportedVersion: lastCursorVersion),
        .antigravity: .init(bundleIdentifiers: ["com.google.antigravity"], bundleNames: ["Antigravity.app"]),
        .copilot: .init(bundleIdentifiers: ["com.github.githubapp"], bundleNames: ["GitHub Copilot.app"]),
        .gemini: .init(bundleIdentifiers: ["com.google.GeminiMacOS"], bundleNames: ["Gemini.app"]),
        .goose: .init(bundleIdentifiers: ["com.electron.goose"], bundleNames: ["Goose.app"]),
        .hermes: .init(bundleIdentifiers: ["com.nousresearch.hermes"], bundleNames: ["Hermes Agent.app"]),
        .kimi: .init(bundleIdentifiers: ["com.moonshot.kimichat"], bundleNames: ["Kimi.app"]),
        .minimax: .init(bundleIdentifiers: ["com.minimax.agent"], bundleNames: ["MiniMax Code.app"]),
        .opencode: .init(bundleIdentifiers: ["ai.opencode.desktop"], bundleNames: ["OpenCode.app"]),
    ]

    let bundleIdentifiers: [String]
    let bundleNames: [String]
    var launchMode: LaunchMode = .currentAccount
    var requiresBundleName = false
    var displayName: String?
    var updatedBundleNames: [String] = []
    var renamedAfterVersion: String?
    var lastSupportedVersion: String?

    var supportsAccountSwitching: Bool { launchMode == .codexAccount }

    @MainActor
    func installedURL() -> URL? {
        let system = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let user = URL(fileURLWithPath: UsagePaths.realHome, isDirectory: true)
            .appendingPathComponent("Applications", isDirectory: true)
        for name in bundleNames + updatedBundleNames {
            for folder in [system, user] {
                let url = folder.appendingPathComponent(name, isDirectory: true)
                if matches(url) { return url }
            }
        }
        for identifier in bundleIdentifiers {
            if let url = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).first(where: matches) {
                return url
            }
        }
        return nil
    }

    func matches(_ url: URL) -> Bool {
        guard let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
              bundleIdentifiers.contains(identifier) else { return false }
        let name = url.lastPathComponent
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if updatedBundleNames.contains(name), let renamedAfterVersion {
            return version?.compare(renamedAfterVersion, options: .numeric) == .orderedDescending
        }
        guard !requiresBundleName || bundleNames.contains(name) else { return false }
        if let lastSupportedVersion, let version {
            return version.compare(lastSupportedVersion, options: .numeric) != .orderedDescending
        }
        return true
    }

    @MainActor
    static func openCurrentAccount(at app: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: app, configuration: .init()) { application, error in
                continuation.resume(returning: application != nil && error == nil)
            }
        }
    }
}
