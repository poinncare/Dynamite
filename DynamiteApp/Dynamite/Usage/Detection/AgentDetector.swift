//
//  AgentDetector.swift
//  Dynamite — installed-agent detection ported from Orca
//  Sources:
//    - src/main/ipc/preflight.ts (detectInstalledAgents)
//    - src/main/ipc/tui-agent-detection-commands.ts
//    - src/main/ipc/local-agent-install-dir-detection.ts
//

import Foundation

struct DetectedAgent: Identifiable, Equatable, Sendable {
    var id: TuiAgentID
    var label: String
    var cmd: String
    var homepageUrl: String
    var isInstalled: Bool
    var desktopURL: URL? = nil
}

struct AgentDetectionResult: Sendable {
    var installedIDs: [TuiAgentID]
    var agents: [DetectedAgent]
    var shellHydrationOk: Bool
    var pathFailureReason: String
    var detectedAt: Date
}

enum AgentDetector {
    /// Detect installed TUI agents on the local macOS host.
    /// Installed-agent detection on macOS:
    /// 1) probe PATH for all detect/required commands
    /// 2) for misses, probe install dirs (nvm/volta/pnpm/homebrew/…)
    /// 3) resolve agent IDs with required-command + unsupported-runtime rules
    static func detectInstalledAgents(
        runtime: TuiAgentDetectionRuntime = .darwin,
        pathEnv: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> [TuiAgentID] {
        let probeCommands = AgentCatalog.probeCommands(runtime: runtime)
        let found = Set(CliCommandResolver.resolveCliCommands(probeCommands, pathEnv: pathEnv).keys)

        return AgentCatalog.resolveDetectedAgentIDs(foundCommands: found, runtime: runtime)
    }

    /// Hydrate login-shell PATH, then detect. Used on startup and Settings refresh.
    /// Always runs filesystem probes off the main actor so the notch never freezes.
    static func detectWithShellPathHydration(
        forceHydrate: Bool = false,
        desktopApps: [TuiAgentID: URL]
    ) async -> AgentDetectionResult {
        let hydration = await ShellPathHydrator.shared.hydrateShellPath(force: forceHydrate)
        return await Task.detached(priority: .utility) {
            let installed = detectInstalledAgents(pathEnv: hydration.ok ? hydration.segments.joined(separator: ":") : ProcessInfo.processInfo.environment["PATH"])
            let installedSet = Set(installed).union(desktopApps.keys)
            let agents: [DetectedAgent] = AgentCatalog.catalog.map { entry in
                DetectedAgent(
                    id: entry.id,
                    label: entry.label,
                    cmd: entry.cmd,
                    homepageUrl: entry.homepageUrl,
                    isInstalled: installedSet.contains(entry.id),
                    desktopURL: desktopApps[entry.id]
                )
            }
            return AgentDetectionResult(
                installedIDs: TuiAgentID.allCases.filter(installedSet.contains),
                agents: agents,
                shellHydrationOk: hydration.ok,
                pathFailureReason: hydration.failureReason,
                detectedAt: Date()
            )
        }.value
    }
}
