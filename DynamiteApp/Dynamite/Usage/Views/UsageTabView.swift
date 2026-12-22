//
//  UsageTabView.swift
//  Dynamite — Compact usage list
//

import SwiftUI
import Defaults

struct UsageTabView: View {
    @Default(.usageAgentIDs) private var selectedIDs
    @ObservedObject private var agents = AgentDetectionService.shared
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var rateLimits = RateLimitService.shared
    @ObservedObject private var language = LanguageManager.shared

    @State private var now = Date()
    @State private var viewID = UUID()

    var body: some View {
        GeometryReader { geo in
            let providers = displayProviders
            ZStack {
                if providers.isEmpty && unsupportedAgents.isEmpty {
                    emptyState
                } else {
                    compactListWithMascot(providers: providers, size: geo.size)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(language.revision)
        .onAppear {
            agents.start(scanImmediately: agents.result == nil)
            now = Date()
            rateLimits.setUsageVisible(true, viewID: viewID)
        }
        .onDisappear {
            rateLimits.setUsageVisible(false, viewID: viewID)
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { date in
            now = date
        }
    }

    // MARK: - Data

    private var unsupportedAgents: [DetectedAgent] {
        agents.installedAgents.filter {
            selectedIDs.contains($0.id.rawValue) && UsageAgentSelection.provider(for: $0.id) == nil
        }
    }

    private var displayProviders: [ProviderRateLimits] {
        let order = UsageAgentSelection.providerIDs(selectedIDs)
        let installed = agents.installedAgents.compactMap { UsageAgentSelection.provider(for: $0.id) }
        return order.flatMap { id -> [ProviderRateLimits] in
            let matches = rateLimits.state[id]
            guard installed.contains(id) || matches.contains(where: {
                $0.hasUsableWindows || $0.account != nil || $0.status == .partial
            }) else { return [] }
            if !matches.isEmpty { return matches.map { $0.presenting(at: now) } }
            return [.placeholder(provider: id, status: rateLimits.isFetching ? .fetching : .unavailable)]
        }
    }

    // MARK: - Compact list: mascot left, providers shifted right

    private func compactListWithMascot(providers: [ProviderRateLimits], size: CGSize) -> some View {
        let sidePad: CGFloat = 10
        let gap: CGFloat = 10
        // Square mascot fills most of the notch height
        let mascotSide = min(max(size.height - 16, 56), 120)

        return HStack(alignment: .center, spacing: gap) {
            UsageMascotView(side: mascotSide)
                .padding(.leading, sidePad)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 4) {
                    ForEach(providers) { limits in
                        compactRow(limits)
                    }
                    ForEach(unsupportedAgents) { agent in
                        usageRow {
                            AgentCatalogIcon(agentID: agent.id, size: 18)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(agent.label).font(.notch(size: 12, weight: .medium))
                                Text(L(UsageAgentSelection.unsupportedLabel))
                                    .font(.notch(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            desktopButton(agent: agent.id, rowID: agent.id.rawValue, account: nil)
                        }
                    }
                }
                .padding(.trailing, sidePad)
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: size.width, height: size.height, alignment: .leading)
    }

    private func compactRow(_ limits: ProviderRateLimits) -> some View {
        usageRow {
            CompactProviderChip(limits: limits, now: now,
                                isFetching: rateLimits.isFetching && limits.status == .fetching)
            if let agent = TuiAgentID(rawValue: limits.provider.rawValue) {
                desktopButton(agent: agent, rowID: limits.id, account: limits.account)
            }
        }
    }

    @ViewBuilder
    private func desktopButton(agent: TuiAgentID, rowID: String, account: UsageAccount?) -> some View {
        if let desktop = UsageDesktopApp.registered[agent] {
            UsageOpenButton(
                rowID: rowID,
                agentName: AgentCatalog.label(for: agent),
                account: account,
                desktop: desktop,
                app: agents.desktopURL(for: agent)
            )
            .fixedSize()
        }
    }

    private func usageRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10, content: content)
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.05)))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            if !selectedIDs.isEmpty && (agents.isScanning || rateLimits.isFetching) {
                ProgressView().controlSize(.small)
                Text(L("Loading usage…")).foregroundStyle(.secondary)
            } else {
                Text(L("Select detected agents in Usage settings"))
                    .font(.notch(size: 12, weight: .medium))
                Button(L("Usage settings")) {
                    SettingsWindowController.shared.showUsageSettings()
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Left mascot (rounded square)

struct UsageMascotView: View {
    var side: CGFloat = 72

    var body: some View {
        Group {
            if let img = OrcaIconLoader.image(names: ["usage_mascot", "UsageMascot"]) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(1, contentMode: .fit)
            } else if let asset = NSImage(named: "UsageMascot") {
                Image(nsImage: asset)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(1, contentMode: .fit)
            } else {
                RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .overlay {
                        Image(systemName: "face.smiling")
                            .font(.notch(size: side * 0.35))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: max(6, side * 0.18), style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Compact chip

/// [icon] [miniBar] 0% used 5h · 50% used 1d 23h · 84% used Fable
struct CompactProviderChip: View {
    let limits: ProviderRateLimits
    var now: Date
    var isFetching: Bool = false

    var body: some View {
        HStack(spacing: 9) {
            ProviderIconView(provider: limits.provider, size: 17)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(limits.account?.label ?? limits.provider.displayName)
                        .font(.notch(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(limits.account?.label ?? limits.provider.displayName)
                    if limits.account?.isActive == true {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.notch(size: 10))
                            .foregroundStyle(.green)
                            .help(L("Active account"))
                            .accessibilityLabel(L("Active account"))
                    }
                }
                HStack(spacing: 5) {
                    if limits.status == .fetching || limits.status == .idle {
                        Text(L("Updating…"))
                            .foregroundStyle(.secondary)
                    } else if limits.status == .partial {
                        Text(partialUsageLabel)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .help(L("The provider did not report a usage percentage."))
                    } else if chips.isEmpty {
                        Text(L(limits.error ?? "Unavailable"))
                            .foregroundStyle(limits.status == .error ? .orange : .secondary)
                            .lineLimit(1)
                    } else {
                        if let primary = primaryWindow {
                            CompactMiniBar(usedPercent: primary.usedPercent)
                        }
                        Text(chips.joined(separator: "  ·  "))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(1)
                    }
                }
                .font(.notch(size: 10, weight: .medium).monospacedDigit())
            }
        }
        .opacity(isFetching ? 0.85 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var partialUsageLabel: String {
        if let reset = limits.billingResetAt, Double(reset) > now.timeIntervalSince1970 * 1000 {
            let date = Date(timeIntervalSince1970: Double(reset) / 1000)
            let locale = Locale(identifier: Defaults[.appLanguage].localizationCode)
            let day = date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
            return String(format: L("Connected · resets %@"), day)
        }
        return L("Connected · usage not reported")
    }

    /// First available window drives the mini progress bar (all providers).
    private var primaryWindow: RateLimitWindow? {
        limits.session ?? limits.weekly ?? limits.monthly ?? limits.fableWeekly ?? limits.buckets?.first?.asWindow
    }

    private var chips: [String] {
        var out: [String] = []
        if let session = limits.session {
            let label = OrcaUsageFormatting.chipLabel(for: session, now: now, fable: false)
            out.append(OrcaUsageFormatting.percentUsedLabel(session.usedPercent, suffix: label))
        }
        if let weekly = limits.weekly {
            let label = OrcaUsageFormatting.chipLabel(for: weekly, now: now, fable: false)
            out.append(OrcaUsageFormatting.percentUsedLabel(weekly.usedPercent, suffix: label))
        }
        if let fable = limits.fableWeekly {
            out.append(OrcaUsageFormatting.percentUsedLabel(fable.usedPercent, suffix: "Fable"))
        }
        // Show monthly whenever present (Grok etc.), not only when alone
        if let monthly = limits.monthly {
            let label = OrcaUsageFormatting.chipLabel(for: monthly, now: now, fable: false)
            out.append(OrcaUsageFormatting.percentUsedLabel(monthly.usedPercent, suffix: label))
        }
        if out.isEmpty, let bucket = limits.buckets?.first {
            out.append(OrcaUsageFormatting.percentUsedLabel(bucket.usedPercent, suffix: bucket.name))
        }
        return out
    }
}

struct CompactMiniBar: View {
    let usedPercent: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(OrcaUsageFormatting.barColor(usedPercent: usedPercent))
                    .frame(width: max(2, geo.size.width * CGFloat(min(100, max(0, usedPercent)) / 100)))
            }
        }
        .frame(width: 48, height: 6)
    }
}

// MARK: - Formatting

enum OrcaUsageFormatting {
    static func percentUsedLabel(_ usedPercent: Double, suffix: String) -> String {
        let pct = Int(min(100, max(0, usedPercent)).rounded())
        if suffix.isEmpty { return "\(pct)% used" }
        return "\(pct)% used \(suffix)"
    }

    static func chipLabel(for window: RateLimitWindow, now: Date, fable: Bool) -> String {
        if fable { return "Fable" }
        if let resetsAt = window.resetsAt {
            let ms = Double(resetsAt) - now.timeIntervalSince1970 * 1000
            return formatResetDuration(ms: ms)
        }
        return formatWindowLabel(minutes: window.windowMinutes)
    }

    static func formatWindowLabel(minutes: Int) -> String {
        if minutes == 10_080 { return "wk" }
        if minutes == 300 { return "5h" }
        if minutes == 60 { return "1h" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes % (60 * 24 * 7) == 0 { return "\(minutes / (60 * 24 * 7))wk" }
        if minutes % (60 * 24) == 0 { return "\(minutes / (60 * 24))d" }
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    static func formatResetDuration(ms: Double) -> String {
        if ms <= 0 { return "now" }
        let totalMins = Int(floor(ms / 60_000))
        if totalMins < 60 { return "\(totalMins)m" }
        let hours = totalMins / 60
        let mins = totalMins % 60
        if hours >= 24 {
            let days = hours / 24
            let remHours = hours % 24
            return remHours > 0 ? "\(days)d \(remHours)h" : "\(days)d"
        }
        return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
    }

    static func barColor(usedPercent: Double) -> Color {
        let u = min(100, max(0, usedPercent))
        if u < 60 { return Color(red: 0.22, green: 0.78, blue: 0.45) }
        if u < 80 { return Color(red: 0.92, green: 0.78, blue: 0.18) }
        return Color(red: 0.92, green: 0.28, blue: 0.28)
    }
}
