import CoreGraphics
import Foundation

/// Something the user told the character to do with itself.
public struct CreatureOrder: Equatable, Sendable {
    public enum Place: String, Sendable { case left, right, middle, top, bottom, notch, here }
    public var places: [Place] = []
    public var act: CreatureAct?
    /// Back to doing what it likes.
    public var free = false
    /// Into the notch (true) or out of it (false).
    public var hide: Bool?
    public init(places: [Place] = [], act: CreatureAct? = nil, free: Bool = false, hide: Bool? = nil) {
        self.places = places; self.act = act; self.free = free; self.hide = hide
    }
}

/// Spoken orders simple enough to run at once, without a model. Anything else is nil and goes to
/// the assistant, so a match must cover the whole sentence, never just a word in it.
public enum SpokenCommand: Equatable, Sendable {
    public enum Scroll: Equatable, Sendable { case up, down, top, bottom }
    case character(CreatureOrder)
    case scroll(Scroll, little: Bool)
    case weather(city: String?)
    case findFile(String)

    public static func parse(_ heard: String) -> SpokenCommand? {
        var text = heard.lowercased().replacingOccurrences(of: "’", with: "'")
        text = text.replacingOccurrences(of: #"[.,!?।]+(\s|$)"#, with: " ", options: .regularExpression)
        // "Hey Chirkut", however the speech model spells it.
        text = text.replacingOccurrences(of: #"^\s*((hey|hi|ok|okay|hello|arre|हे|अरे)\s+)?((ch|sh)[a-z]*\s?(kut|cut|coot|kud|kat|cat|cook|kit)|चिरकुट|चिरकूट)\b"#, with: "", options: .regularExpression)
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        text = text.replacingOccurrences(of: #"^((please|can you|could you|will you|just) )+|( please| for me| now)+$"#, with: "", options: .regularExpression)
        guard !text.isEmpty else { return nil }
        return scroll(text) ?? weather(text) ?? file(text) ?? order(text).map(SpokenCommand.character)
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: "^(?:\(pattern))$"), let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    private static func scroll(_ text: String) -> SpokenCommand? {
        if let m = match(#"(?:scroll|page)(?: it| this| the page)?( a (?:little|bit)| a little bit| thoda| थोड़ा)?(?: all the way)? (?:to the )?(up|down|top|bottom|upar|neeche|niche|ऊपर|नीचे)( a (?:little|bit)| a little bit)?(?: karo| kar do| करो)?"#, text) {
            let way: Scroll = switch m[2] {
            case "up", "upar", "ऊपर": .up
            case "top": .top
            case "bottom": .bottom
            default: .down
            }
            return .scroll(way, little: !m[1].isEmpty || !m[3].isEmpty)
        }
        if let m = match(#"(?:thoda |थोड़ा )?(upar|neeche|niche|ऊपर|नीचे) (?:scroll|स्क्रॉल)(?: karo| kar do| करो| कर दो)?"#, text) {
            return .scroll(m[1] == "upar" || m[1] == "ऊपर" ? .up : .down, little: text.hasPrefix("th") || text.hasPrefix("थ"))
        }
        return nil
    }

    private static func weather(_ text: String) -> SpokenCommand? {
        let today = #"(?: like)?(?: right now| right| now| today| outside| here)*"#
        if match(#"(?:(?:what's|what is|whats|how's|how is|check|tell me|show me) )?(?:the )?(?:weather|temperature)"# + today, text) != nil
            || match(#"(?:aaj (?:ka )?|आज (?:का )?)?(?:mausam|मौसम)(?: kaisa hai| kya hai| कैसा है| क्या है)?"#, text) != nil { return .weather(city: nil) }
        guard let m = match(#"(?:(?:what's|what is|whats|how's|how is|check|tell me|show me) )?(?:the )?(?:weather|temperature)(?: like)? (?:in|at|for|of) ([\p{L}' -]{2,40}?)"# + today, text),
              m[1].split(separator: " ").count <= 3, !["my", "the", "this", "tomorrow", "next"].contains(where: { m[1] == $0 || m[1].hasPrefix($0 + " ") }) else { return nil }
        return .weather(city: m[1].capitalized)
    }

    private static func file(_ text: String) -> SpokenCommand? {
        let kind = "(?:file|files|folder|document|pdf)", verb = "(?:find|search|search for|look for|where is|where's)"
        for pattern in [verb + #" (?:the |my |a )?"# + kind + #" (?:called |named |for )?(.{2,60})"#, verb + #" (?:the |my |a )?(.{2,60}?) "# + kind] {
            if let m = match(pattern, text), !["this", "that", "a", "the", "my", "for"].contains(m[1]) { return .findFile(m[1]) }
        }
        return nil
    }

    // MARK: Orders

    private static let places: [String: CreatureOrder.Place] = words([
        .left: "left baaye baayein baye bayen बाएं बाएँ बाईं बायीं", .right: "right daaye daayein daye dayen दाएं दाएँ दाईं दायीं",
        .middle: "middle center centre beech बीच", .bottom: "bottom down downstairs floor ground dock neeche niche नीचे",
        .top: "top up upstairs upar ऊपर", .notch: "back notch wapas वापस", .here: "here me idhar yahan इधर यहाँ यहां",
    ])
    private static let acts: [String: CreatureAct] = words([
        .sit: "sit baith baitho बैठ बैठो", .sleep: "sleep nap सो सोजा", .dance: "dance naach nacho naacho नाच नाचो", .read: "read book padho पढ़ो",
        .cheer: "jump cheer celebrate kudo कूदो", .hello: "wave hello hi namaste नमस्ते", .stretch: "yawn stretch", .giggle: "laugh giggle hasso हंसो हँसो",
        .work: "laptop", .think: "think", .rest: "stop stay wait stand ruko रुको",
    ])
    private static let fillers = Set("""
    the a an on to at of side over and then please your my screen in into for little bit just can you there corner get take do some go walk run move come stay now yourself \
    jao jaa ja chalo aao ao jaake jakar kar karo ki ke ka taraf pe par mein me aur wahan hi जाओ जा चलो आओ जाकर की के का तरफ पर में और वहाँ वहां कर करो
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func words<T>(_ table: [T: String]) -> [String: T] {
        Dictionary(table.flatMap { key, list in list.split(separator: " ").map { (String($0), key) } }, uniquingKeysWith: { a, _ in a })
    }

    private static func order(_ text: String) -> CreatureOrder? {
        switch text {
        case "go home", "go inside", "hide", "go in", "go away", "go back home", "go in the notch", "go into the notch", "ghar jao", "घर जाओ", "chup jao", "छुप जाओ": return CreatureOrder(hide: true)
        case "come out", "come outside", "bahar aao", "बाहर आओ", "where are you": return CreatureOrder(hide: false)
        case "go play", "go and play", "roam", "roam around", "walk around", "you are free", "you're free", "do what you want", "do whatever you want", "ghumo", "घूमो", "wake up", "stand up", "get up", "uth jao", "उठो", "उठ जाओ":
            return CreatureOrder(free: true)
        case "so jao", "so ja", "sojao", "sit down": return CreatureOrder(act: text == "sit down" ? .sit : .sleep)
        default: break
        }
        let list = text.split(separator: " ").map(String.init)
        guard list.count <= 14 else { return nil }
        var order = CreatureOrder()
        for word in list {
            if let place = places[word], !(word == "me" && !list.contains("to")) { if !order.places.contains(place) { order.places.append(place) } }
            else if let act = acts[word], !(act == .rest && order.act != nil) { order.act = act }
            else if !fillers.contains(word) { return nil }
        }
        // "Sit down on the left": down belongs to sit.
        if order.act == .sit, text.contains("sit down") { order.places.removeAll { $0 == .bottom } }
        // A lone direction is more likely half a sentence.
        guard order.act != nil || (!order.places.isEmpty && list.count > 1) else { return nil }
        return order
    }
}
