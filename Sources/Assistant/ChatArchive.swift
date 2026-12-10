import Foundation

/// A finished or ongoing conversation, as saved.
public struct SavedChat: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var updated: Date
    public var messages: [ChatMessage]

    /// The first question, shortened.
    public var title: String {
        let text = messages.first { $0.role == .user }?.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Chat"
        return text.count > 48 ? String(text.prefix(47)) + "…" : text
    }
}

/// Past chats, one file each, readable only by this user. They never leave the Mac.
public struct ChatArchive: Sendable {
    public static let limit = 100
    let folder: URL

    public init(folder: URL) { self.folder = folder }

    private func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    /// Newest first.
    public func all() -> [SavedChat] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(SavedChat.self, from: $0) } }
            .sorted { $0.updated > $1.updated }
    }

    public func save(_ chat: SavedChat) {
        let files = FileManager.default
        guard let data = try? JSONEncoder().encode(chat) else { return }
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: file(chat.id), options: .atomic)) != nil else { return }
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(chat.id).path)
    }

    public func delete(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }
}

extension Array where Element == ChatMessage {
    /// What a model should be given back: answered questions only, in pairs, without the tool step
    /// lines the chat shows above an answer.
    var answered: [ChatMessage] {
        var result: [ChatMessage] = []
        for (question, answer) in zip(self, dropFirst()) where question.role == .user && answer.role == .assistant {
            let text = answer.text.components(separatedBy: "\n").drop { line in
                line.isEmpty || ["✓ ", "✗ ", "› "].contains(where: line.hasPrefix)
            }.joined(separator: "\n")
            guard !text.isEmpty else { continue }
            // A question about a selection goes back with it, so a follow-up still has the text.
            result += [ChatMessage(id: question.id, role: .user, text: question.prompt),
                       ChatMessage(id: answer.id, role: .assistant, text: text)]
        }
        return result
    }
}
