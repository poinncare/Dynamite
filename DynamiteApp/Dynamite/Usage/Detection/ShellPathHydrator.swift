import Darwin
import Foundation

struct ShellPathHydrationResult: Sendable {
    var ok: Bool
    var segments: [String]
    var failureReason: String

    static func failure(_ reason: String) -> Self {
        .init(ok: false, segments: [], failureReason: reason)
    }
}

/// A bounded login-shell PATH probe. Use a delimiter to isolate PATH from shell startup output.
actor ShellPathHydrator {
    static let shared = ShellPathHydrator()
    private static let timeout: TimeInterval = 3
    private static let outputLimit = 128 * 1024

    private var cache: (value: ShellPathHydrationResult, date: Date)?
    private var inFlight: Task<ShellPathHydrationResult, Never>?

    func hydrateShellPath(force: Bool = false) async -> ShellPathHydrationResult {
        if let inFlight { return await inFlight.value }
        if !force, let cache,
           Date().timeIntervalSince(cache.date) < (cache.value.ok ? 300 : 20) {
            return cache.value
        }

        let task = Task.detached(priority: .utility) { Self.probe() }
        inFlight = task
        let result = await task.value
        cache = (result, Date())
        inFlight = nil
        return result
    }

    private static func probe() -> ShellPathHydrationResult {
        let home = UsagePaths.realHome
        var environment = ProcessInfo.processInfo.environment
        let shell = environment["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/zsh"
        let marker = "__DYNAMITE_PATH_\(UUID().uuidString)__"
        let name = URL(fileURLWithPath: shell).lastPathComponent
        let command: String
        switch name {
        case "fish":
            command = "printf '%s' '\(marker)'; string join : $PATH; printf '%s' '\(marker)'"
        case "nu":
            command = "print -n '\(marker)'; print -n ($env.PATH | str join (char esep)); print -n '\(marker)'"
        default:
            command = "printf '%s\\0' '\(marker)' \"$PATH\" '\(marker)'"
        }
        environment["HOME"] = home
        environment["TERM"] = "dumb"
        environment["DYNAMITE_SHELL_PATH_PROBE"] = "1"

        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-ilc", command]
        process.currentDirectoryURL = URL(fileURLWithPath: home, isDirectory: true)
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do { try process.run() }
        catch { return .failure("spawn_failed") }
        defer {
            if process.isRunning { process.terminate() }
        }

        let fd = output.fileHandleForReading.fileDescriptor
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = [UInt8](repeating: 0, count: 4096)
        var data = Data()
        let separator = Data(marker.utf8)

        while ProcessInfo.processInfo.systemUptime < deadline {
            var request = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, 100)
            if ready < 0 && errno == EINTR { continue }
            if ready < 0 { return .failure("read_failed") }
            if ready == 0 { continue }

            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            if count <= 0 { return .failure("missing_path") }
            data.append(contentsOf: buffer.prefix(count))
            guard data.count <= outputLimit else { return .failure("output_limit") }

            if let start = data.range(of: separator),
               let end = data.range(of: separator, in: start.upperBound..<data.endIndex) {
                let path = String(decoding: data[start.upperBound..<end.lowerBound], as: UTF8.self)
                return parse(path)
            }
        }
        return .failure("timeout")
    }

    private static func parse(_ captured: String) -> ShellPathHydrationResult {
        let trimCharacters = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0"))
        var seen: Set<String> = []
        let segments = captured.trimmingCharacters(in: trimCharacters)
            .split(separator: ":").map(String.init)
            .filter { $0.hasPrefix("/") && !$0.contains("\0") && seen.insert($0).inserted }
        guard !segments.isEmpty else { return .failure("empty_path") }
        return .init(ok: true, segments: segments, failureReason: "none")
    }
}
