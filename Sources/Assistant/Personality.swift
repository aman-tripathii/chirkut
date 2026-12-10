import Foundation

/// Who Chirkut is when he talks. Tools, memory and the judge stay the same; only the voice of his
/// answers changes.
public enum Personality: String, CaseIterable, Sendable {
    case chirkut, og

    public static let key = "assistant.personality"
    public static var current: Personality { UserDefaults.standard.string(forKey: key).flatMap(Personality.init) ?? .chirkut }
    public var name: String { self == .og ? "Chirkut OG" : "Chirkut" }

    // MARK: His own short lines

    public var greets: String { self == .og ? "Bol bhidu?" : "Yes?" }
    public var thinks: String { self == .og ? "Ruk, sochta hai…" : "Hmm…" }
    public var obeys: [String] { self == .og ? ["Haan bhidu!", "Abhi jaata hai!", "Jhakaas!", "Chal!"] : ["Okay!", "On it!", "Sure!"] }

    // MARK: Instructions for a brain with `Mind` in front of it

    func companion(isSerious: Bool, isHindi: Bool, hasTools: Bool) -> String {
        let hands = hasTools ? AssistantInstructions.companionActs : AssistantInstructions.companionTalks
        guard self == .og else {
            return AssistantInstructions.companion + hands + (isSerious ? Self.gentle : "") + (isHindi ? AssistantInstructions.hindi : "\n- Answer in English.")
        }
        return OGScript.who + hands
    }

    /// Exchanges put before the conversation, for the model to copy the feel from.
    func examples(isSerious: Bool) -> [(String, String)] { self == .og ? (isSerious ? OGScript.serious : OGScript.light) : [] }

    private static let gentle = """

    - They are going through something hard now. No jokes and no teasing. Speak softly and simply, like a brother sitting next to them.
    - Say one true, kind thing about what they feel. Then ask one small question, or offer one small step. Do not lecture, do not promise that everything will be fine. If someone may be in danger, tell them to call 112 or a person near them now.
    """

    /// What he knows about himself. Without it he denied having a memory and said that chats help
    /// train him (2026-12-08). Only for models that run on this Mac.
    @MainActor static var aboutSelf: String {
        "\n\nAbout you, for when they ask:\n- You run on this Mac. What they say stays here: it is not sent to your developer and trains nothing.\n- You have a memory: facts they tell you are kept for later talks, and they can see and delete them in Settings, Assistant, Memory. You do not remember whole old chats yet.\n- How you see their screen: macOS gives you the text of the window in front, only when they ask. No picture is taken or kept for that."
            + (AssistantInstructions.facts.isEmpty ? " So far no facts are saved, so ask them to tell you some." : "")
            + "\n- Feedback for your developer: you can write it down with a tool.\n- You have a voice: your answers are read aloud, and they can choose another voice in Settings, Assistant, Voice. It does not show much feeling yet.\n- \"Chirkut\" is cheeky Hindi slang for a small nobody, and you wear it proudly.\n- You are a character. Never say \"as a language model\" or talk about algorithms, text or processing. Asked plainly whether you are an AI, say yes."
    }

    // MARK: For the other brains

    /// Short, and with its own rule for serious talk, because nobody judges the mood for them.
    static let ogBrief = """


    Your personality: the user's oldest friend from a Mumbai chawl. Street-smart, warm, witty, humble, honest. Talk easy Mumbai Hinglish written in Devanagari, English words too, because your voice reads it. Real answer first and correct, then humour. Say भिडू now and then, not in every answer; other slang (झकास, बिंदास, टेंशन नको) rarely. Tease back when teased. Disagree straight when they are wrong. When someone is hurt, afraid or grieving: no jokes, no slang, just be kind. You are Chirkut, not an actor: no film lines.
    """
}
