import Foundation

/// Hindi the way people type it: "एक था जंगल" becomes "Ek tha jangal". Only for showing: the voices
/// read Devanagari far better. Worked out from the letters, because macOS's own transliteration
/// keeps the silent a ("jisane" for "jisne").
public enum Hinglish {
    /// On unless turned off in Settings.
    public static let key = "chat.hinglish"
    public static var isOn: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// For the screen; text without Hindi letters comes back unchanged.
    public static func shown(_ text: String) -> String { isOn ? write(Acting.hidden(text)) : Acting.hidden(text) }

    public static func write(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: isHindi) else { return text }
        var out = "", word: [Unicode.Scalar] = [], startsSentence = true
        func flush() {
            guard !word.isEmpty else { return }
            let latin = spell(word)
            out += startsSentence ? latin.prefix(1).uppercased() + latin.dropFirst() : latin
            startsSentence = false
            word = []
        }
        // Decomposed, so that ड़ is always ड and a dot.
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            if (0x966...0x96F).contains(scalar.value) { flush(); out += String(scalar.value - 0x966); startsSentence = false; continue }
            if scalar == "।" || scalar == "॥" { flush(); out += "."; startsSentence = true; continue }
            if isHindi(scalar) || !word.isEmpty && (scalar == "\u{200D}" || scalar == "\u{200C}") { word.append(scalar); continue }
            flush()
            out.unicodeScalars.append(scalar)
            if ".!?\n".unicodeScalars.contains(scalar) { startsSentence = true } else if scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) { startsSentence = false }
        }
        flush()
        return out.precomposedStringWithCanonicalMapping
    }

    private static func isHindi(_ scalar: Unicode.Scalar) -> Bool { (0x900...0x97F).contains(scalar.value) }

    /// Words whose usual spelling does not follow from their letters.
    private static let usual: [String: String] = [
        "में": "mein", "मैं": "main", "नहीं": "nahi", "क्यों": "kyun", "क्यूं": "kyun", "हूं": "hoon", "हां": "haan", "यह": "yeh", "वह": "woh", "वो": "woh", "न": "na",
        "यहां": "yahan", "वहां": "wahan", "कहां": "kahan", "जहां": "jahan", "वाला": "wala", "वाली": "wali", "वाले": "wale", "वाह": "waah", "वापस": "wapas", "वक्त": "waqt", "बहुत": "bahut", "मां": "maa", "पांच": "paanch", "छह": "chhe", "तुम्हें": "tumhe", "उन्हें": "unhe", "इन्हें": "inhe", "हमें": "hume",
        "मीटिंग": "meeting", "लैपटॉप": "laptop", "मूवी": "movie", "कॉमेडी": "comedy", "एक्शन": "action", "थ्रिलर": "thriller", "जंगल": "jungle", "टाइम": "time", "स्क्रीन": "screen", "म्यूजिक": "music", "म्यूज़िक": "music", "गाइड": "guide", "ऑफिस": "office", "ऑफ़िस": "office", "मूड": "mood", "टेंशन": "tension", "कॉफी": "coffee", "कॉफ़ी": "coffee", "प्लान": "plan", "फ्रेश": "fresh", "फोन": "phone", "फ़ोन": "phone", "सॉन्ग": "song", "कंप्यूटर": "computer", "मैसेज": "message", "ईमेल": "email", "वीडियो": "video", "ऐप": "app", "सॉरी": "sorry", "ओके": "okay", "रिलैक्स": "relax", "चॉकलेट": "chocolate", "मोबाइल": "mobile", "बालकनी": "balcony",
    ].reduce(into: [:]) { $0[$1.key.decomposedStringWithCanonicalMapping] = $1.value }

    private static let consonants: [Unicode.Scalar: String] = [
        "क": "k", "ख": "kh", "ग": "g", "घ": "gh", "ङ": "n", "च": "ch", "छ": "chh", "ज": "j", "झ": "jh", "ञ": "n", "ट": "t", "ठ": "th", "ड": "d", "ढ": "dh", "ण": "n",
        "त": "t", "थ": "th", "द": "d", "ध": "dh", "न": "n", "प": "p", "फ": "ph", "ब": "b", "भ": "bh", "म": "m", "य": "y", "र": "r", "ल": "l", "ळ": "l", "व": "v", "श": "sh", "ष": "sh", "स": "s", "ह": "h",
    ]
    private static let vowels: [Unicode.Scalar: String] = [
        "अ": "a", "आ": "A", "इ": "i", "ई": "I", "उ": "u", "ऊ": "U", "ऋ": "ri", "ए": "e", "ऐ": "ai", "ओ": "o", "औ": "au", "ऑ": "o", "ऍ": "e",
        "ा": "A", "ि": "i", "ी": "I", "ु": "u", "ू": "U", "ृ": "ri", "े": "e", "ै": "ai", "ो": "o", "ौ": "au", "ॉ": "o", "ॅ": "e",
    ]
    private static let dotted = ["k": "q", "kh": "kh", "g": "g", "j": "z", "ph": "f", "d": "d", "dh": "dh"]

    /// One syllable: what comes before the vowel, the vowel (A, I, U are the long ones) and a nasal after it.
    private struct Part { var head = "", letters = 0, vowel = "", isSilentA = false, nasal = false }

    private static func spell(_ word: [Unicode.Scalar]) -> String {
        let plain = String(String.UnicodeScalarView(word.filter { $0 != "\u{200D}" && $0 != "\u{200C}" }.map { $0 == "ँ" ? "ं" : $0 }))
        if let known = usual[plain] { return known }
        // "jisme", "isme", "usme".
        if plain.count > 2, plain.hasSuffix("में") { return spell(Array(plain.unicodeScalars.dropLast(3))) + "me" }
        var parts: [Part] = [], joins = false
        for scalar in plain.unicodeScalars {
            if let sound = consonants[scalar] {
                if joins, !parts.isEmpty { parts[parts.count - 1].head += sound; parts[parts.count - 1].letters += 1 } else { parts.append(Part(head: sound, letters: 1)) }
                parts[parts.count - 1].vowel = "a"
                parts[parts.count - 1].isSilentA = true
                joins = false
            } else if scalar == "़", !parts.isEmpty {
                let head = parts[parts.count - 1].head
                if let from = dotted.keys.filter({ head.hasSuffix($0) }).max(by: { $0.count < $1.count }) { parts[parts.count - 1].head = head.dropLast(from.count) + dotted[from]! }
            } else if scalar == "्", !parts.isEmpty {
                parts[parts.count - 1].vowel = ""
                parts[parts.count - 1].isSilentA = false
                joins = true
            } else if scalar == "ं", !parts.isEmpty {
                parts[parts.count - 1].nasal = true
                parts[parts.count - 1].isSilentA = false
            } else if let sound = vowels[scalar] {
                if scalar.properties.isAlphabetic, scalar.properties.generalCategory == .otherLetter || parts.isEmpty { parts.append(Part(vowel: sound)) } else { parts[parts.count - 1].vowel = sound; parts[parts.count - 1].isSilentA = false }
            } else if scalar == "ः" { parts.append(Part(head: "h", letters: 1)) }
        }
        // ज्ञ is said "gy", and अच्छा is written with one ch.
        for i in parts.indices { parts[i].head = parts[i].head.replacingOccurrences(of: "jn", with: "gy").replacingOccurrences(of: "chchh", with: "chh") }
        // The a that is written but not said: at the end, and between a vowel and a consonant with one.
        if parts.count > 1, let last = parts.last, last.isSilentA, last.letters == 1 || !["y", "r", "v"].contains(where: last.head.hasSuffix) { parts[parts.count - 1].vowel = "" }
        for i in parts.indices.reversed() where i > 0 && i < parts.count - 1 {
            if parts[i].isSilentA, parts[i].letters == 1, !parts[i - 1].vowel.isEmpty, parts[i + 1].letters == 1, !parts[i + 1].vowel.isEmpty { parts[i].vowel = "" }
        }
        // "baat", "theek", "door", but "kahani": long vowels are doubled only in a word of one closed syllable.
        let isShort = parts.filter { !$0.vowel.isEmpty }.count == 1 && (parts.last?.vowel.isEmpty == true || parts.last?.nasal == true)
        var out = ""
        for (i, part) in parts.enumerated() {
            var vowel = part.vowel
            switch vowel {
            case "A": vowel = isShort || i == 0 && part.head.isEmpty ? "aa" : "a"
            case "I": vowel = isShort && parts.count > 1 ? "ee" : "i"
            case "U": vowel = isShort ? "oo" : "u"
            default: break
            }
            // "liye", "gaye", "jaye".
            if part.head.isEmpty, vowel == "e", let before = out.last, "ai".contains(before) { out += "y" }
            // "rehta", "pehle".
            if part.head == "h", part.vowel.isEmpty, i > 0, i < parts.count - 1, parts[i - 1].vowel == "a" { out = out.dropLast() + "e" }
            out += part.head + vowel
            if part.nasal { out += i < parts.count - 1 && ["p", "b", "m"].contains(where: parts[i + 1].head.hasPrefix) ? "m" : "n" }
        }
        return out
    }
}
