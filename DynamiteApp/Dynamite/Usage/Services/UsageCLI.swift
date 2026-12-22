import Darwin
import Foundation

/// Runs a provider's stdio protocol with a bounded response size and deadline.
final class UsageCLI {
    enum Failure: Error {
        case missingExecutable, timedOut, disconnected, invalidResponse, cancelled
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()
    private let deadline: TimeInterval
    private let signal: CancellationToken?
    private let byteLimit = 256 * 1024

    init(command: String, arguments: [String], signal: CancellationToken?, codexHome: URL? = nil) throws {
        let path = CliCommandResolver.resolveCliCommand(command, homePath: UsagePaths.realHome)
        guard path.hasPrefix("/") else { throw Failure.missingExecutable }
        self.signal = signal
        deadline = ProcessInfo.processInfo.systemUptime + (codexHome == nil ? 8 : 14)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        // Ignore project-local provider configuration and local session history.
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = UsagePaths.realHome
        if let codexHome { environment["CODEX_HOME"] = codexHome.path }
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
            throw Failure.disconnected
        }
        try process.run()
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    func send(_ message: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    func receive(id: Int) throws -> [String: Any] {
        let descriptor = output.fileHandleForReading.fileDescriptor
        var buffer = [UInt8](repeating: 0, count: 4096)
        var total = 0

        while ProcessInfo.processInfo.systemUptime < deadline {
            if signal?.isCancelled == true { throw Failure.cancelled }
            while let newline = pending.firstIndex(of: 10) {
                let line = Data(pending[..<newline])
                pending.removeSubrange(...newline)
                if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                   object["id"] as? Int == id {
                    return object
                }
            }

            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let readiness = poll(&pollDescriptor, 1, 100)
            if readiness < 0 {
                if errno == EINTR { continue }
                throw Failure.disconnected
            }
            guard readiness > 0 else { continue }

            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Failure.disconnected }
            total += count
            guard total <= byteLimit else { throw Failure.invalidResponse }
            pending.append(contentsOf: buffer.prefix(count))
        }
        throw Failure.timedOut
    }
}
