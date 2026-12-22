import AppKit
import Combine
import Foundation

@MainActor
final class RateLimitService: ObservableObject {
    static let shared = RateLimitService()
    private static let fetchers: [UsageProviderID: @Sendable (CancellationToken) async -> [ProviderRateLimits]] = [
        .claude: { _ in [ClaudeUsageFetcher.fetch()] },
        .codex: { await CodexUsageFetcher.fetchAll(signal: $0) },
        .grok: { [await GrokUsageFetcher.fetch(signal: $0)] },
    ]

    @Published private(set) var state: RateLimitState = .empty
    @Published private(set) var isFetching = false

    @Published private(set) var openingRow: String?
    @Published private(set) var failedRow: String?
    private var refreshWaiter: CheckedContinuation<Void, Never>?

    func openDesktop(
        rowID: String,
        app: URL,
        using desktop: UsageDesktopApp,
        account: UsageAccount?
    ) async {
        guard started, openingRow == nil, desktop.matches(app) else { return }
        openingRow = rowID
        failedRow = nil
        let switchesAccount = desktop.supportsAccountSwitching && account != nil
        // Let any CLI OAuth renewal finish before the helper reads its snapshot.
        if switchesAccount, token != nil {
            await withCheckedContinuation { refreshWaiter = $0 }
        }
        let opened = started ? await launch(app, using: desktop.launchMode, account: account) : false
        if !opened { failedRow = rowID }
        openingRow = nil
        if switchesAccount { await refresh() }
    }

    private func launch(_ app: URL, using mode: UsageDesktopApp.LaunchMode, account: UsageAccount?) async -> Bool {
        switch mode {
        case .currentAccount:
            return await UsageDesktopApp.openCurrentAccount(at: app)
        case .codexAccount:
            guard let account else { return await UsageDesktopApp.openCurrentAccount(at: app) }
            if let providerID = account.managedProviderID {
                return await XPCHelperClient.shared.openCodex(profileID: account.id, providerID: providerID)
            }
            guard account.id.hasPrefix("native:") else { return false }
            return await XPCHelperClient.shared.openCodex(
                profileID: "", providerID: String(account.id.dropFirst("native:".count)))
        }
    }

    func addAccount(using mode: UsageDesktopApp.LaunchMode) async -> Bool {
        switch mode {
        case .currentAccount: return false
        case .codexAccount: return await XPCHelperClient.shared.addCodexAccount()
        }
    }

    private var visibleViews: Set<UUID> = []

    func setUsageVisible(_ visible: Bool, viewID: UUID) {
        if visible {
            visibleViews.insert(viewID)
            refreshIfOlderThan(5)
        } else {
            visibleViews.remove(viewID)
        }
    }

    private var timer: Timer?
    private var token: CancellationToken?
    private var wakeObserver: NSObjectProtocol?
    private var activeObserver: NSObjectProtocol?
    private var lastStartedAt: Date?
    private var started = false

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshIfOlderThan(self.visibleViews.isEmpty ? 15 * 60 : 55)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshIfOlderThan(15) }
        }
        Task { await refresh() }
    }

    func stop() {
        started = false
        timer?.invalidate()
        timer = nil
        token?.cancel()
        token = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        wakeObserver = nil
        activeObserver = nil
        state = .empty
        lastStartedAt = nil
        isFetching = false
    }

    private func refreshIfOlderThan(_ seconds: TimeInterval) {
        if let lastStartedAt, Date().timeIntervalSince(lastStartedAt) < seconds { return }
        Task { await refresh() }
    }

    func refresh() async {
        guard started, openingRow == nil, token == nil else { return }
        let current = CancellationToken()
        token = current
        isFetching = true
        lastStartedAt = Date()

        // Quota snapshots belong to a specific session. A new check may observe
        // a different account, so clear the former snapshot during that check.
        state.beginRefresh(for: Self.fetchers.keys)

        defer {
            refreshWaiter?.resume()
            refreshWaiter = nil
        }
        await withTaskGroup(of: (UsageProviderID, [ProviderRateLimits]).self) { group in
            for (provider, fetch) in Self.fetchers {
                group.addTask { (provider, await fetch(current)) }
            }
            for await (provider, results) in group {
                guard token === current else {
                    group.cancelAll()
                    continue
                }
                state[provider] = results
            }
        }

        guard token === current else { return }
        isFetching = false
        token = nil
    }
}
