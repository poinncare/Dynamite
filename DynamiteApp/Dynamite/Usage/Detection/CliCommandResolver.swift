import Foundation

/// Local macOS command lookup, checking PATH before known install directories.
enum CliCommandResolver {
    static func resolveCliCommand(
        _ commandName: String,
        pathEnv: String? = ProcessInfo.processInfo.environment["PATH"],
        homePath: String = UsagePaths.realHome
    ) -> String {
        resolveCliCommands([commandName], pathEnv: pathEnv, homePath: homePath)[commandName] ?? commandName
    }

    /// Compute fallback directories once for all commands, keeping the user's PATH order intact.
    static func resolveCliCommands(
        _ commandNames: [String],
        pathEnv: String? = ProcessInfo.processInfo.environment["PATH"],
        homePath: String = UsagePaths.realHome
    ) -> [String: String] {
        let pathDirectories = (pathEnv ?? "").split(separator: ":").map(String.init)
        let directories = uniqueAbsoluteDirectories(pathDirectories + installDirectories(homePath: homePath))
        var resolved: [String: String] = [:]
        for command in Set(commandNames) {
            if command.hasPrefix("/") {
                if isRunnable(command) { resolved[command] = command }
            } else if !command.isEmpty, !command.contains("/") {
                resolved[command] = directories.lazy
                    .map { ($0 as NSString).appendingPathComponent(command) }
                    .first(where: isRunnable)
            }
        }
        return resolved
    }

    private static func isRunnable(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        return files.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
            && files.isExecutableFile(atPath: path)
    }

    private static func uniqueAbsoluteDirectories(_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        return paths.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    private static func installDirectories(homePath: String) -> [String] {
        let versionManagers = [
            ".volta/bin", ".asdf/shims", ".fnm/aliases/default/bin",
            "Library/Application Support/fnm/aliases/default/bin", ".local/share/fnm/aliases/default/bin",
            ".local/share/mise/shims", ".local/bin", "Library/pnpm", ".yarn/bin", ".bun/bin"
        ]
        let installerDirectories = [
            ".nix-profile/bin", ".opencode/bin", ".vite-plus/bin", ".grok/bin",
            ".minimax-code/bin", ".kimi-code/bin", ".cargo/bin"
        ]
        let homeDirectory = homePath as NSString
        return nvmVersionDirectories(homePath: homePath)
            + versionManagers.map(homeDirectory.appendingPathComponent)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/nix/var/nix/profiles/default/bin"]
            + installerDirectories.map(homeDirectory.appendingPathComponent)
            + ["/opt/local/bin"]
    }

    private static func nvmVersionDirectories(homePath: String) -> [String] {
        let versions = (homePath as NSString).appendingPathComponent(".nvm/versions/node")
        let files = FileManager.default
        guard let entries = try? files.contentsOfDirectory(atPath: versions) else { return [] }

        return entries.sorted { left, right in
            left.compare(right, options: .numeric) == .orderedDescending
        }.map { (versions as NSString).appendingPathComponent("\($0)/bin") }
    }
}
