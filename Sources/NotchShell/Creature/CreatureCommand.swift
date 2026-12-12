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
    /// Onto its bean bag (true) or off it (false), whatever it is doing.
    public var seat: Bool?
    public init(places: [Place] = [], act: CreatureAct? = nil, free: Bool = false, hide: Bool? = nil, seat: Bool? = nil) {
        self.places = places; self.act = act; self.free = free; self.hide = hide; self.seat = seat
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
    /// Press the link or button with these words on it, in the front window.
    case click(String)
    /// A website or an app.
    case open(String)
    case search(String, on: String)
    case email
    /// What the coding agents are doing.
    case status
    public enum Music: String, Equatable, Sendable { case pause, play, next, previous }
    case music(Music)

    /// With the key held, "Hey Chirkut" is often heard as other words ("Hey, chocolate. Go sit on
    /// the left"), so a sentence that is no order is tried again without its greeting.
    public static func parse(_ heard: String) -> SpokenCommand? {
        if let command = whole(heard) { return command }
        for pattern in [#"^\s*(?:hey|hi|he|play|pay|ok|okay),?\s+[\p{L}]+[,.]?\s+"#, #"^\s*(?:hey|hi|he|play|pay|ok|okay),?\s+[\p{L}]+\s+[\p{L}]+[,.]\s+"#, #"^\s*[\p{L}]+,\s+"#] {
            guard let greeting = heard.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                  heard[greeting].range(of: #"\b(don't|don’t|do|not|never|no)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else { continue }
            if let command = whole(String(heard[greeting.upperBound...])) { return command }
        }
        return nil
    }

    private static func whole(_ heard: String) -> SpokenCommand? {
        var text = heard.lowercased().replacingOccurrences(of: "’", with: "'")
        text = text.replacingOccurrences(of: #"[.,!?।]+(\s|$)"#, with: " ", options: .regularExpression)
        // "Hey Chirkut", however the speech model spells it.
        text = text.replacingOccurrences(of: #"^\s*((hey|hi|ok|okay|hello|arre|हे|अरे)\s+)?((ch|sh)[a-z]*\s?(kut|cut|coot|kud|kat|cat|cook|kit)|चिरकुट|चिरकूट)\b"#, with: "", options: .regularExpression)
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        text = text.replacingOccurrences(of: #"^((please|can you|could you|will you|just) )+|( please| for me| now)+$"#, with: "", options: .regularExpression)
        guard !text.isEmpty else { return nil }
        return scroll(text) ?? weather(text) ?? file(text) ?? email(text) ?? status(text) ?? music(text) ?? order(text).map(SpokenCommand.character) ?? web(text)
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

    private static func music(_ text: String) -> SpokenCommand? {
        let song = "(?:music|song|songs|track|audio|video|playback|gaana|gana|gaane|गाना|गाने|म्यूज़िक|म्यूजिक)", the = "(?: the| this| my| that)?"
        if match("(?:stop|pause|halt|mute)\(the) \(song)(?: playing)?", text) != nil || match("\(song) (?:stop|pause|off|band|roko|rok do|band karo|band kar do|बंद करो|बंद कर दो|रोको)", text) != nil
            || match("(?:gaana |gana |गाना )?(?:band karo|band kar do|roko|बंद करो|रोको)", text) != nil && text.range(of: song, options: .regularExpression) != nil { return .music(.pause) }
        if match("(?:play|resume|start|continue|unpause)\(the) \(song)(?: again)?", text) != nil || match("\(song) (?:play|resume|on|chalao|chala do|chalu karo|चलाओ|चला दो)", text) != nil { return .music(.play) }
        if match("(?:next|skip)(?:\(the) \(song))?", text) != nil || match("(?:play |go to )?(?:the )?next \(song)", text) != nil || match("(?:agla|अगला) \(song)(?: chalao| lagao| चलाओ)?", text) != nil { return .music(.next) }
        if match("(?:play |go to )?(?:the )?(?:previous|last) \(song)", text) != nil || match("(?:go )?back(?: one)? \(song)", text) != nil || match("(?:pichla|pichhla|पिछला) \(song)(?: chalao| lagao| चलाओ)?", text) != nil { return .music(.previous) }
        return nil
    }

    private static func status(_ text: String) -> SpokenCommand? {
        let agents = "(?:agents?|claude|codex|coding agents?|एजेंट)"
        return match("(?:what(?:'s| is| are)|how(?:'s| is| are)|check|tell me|show me|give me)?(?: the| my)? ?(?:status|progress)(?: of| on)?(?: the| my)? ?\(agents)?(?: status| doing)?", text) != nil && text.contains("status")
            || match("(?:\(agents) status|status report)", text) != nil
            || match("what (?:is|are)(?: the| my)? \(agents) (?:doing|up to|working on)", text) != nil
            || match("(?:is|are|has|have)(?: the| my)? \(agents) (?:done|finished|still working|waiting)(?: yet)?", text) != nil
            || match("(?:is |are )?(?:any|anything|something)(?: approvals?)? waiting(?: for me)?", text) != nil
            || match("(?:\(agents) (?:ka |का )?(?:status|स्टेटस)(?: kya hai| batao| क्या है| बताओ)?)", text) != nil ? .status : nil
    }

    private static func email(_ text: String) -> SpokenCommand? {
        let mail = "(?:e-?mails?|mails?|inbox|gmail|ईमेल|मेल)"
        return match("(?:check|read|show|show me|tell me|what's in|any)(?: if i have)?(?: my| the| any)?(?: new| unread| latest)? \(mail)(?: to me)?", text) != nil
            || match("do i have(?: any)?(?: new| unread)? \(mail)", text) != nil
            || match("(?:mera |mere |मेरा |मेरे )?\(mail)(?: check| dikhao| चेक| दिखाओ)(?: karo| kar do| करो)?", text) != nil ? .email : nil
    }

    private static func web(_ text: String) -> SpokenCommand? {
        if let m = match(#"(?:click|tap|press)(?: on)?(?: the)? (.{1,60}?)(?: button| link| tab)?"#, text), !["it", "this", "that", "here", "there"].contains(m[1]), m[1].range(of: #"^(this|that|first|second|third|last|next) "#, options: .regularExpression) == nil { return .click(m[1]) }
        for pattern in [#"(?:search|look up)(?: on)? (google|youtube|amazon|wikipedia) for (.{2,80})"#] { if let m = match(pattern, text) { return .search(m[2], on: m[1]) } }
        if let m = match(#"(?:search for|search|look up|google) (.{2,80}?)(?: on (google|youtube|amazon|wikipedia))?"#, text), m[1].range(of: #"^(my|this|the (page|file|folder|email))\b"#, options: .regularExpression) == nil { return .search(m[1], on: m[2].isEmpty ? "google" : m[2]) }
        let site = text.replacingOccurrences(of: " dot ", with: ".")
        if let m = match(#"(?:open|launch|go to|open up)(?: the)? ((?:[a-z0-9-]+\.)+[a-z]{2,})(?: website)?"#, site) { return .open(m[1]) }
        if let m = match(#"(?:open|launch|open up) ((?:[\p{L}0-9]+)(?: [\p{L}0-9]+){0,2}?)(?: app| website)?"#, text), m[1].range(of: #"^(the|a|an|this|that|my|it|file|folder|up|new)\b"#, options: .regularExpression) == nil { return .open(m[1]) }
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
        .movie: "movie movies film picture popcorn cinema netflix फ़िल्म फिल्म पिक्चर पॉपकॉर्न", .music: "headphones headphone",
        .lounge: "relax lounge chill", .coffee: "coffee chai tea कॉफ़ी चाय", .cool: "cool sunglasses shades", .proud: "king crown proud raja राजा",
        .grumpy: "grumpy sulk angry naraz नाराज़", .love: "love heart hug pyaar प्यार", .cozy: "pillow cozy cold thand ठंड",
    ])
    private static let fillers = Set("""
    the a an on to at of side over and then please your my screen in into for little bit just can you there corner get take do some go walk run move come stay now yourself \
    lets let's let us with watch watching have drink sip put wear grab bring time together enjoy wanna want be king's \
    we are we're going gonna will i i'm im bean bin some fetch only also too while sitting sit-on \
    chalo dekhte dekho dekhenge saath sath pi piyo lo le lao pehno pehen banao baith ke \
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
        case "let's watch a movie", "lets watch a movie", "watch a movie with me", "let's watch a movie get your popcorn", "movie time", "movie dekhte hain", "movie dekhenge", "chalo movie dekhte hain", "picture dekhte hain":
            return CreatureOrder(act: .movie)
        default: break
        }
        // Taking off what it wears: back to its own life ("remove your sunglasses", "take off the crown").
        if match(#"(?:please )?(?:remove|take off|take away|put away|lose|drop)(?: your| the| those| that)? (?:sunglasses|glasses|shades|headphones|crown|popcorn|pillow|heart|mug|coffee)(?: off)?"#, text) != nil
            || match(#"(?:take )?(?:your |the )?(?:sunglasses|glasses|shades|headphones|crown) off"#, text) != nil {
            return CreatureOrder(free: true)
        }
        var list = text.split(separator: " ").map(String.init)
        guard list.count <= 14 else { return nil }
        var order = CreatureOrder()
        // The bean bag is a seat, not an activity: "grab your beanbag" keeps what it is doing.
        let bag = ["beanbag", "bag", "beanbags"]
        if list.contains(where: bag.contains) {
            order.seat = !list.contains { ["without", "no", "off", "leave", "away", "remove"].contains($0) }
            list.removeAll { bag.contains($0) || ["without", "no", "off", "leave", "away", "remove", "from", "out"].contains($0) }
            if list.isEmpty { return order }
        }
        for word in list {
            if let place = places[word], !(word == "me" && !list.contains("to")) { if !order.places.contains(place) { order.places.append(place) } }
            else if let act = acts[word], !(act == .rest && order.act != nil) { order.act = act }
            else if !fillers.contains(word) { return nil }
        }
        // "Sit down on the left": down belongs to sit.
        if order.act == .sit, text.contains("sit down") { order.places.removeAll { $0 == .bottom } }
        // A lone direction is more likely half a sentence.
        guard order.act != nil || order.seat != nil || (!order.places.isEmpty && list.count > 1) else { return nil }
        return order
    }
}
