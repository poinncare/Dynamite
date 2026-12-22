import Foundation

enum UsageAgentSelection {
    static let key = "usageAgentIDs"
    static let defaults = [TuiAgentID.claude, .codex, .grok].map(\.rawValue)
    static let unsupportedLabel = "Installed · limits unavailable"

    static func toggling(_ id: TuiAgentID, in ids: [String]) -> [String] {
        ids.contains(id.rawValue) ? ids.filter { $0 != id.rawValue } : ids + [id.rawValue]
    }

    static func provider(for id: TuiAgentID) -> UsageProviderID? {
        switch id {
        case .claude, .claudeAgentTeams: .claude
        case .codex: .codex
        case .grok: .grok
        default: nil
        }
    }

    static func providerIDs(_ ids: [String]) -> [UsageProviderID] {
        let selected = Set(ids.compactMap(TuiAgentID.init(rawValue:)).compactMap(provider(for:)))
        return [.codex, .claude, .grok].filter(selected.contains)
    }
}
