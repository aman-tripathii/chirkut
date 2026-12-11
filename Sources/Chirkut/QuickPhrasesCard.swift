import Assistant
import SwiftUI

/// Settings › Shortcuts › Quick phrases: the person's own "Hey Chirkut, …" commands.
struct QuickPhrasesCard: View {
    @State private var phrases = QuickPhrases.load()
    /// The phrase being added or changed; nil when none is.
    @State private var draft: QuickPhrase?

    var body: some View {
        SKCard(title: "Quick phrases", isNew: true) {
            if draft == nil {
                Button { draft = QuickPhrase(words: "", steps: [.open("")]) } label: { Label("Add phrase", systemImage: "plus") }
                    .buttonStyle(.skOutline).accessibilityIdentifier("quick-phrase-add")
            }
        } content: {
            if phrases.isEmpty, draft == nil {
                Text("Say \u{201C}Hey Chirkut,\u{201D} then your own words, and Chirkut does what you chose.")
                    .font(.system(size: 12)).foregroundStyle(SK.ink3).padding(.vertical, 6)
            }
            ForEach(phrases) { phrase in
                if draft?.id == phrase.id { editor } else {
                    SKLine(label: "\u{201C}Hey Chirkut, \(phrase.words)\u{201D}", sub: phrase.summary) {
                        SKMore {
                            Button("Edit") { draft = phrase }
                            Button("Delete", role: .destructive) { phrases.removeAll { $0.id == phrase.id }; QuickPhrases.save(phrases) }
                        }
                    }
                    .accessibilityIdentifier("quick-phrase-\(phrase.words)")
                }
            }
            if let draft, !phrases.contains(where: { $0.id == draft.id }) { editor }
        }
    }

    // MARK: Editing

    @ViewBuilder private var editor: some View {
        if let draft {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Hey Chirkut,").font(.system(size: 13)).foregroundStyle(SK.ink2)
                    TextField("standup", text: binding(\.words)).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("quick-phrase-words")
                }
                ForEach(draft.steps.indices, id: \.self) { index in stepRow(index) }
                HStack(spacing: 10) {
                    Button { self.draft?.steps.append(.open("")) } label: { Label("Add step", systemImage: "plus") }
                        .buttonStyle(.link).accessibilityIdentifier("quick-phrase-add-step")
                    Spacer()
                    if let problem { Text(problem).font(.system(size: 11.5)).foregroundStyle(SK.risk) }
                    Button("Cancel") { self.draft = nil }.buttonStyle(.skOutline)
                    Button("Save") { save() }.buttonStyle(.skDark).disabled(problem != nil)
                        .accessibilityIdentifier("quick-phrase-save")
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func stepRow(_ index: Int) -> some View {
        let step = draft.flatMap { $0.steps.indices.contains(index) ? $0.steps[index] : nil } ?? .quietHour
        return HStack(spacing: 8) {
            Text("\(index + 1).").font(.system(size: 12).monospacedDigit()).foregroundStyle(SK.ink3).frame(width: 18, alignment: .trailing)
            SKPopup(selection: Binding(get: { step.kind }, set: { kind in setStep(index, kind.step(step.text)) }),
                    options: QuickPhrase.Step.Kind.allCases.map { ($0, $0.label) })
            if let placeholder = step.kind.placeholder {
                TextField(placeholder, text: Binding(get: { step.text }, set: { setStep(index, step.kind.step($0)) }))
                    .textFieldStyle(.roundedBorder)
            } else {
                Spacer()
            }
            if (draft?.steps.count ?? 0) > 1 {
                Button { if draft?.steps.indices.contains(index) == true { draft?.steps.remove(at: index) } } label: { SKGlyph("minus.circle", size: 14).foregroundStyle(SK.ink3) }
                    .buttonStyle(.plain).accessibilityLabel("Remove step \(index + 1)")
            }
        }
    }

    private func setStep(_ index: Int, _ step: QuickPhrase.Step) {
        guard draft?.steps.indices.contains(index) == true else { return }
        draft?.steps[index] = step
    }

    private func binding(_ path: WritableKeyPath<QuickPhrase, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: path] ?? "" }, set: { draft?[keyPath: path] = $0 })
    }

    /// Why it cannot be saved yet, in words.
    private var problem: String? {
        guard let draft else { return nil }
        if QuickPhrases.squeezed(draft.words).isEmpty { return "Type the words to say." }
        if let other = QuickPhrases.match(draft.words, in: phrases.filter { $0.id != draft.id }) { return "\u{201C}\(other.words)\u{201D} is already a phrase." }
        if draft.steps.contains(where: { !$0.isComplete }) { return "Fill in each step." }
        return nil
    }

    private func save() {
        guard var draft, problem == nil else { return }
        draft.words = draft.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = phrases.firstIndex(where: { $0.id == draft.id }) { phrases[index] = draft } else { phrases.append(draft) }
        QuickPhrases.save(phrases)
        self.draft = nil
    }
}
