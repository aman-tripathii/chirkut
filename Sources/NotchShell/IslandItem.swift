import Foundation

/// One thing the island shows. Agent-agnostic: the app maps agent sessions (and later media and
/// assistant activity) onto items, so NotchShell never imports a feature module.
public struct IslandItem: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case needsYou
        case working
        case idle
        case done
    }

    public let id: String
    public let title: String
    public let detail: String?
    public let status: Status
    /// When `status` began; drives the card's timer.
    public let since: Date

    public init(id: String, title: String, detail: String?, status: Status, since: Date) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.since = since
    }
}

extension Array where Element == IslandItem {
    /// The status the compact island shows: the most urgent one present.
    public var headlineStatus: IslandItem.Status? {
        if contains(where: { $0.status == .needsYou }) { return .needsYou }
        if contains(where: { $0.status == .working }) { return .working }
        if contains(where: { $0.status == .done }) { return .done }
        return isEmpty ? nil : .idle
    }
}
