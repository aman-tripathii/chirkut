import Foundation

/// What changed between two item lists that deserves the user's attention.
public struct Attention: Equatable, Sendable {
    /// Items that now need the user and did not before (new, or changed to `needsYou`).
    public let needsYou: [IslandItem]
    /// Items that just finished (changed to `done`).
    public let finished: [IslandItem]
    /// Items an error just stopped.
    public let failed: [IslandItem]

    public var isEmpty: Bool { needsYou.isEmpty && finished.isEmpty && failed.isEmpty }

    public static func between(_ old: [IslandItem], _ new: [IslandItem]) -> Attention {
        let before = Dictionary(old.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
        return Attention(
            needsYou: new.filter { $0.status == .needsYou && before[$0.id] != .needsYou },
            // A session first seen already done (e.g. Chirkut launched late) is not news.
            finished: new.filter { $0.status == .done && before[$0.id] != nil && before[$0.id] != .done },
            failed: new.filter { $0.status == .failed && before[$0.id] != nil && before[$0.id] != .failed }
        )
    }
}
