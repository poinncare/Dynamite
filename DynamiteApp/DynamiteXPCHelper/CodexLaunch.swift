import AppKit

extension DynamiteXPCHelper {
    private static let launchQueue = DispatchQueue(label: "Dynamite.codex.launch", qos: .userInitiated)

    func addCodexAccount(with reply: @escaping (Bool) -> Void) {
        Self.launchQueue.async {
            guard let script = Bundle.main.url(forResource: "register", withExtension: "py", subdirectory: "CodexSwitcher"),
                  let python = Self.interpreter(),
                  let codex = ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", NSHomeDirectory() + "/.local/bin/codex"]
                    .first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                reply(false)
                return
            }
            func quote(_ value: String) -> String {
                "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let command = folder.appendingPathComponent("Codex Login.command")
            let body = """
            #!/bin/zsh
            login_home=$(/usr/bin/mktemp -d)
            cleanup() { /bin/rm -rf "$login_home" \(quote(folder.path)); }
            trap cleanup EXIT
            export CODEX_HOME="$login_home"
            if \(quote(codex)) login -c 'cli_auth_credentials_store="file"'; then
              \(quote(python.path)) -ISB \(quote(script.path)) "$login_home" && echo 'Аккаунт добавлен. Можно закрыть окно.'
            fi
            """
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try body.write(to: command, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: command.path)
                let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
                NSWorkspace.shared.open([command], withApplicationAt: terminal, configuration: .init()) { app, error in
                    reply(app != nil && error == nil)
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                reply(false)
            }
        }
    }

    func openCodex(_ profileID: String, providerID: String, with reply: @escaping (Bool) -> Void) {
        Self.launchQueue.async {
            reply(Self.launch(profileID: profileID, providerID: providerID))
        }
    }

    private static func launch(profileID: String, providerID: String) -> Bool {
        let desktopID = "com.openai.codex"
        let candidates = ["/Applications/ChatGPT.app", "/Applications/Codex.app",
                          NSHomeDirectory() + "/Applications/Codex.app"]
        guard !providerID.isEmpty,
              [profileID, providerID].allSatisfy({ $0.utf8.count <= 512 && !$0.contains("\0") }),
              let desktop = candidates.first(where: { Bundle(path: $0)?.bundleIdentifier == desktopID }),
              NSRunningApplication.runningApplications(withBundleIdentifier: desktopID)
                .allSatisfy({ $0.bundleURL?.path == desktop }),
              let script = Bundle.main.url(forResource: "switch", withExtension: "py", subdirectory: "CodexSwitcher"),
              let python = interpreter() else { return false }

        let process = Process()
        process.executableURL = python
        process.arguments = ["-ISB", script.path, desktop, profileID, providerID]
        process.environment = ["HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { return false }
        do {
            try process.run()
            defer {
                try? writer.close()
                process.waitUntilExit()
            }
            // The backend requests termination only after validating all inputs.
            if try output.fileHandleForReading.read(upToCount: 5) == Data("quit\n".utf8) {
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: desktopID)
                guard apps.allSatisfy({ $0.bundleURL?.path == desktop }) else { return false }
                for app in apps where !app.isTerminated {
                    guard app.terminate() else { return false }
                }
                let deadline = ProcessInfo.processInfo.systemUptime + 15
                while !NSRunningApplication.runningApplications(withBundleIdentifier: desktopID).isEmpty {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
                    Thread.sleep(forTimeInterval: 0.2)
                }
                try writer.write(contentsOf: Data("stopped\n".utf8))
            }
            process.waitUntilExit()
            return process.terminationReason == .exit && process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func interpreter() -> URL? {
        // tomllib requires 3.11+. Ignore shell shims, PYTHONPATH and user site packages.
        for path in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                     "/Library/Frameworks/Python.framework/Versions/Current/bin/python3", "/opt/local/bin/python3"] {
            guard FileManager.default.isExecutableFile(atPath: path) else { continue }
            let probe = Process()
            probe.executableURL = URL(fileURLWithPath: path)
            probe.arguments = ["-ISB", "-c", "import tomllib"]
            probe.standardError = FileHandle.nullDevice
            do {
                try probe.run()
                probe.waitUntilExit()
                if probe.terminationStatus == 0 { return probe.executableURL }
            } catch { continue }
        }
        return nil
    }
}
