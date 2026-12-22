import Foundation

/// Orca owns these profiles. The local switcher registers its accounts here.
struct CodexManagedAccounts {
    struct Profile: Sendable {
        let account: UsageAccount
        let home: URL?
        let providerIDs: Set<String>
    }

    private struct Registry: Decodable {
        struct Settings: Decodable {
            var codexManagedAccounts: [Record]?
        }
        var settings: Settings
    }

    private struct Record: Decodable {
        var id: String
        var email: String?
        var label: String?
        var workspaceLabel: String?
        var providerAccountId: String?
        var workspaceAccountId: String?
        var managedHomePath: String?
        var managedHomeRuntime: String?
    }

    static func load(from root: URL = UsagePaths.orcaDirectory, activeID: String?) -> [Profile] {
        for relativePath in ["orca-data.json", "profiles/local-default/orca-data.json"] {
            let url = root.appendingPathComponent(relativePath)
            if let data = try? Data(contentsOf: url),
               let profiles = decode(data, from: root, activeID: activeID) {
                return profiles
            }
        }
        return []
    }

    static func decode(_ data: Data, from root: URL, activeID: String?) -> [Profile]? {
        guard let registry = try? JSONDecoder().decode(Registry.self, from: data),
              let records = registry.settings.codexManagedAccounts else { return nil }
        let profilesRoot = root.appendingPathComponent("codex-accounts", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        var seen = Set<String>()
        var profiles: [Profile] = []
        for record in records {
            let id = record.id
            guard !id.isEmpty, id != ".", id != "..", !id.contains("/"), seen.insert(id).inserted else { continue }
            let providerIDs = Set([record.providerAccountId, record.workspaceAccountId].compactMap { $0 }.filter { !$0.isEmpty })
            let isActive = activeID.map(providerIDs.contains) ?? false
            let labelParts = [record.label ?? record.email, record.workspaceLabel]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let label = labelParts.isEmpty ? "Codex #\(profiles.count + 1)" : labelParts.joined(separator: " · ")
            let account = UsageAccount(id: id, label: label, isActive: isActive,
                                       managedProviderID: record.providerAccountId ?? record.workspaceAccountId ?? "")
            let candidate = record.managedHomePath.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? profilesRoot.appendingPathComponent(id, isDirectory: true).appendingPathComponent("home", isDirectory: true)
            let canonical = candidate.resolvingSymlinksInPath().standardizedFileURL
            let auth = canonical.appendingPathComponent("auth.json").resolvingSymlinksInPath().standardizedFileURL
            let host = record.managedHomeRuntime == nil || record.managedHomeRuntime == "host"
            let isManaged = canonical.deletingLastPathComponent().deletingLastPathComponent().path == profilesRoot.path
                && canonical.lastPathComponent == "home" && auth.deletingLastPathComponent().path == canonical.path
            profiles.append(Profile(account: account, home: host && isManaged ? canonical : nil, providerIDs: providerIDs))
        }
        let counts = Dictionary(grouping: profiles, by: { $0.account.label }).mapValues(\.count)
        var occurrences: [String: Int] = [:]
        return profiles.map { profile in
            let label = profile.account.label
            guard counts[label, default: 0] > 1 else { return profile }
            occurrences[label, default: 0] += 1
            var account = profile.account
            account.label += " #\(occurrences[label, default: 0])"
            return Profile(account: account, home: profile.home, providerIDs: profile.providerIDs)
        }
    }
}
