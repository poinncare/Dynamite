import Foundation

enum UsagePaths {
    static var realHome: String {
        if let entry = getpwuid(getuid()), let path = entry.pointee.pw_dir {
            return String(cString: path)
        }
        return NSHomeDirectory()
    }

    static var claudeStatusFile: URL {
        URL(fileURLWithPath: realHome, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Dynamite/ClaudeUsage.json")
    }

    static var codexHome: URL { cliHome(variable: "CODEX_HOME", defaultDirectory: ".codex") }
    static var grokHome: URL { cliHome(variable: "GROK_HOME", defaultDirectory: ".grok") }

    static var orcaDirectory: URL {
        cliHome(variable: "ORCA_USER_DATA_PATH", defaultDirectory: "Library/Application Support/orca")
    }

    private static func cliHome(variable: String, defaultDirectory: String) -> URL {
        let value = ProcessInfo.processInfo.environment[variable]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let value, value.hasPrefix("/") {
            return URL(fileURLWithPath: value, isDirectory: true)
        }
        return URL(fileURLWithPath: realHome, isDirectory: true).appendingPathComponent(defaultDirectory)
    }
}
