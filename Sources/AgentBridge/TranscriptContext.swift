import Foundation

/// How full a Claude Code session's context is, from the token counts Claude writes in the session's
/// transcript. For sessions without a status line (the VS Code and Cursor extensions). Only the
/// numbers are kept; the conversation text is not stored, logged or sent.
///
/// Tokens, not a percentage: the transcript does not say how large the model's window is.
public enum TranscriptContext {
    /// Read from the end of the file, more only when the first part holds no answer (a large tool
    /// result can fill it).
    static let tails: [UInt64] = [256 << 10, 4 << 20]

    public static func tokens(transcript path: String) -> Int? {
        guard path.hasSuffix(".jsonl"), let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        for tail in tails {
            let start = size > tail ? size - tail : 0
            guard (try? file.seek(toOffset: start)) != nil, let data = try? file.readToEnd() else { return nil }
            switch latest(in: data) {
            case .tokens(let count): return count
            case .compacted: return nil
            case .none: if start == 0 { return nil }
            }
        }
        return nil
    }

    enum Finding: Equatable { case tokens(Int), compacted, none }

    /// The newest main-conversation answer's prompt size. `compacted` when the conversation was
    /// compacted after it, so the count no longer holds.
    static func latest(in data: Data) -> Finding {
        let usage = Data(#""usage""#.utf8), boundary = Data(#""compact_boundary""#.utf8)
        for line in data.split(separator: 0x0A).reversed() {
            guard line.range(of: usage) != nil || line.range(of: boundary) != nil,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if object["type"] as? String == "system", object["subtype"] as? String == "compact_boundary" { return .compacted }
            guard object["type"] as? String == "assistant", object["isSidechain"] as? Bool != true,
                  let counts = (object["message"] as? [String: Any])?["usage"] as? [String: Any] else { continue }
            let total = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                .reduce(0) { $0 + ((counts[$1] as? NSNumber)?.intValue ?? 0) }
            if total > 0 { return .tokens(total) } // zero: an error message Claude Code wrote itself
        }
        return .none
    }
}
