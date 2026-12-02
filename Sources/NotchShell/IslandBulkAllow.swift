import Foundation

/// "Allow all" for several waiting requests: what would be allowed, listed before anything is
/// sent, and how many were left out for one-by-one review.
public struct IslandBulkAllow: Equatable, Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let detail: String

        public init(id: String, title: String, detail: String) {
            self.id = id; self.title = title; self.detail = detail
        }
    }

    public let entries: [Entry]
    /// Waiting requests not included (risky, long, questions, plans).
    public let leftOut: Int

    public init(entries: [Entry], leftOut: Int) {
        self.entries = entries
        self.leftOut = leftOut
    }

    /// Offered only when it saves clicks: two or more safe requests.
    public static let minimum = 2
    public var isOffered: Bool { entries.count >= Self.minimum }
}
