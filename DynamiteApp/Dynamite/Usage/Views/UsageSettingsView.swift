//
//  UsageSettingsView.swift
//  Dynamite — Settings pane: agent detection
//

import Defaults
import SwiftUI

struct UsageSettingsView: View {
    @ObservedObject private var agents = AgentDetectionService.shared
    @ObservedObject private var language = LanguageManager.shared
    @Default(.usageAgentIDs) private var selectedIDs
    @ObservedObject private var limits = RateLimitService.shared
    @State private var selection: TuiAgentID = .codex
    @State private var otherAgentsExpanded = false
    @State private var loginFailed = false

    var body: some View {
        let installed = agents.installedAgents
        let installedIDs = Set(installed.map(\.id))
        let otherAgents = AgentCatalog.catalog.filter { !installedIDs.contains($0.id) }

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Agent visibility")).font(.title3.weight(.semibold))
                }
                Spacer()
                Button {
                    Task { await agents.refresh() }
                } label: {
                    Label(L("Rescan agents"), systemImage: "arrow.clockwise")
                }
                .disabled(agents.isScanning)
            }
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(installed) { agent in
                            agentRow(agent)
                        }
                        Button {
                            withAnimation { otherAgentsExpanded.toggle() }
                        } label: {
                            Label(L("Available agents"), systemImage: otherAgentsExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption).padding(8)
                        }.buttonStyle(.plain)
                        if otherAgentsExpanded {
                            ForEach(otherAgents) { agent in
                                HStack {
                                    AgentCatalogIcon(agentID: agent.id, size: 20)
                                    Text(agent.label)
                                    Spacer()
                                    Text(L("Not detected")).font(.caption)
                                }
                                .foregroundStyle(.secondary).padding(8)
                            }
                        }
                    }.padding(8)
                }
                .frame(width: 248)
                Divider()
                ScrollView {
                    if let agent = installed.first(where: { $0.id == selection }) {
                        detail(agent)
                    } else {
                        Text(L("Select an agent")).foregroundStyle(.secondary).padding()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.1)))
            if let result = agents.result, !result.shellHydrationOk {
                Text("\(L("Shell PATH hydration failed — using install-dir fallback.")) (\(result.pathFailureReason))")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(18)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await limits.refresh() }
        }
        .id(language.revision)
        .onAppear {
            agents.start(scanImmediately: true)
            if !installed.contains(where: { $0.id == selection }), let first = installed.first { selection = first.id }
        }
        .onChange(of: installed.map(\.id)) { _, ids in
            if !ids.contains(selection), let first = ids.first { selection = first }
        }
    }

    private func agentRow(_ agent: DetectedAgent) -> some View {
        let visible = selectedIDs.contains(agent.id.rawValue)
        return HStack(spacing: 6) {
            Button {
                selection = agent.id
            } label: {
                HStack(spacing: 8) {
                    AgentCatalogIcon(agentID: agent.id, size: 23)
                    Text(agent.label).font(.body.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Toggle(L("In notch"), isOn: Binding(
                get: { visible },
                set: { _ in selectedIDs = UsageAgentSelection.toggling(agent.id, in: selectedIDs) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .accessibilityLabel("\(agent.label) · \(L("In notch"))")
        }
        .padding(8)
        .background(selection == agent.id ? Color.effectiveAccent.opacity(0.15) : .clear,
                    in: RoundedRectangle(cornerRadius: 8))
    }

    private func detail(_ agent: DetectedAgent) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                AgentCatalogIcon(agentID: agent.id, size: 30)
                Text(agent.label).font(.title2.weight(.semibold))
            }
            if let provider = UsageAgentSelection.provider(for: agent.id) {
                Text(L("Accounts")).font(.headline)
                let accounts = limits.state[provider].filter { $0.account != nil }
                let desktop = TuiAgentID(rawValue: provider.rawValue).flatMap { UsageDesktopApp.registered[$0] }
                if let desktop, desktop.supportsAccountSwitching {
                    Button {
                        Task { loginFailed = !(await limits.addAccount(using: desktop.launchMode)) }
                    } label: {
                        Label(L("Add account"), systemImage: "plus")
                    }
                    if loginFailed { Text(L("Could not start sign-in")).foregroundStyle(.orange) }
                }
                if accounts.isEmpty {
                    Text(L(desktop?.supportsAccountSwitching == true ? "No accounts detected" : "Account details unavailable"))
                        .foregroundStyle(.secondary)
                }
                ForEach(accounts) { item in
                    if let account = item.account {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(account.label).lineLimit(1)
                                if account.isActive {
                                    Label(L("Active"), systemImage: "checkmark.circle.fill")
                                        .font(.caption).foregroundStyle(.green)
                                }
                            }
                            Spacer()
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            } else {
                Text(L("Installed · limits unavailable")).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }
}
