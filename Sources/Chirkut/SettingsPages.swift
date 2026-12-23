import AppKit
import Assistant
import AVFoundation
import NotchShell
import SwiftUI

// The Settings pages with the most controls: Notch, Chirkut, Listening, Assistant, Models.
// Drawn with SettingsKit; every explanation sits behind an (i).

// MARK: - Notch

struct NotchPage: View {
    let app: AppDelegate
    private var look: AppearanceSettings { app.appearance }

    var body: some View {
        SKPage(title: "Notch", subtitle: "How the notch looks and what it shows when closed.",
               tip: "Point at the notch to open it. It closes when the pointer leaves.") {
            SKCard(title: "Look") {
                SKLine(label: "Theme") {
                    SKSegmented(selection: look.binding(\.theme), options: IslandAppearance.Theme.allCases.map { ($0, $0.title) })
                }
                SKLine(label: "Glass") {
                    SKSlider(value: look.binding(\.glassClarity), left: "Solid", right: "Clear")
                        .disabled(look.value.theme == .black).opacity(look.value.theme == .black ? 0.5 : 1)
                }
                SKLine(label: "Colour") {
                    HStack(spacing: 9) {
                        ForEach(IslandAppearance.Accent.allCases) { accent in
                            Button { look.value.accent = accent } label: {
                                Circle().fill(accent.color).frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(SK.ink.opacity(look.value.accent == accent ? 0.85 : 0), lineWidth: 2).padding(-3))
                            }
                            .buttonStyle(.plain)
                            .help(accent.title).accessibilityLabel(accent.title)
                            .accessibilityIdentifier("appearance-accent-\(accent.rawValue)")
                        }
                    }
                }
            }
            SKCard(title: "Closed notch") {
                SKLine(label: "Show", info: "Auto shows agents when any run, otherwise music. Both puts agents left of the notch and music right.") {
                    SKSegmented(selection: look.binding(\.resting), options: IslandAppearance.Resting.allCases.map { ($0, $0.title) })
                        .accessibilityIdentifier("quick-resting")
                }
                SKLine(label: "Width", info: "How far the closed notch reaches to each side. Wider fits longer lyric lines at full size.") {
                    SKSlider(value: look.binding(\.closedWidth), step: 0.05, left: "Snug", right: "Wide")
                        .accessibilityIdentifier("appearance-closed-width")
                }
                SKLine(label: "Message banners", info: "Shows WhatsApp, Messages and other notifications in the notch, with Open and Reply. Read through Accessibility; nothing is stored or sent.") {
                    SKSegmented(selection: Binding(get: { app.bannerMirror.filter }, set: { app.bannerMirror.filter = $0 }),
                                options: BannerFilter.allCases.map { ($0, $0.shortTitle) })
                        .accessibilityIdentifier("quick-banners")
                }
                SKLine(label: "Plan usage beside the notch", sub: "On Agents and Home") { SKSwitch(isOn: look.binding(\.showMeters)) }
            }
            SKCard(title: "Open notch") {
                SKLine(label: "Width") {
                    SKSegmented(selection: look.binding(\.width), options: IslandAppearance.Width.allCases.map { ($0, $0.title) })
                }
                SKLine(label: "Corners") { SKSlider(value: look.binding(\.cornerRadius), range: 16...40, step: 2, left: "Square", right: "Round") }
                SKLine(label: "Text size", sub: textSize) { SKSlider(value: look.binding(\.textOffset), range: -3...3, step: 1, left: "Smaller", right: "Larger") }
                SKLine(label: "Open on hover", sub: look.value.hoverDelay == 0 ? "Instantly" : "After \(Int(look.value.hoverDelay)) ms") {
                    SKSlider(value: look.binding(\.hoverDelay), range: 0...800, step: 50, left: "At once", right: "Slower")
                }
                SKLine(label: "Animations") {
                    SKSegmented(selection: look.binding(\.motion), options: IslandAppearance.Motion.allCases.map { ($0, $0.title) })
                }
                SKLine(label: "Display", info: "On a display without a notch the island floats as a glass card below the top edge.") {
                    SKSegmented(selection: look.binding(\.display), options: IslandAppearance.Display.allCases.map { ($0, $0.title) })
                }
                SKLine(label: "Name of the selected tab") { SKSwitch(isOn: look.binding(\.tabLabels)) }
            }
            SKCard(title: "Tabs") {
                ForEach(IslandTab.allCases) { tab in
                    SKLine(label: tab.title, sub: tab.canHide ? nil : "Always shown") {
                        SKSwitch(isOn: Binding(get: { app.notch.state.visibleTabs.contains(tab) },
                                               set: { app.notch.setTab(tab, visible: $0) }), id: "island-tab-\(tab.rawValue)")
                            .disabled(!tab.canHide).opacity(tab.canHide ? 1 : 0.5)
                    }
                }
            }
            SKCard(title: "Music") {
                SKLine(label: "Lyrics in the Music tab", info: "From LRCLIB (lrclib.net), a free lyrics database. Chirkut sends it only the song's title, artist, album and length.") {
                    SKSwitch(isOn: look.binding(\.lyrics))
                }
                SKLine(label: "Current line on the closed notch", info: "Under: one line below the notch, which steps aside when the pointer comes near. Beside: split around the notch; it can cover menus or menu bar icons.") {
                    if look.value.lyricsUnderNotch {
                        SKSegmented(selection: look.binding(\.lyricPlace), options: IslandAppearance.LyricPlace.allCases.map { ($0, $0.title) })
                            .accessibilityIdentifier("lyric-place")
                    }
                    SKSwitch(isOn: look.binding(\.lyricsUnderNotch), id: "quick-lyrics")
                }
                .disabled(!look.value.lyrics)
                SKLine(label: "Lyrics in English letters", info: "Hindi, Punjabi and other scripts in Latin letters, converted on this Mac. Some words come out approximate.") {
                    SKSwitch(isOn: look.binding(\.romanizeLyrics), id: "quick-romanize")
                }
                SKLine(label: "Move with the music", info: "The meters follow the real beat. macOS asks to let Chirkut record system audio, and shows a purple dot in the menu bar while it does. Chirkut listens only to the app playing the song, only while it plays. Nothing is saved or sent.") {
                    if look.value.beatMeter, app.beatMeter.status == .silent {
                        Button("Allow audio") { GeneralPage.openPrivacy("Privacy_ScreenCapture") }
                            .buttonStyle(.skDark).accessibilityIdentifier("appearance-beat-settings")
                    }
                    SKSwitch(isOn: look.binding(\.beatMeter), id: "appearance-beat")
                }
                SKLine(label: "Animate the level meter", info: "The bars move while music plays, each song with its own rhythm. Chirkut does not listen to the sound for this, and it costs almost no battery.") {
                    SKSwitch(isOn: look.binding(\.animatedMeter))
                }
                SKLine(label: "Meter in the album's colours", info: "The bars take the main colours of the song's cover, worked out on this Mac. Black-and-white covers keep white bars.") {
                    SKSwitch(isOn: look.binding(\.meterColours), id: "appearance-meter-colours")
                }
            }
            SKCard(title: "Beside the notch") {
                SKLine(label: "Headphones and speakers connecting", sub: "With their battery") { SKSwitch(isOn: look.binding(\.deviceBanners)) }
                SKLine(label: "Browser downloads", info: "Watches your Downloads folder for files a browser is still saving. macOS asks you to allow it the first time.") {
                    SKSwitch(isOn: look.binding(\.downloads))
                }
            }
            HStack {
                Spacer()
                Button("Reset to defaults") { look.value = IslandAppearance() }
                    .buttonStyle(.skOutline).accessibilityIdentifier("appearance-reset")
            }
        }
    }

    private var textSize: String {
        let offset = Int(look.value.textOffset)
        return offset == 0 ? "Default" : offset > 0 ? "+\(offset) pt" : "\u{2212}\(-offset) pt"
    }
}

// MARK: - Chirkut

struct ChirkutPage: View {
    static func describe(_ mood: Personality) -> String {
        switch mood {
        case .chirkut: "Warm and witty. Answers in the language you speak."
        case .og: "Your street-smart Mumbai friend. Always talks Hinglish, teases you back, and turns gentle when things are serious. Best with Gemma 4 E4B or a cloud model."
        case .chill: "Your calm old friend. Always talks easy Hinglish, unhurried and kind, with a soft sense of humour. Best with Gemma 4 E4B or a cloud model."
        }
    }

    let app: AppDelegate
    @AppStorage(Personality.key) private var personality = Personality.chirkut
    @AppStorage(Hinglish.key) private var hinglish = true
    private var look: AppearanceSettings { app.appearance }
    private var voice: VoiceSettings { app.voiceSettings }

    var body: some View {
        SKPage(title: "Chirkut", subtitle: "Who Chirkut is, how it sounds and where it goes.",
               pill: SKPill(text: personality.mood, kind: .ok),
               tip: "Double-click Chirkut to talk, or pick it up and drop it anywhere.") {
            SKCard(title: "Mood") {
                SKChoices(selection: $personality, choices: [
                    .init(value: .chirkut, name: "Classic", sub: "Warm and witty", art: "Character/saluting.jpg"),
                    .init(value: .og, name: "Bhidu", sub: "Street-smart, Hinglish", art: "Character/waving.jpg"),
                    .init(value: .chill, name: "Chill", sub: "Calm and easy, Hinglish", art: "Character/sleeping.jpg"),
                ])
                .accessibilityIdentifier("settings-personality")
                Text(Self.describe(personality))
                    .font(.system(size: 11.5)).foregroundStyle(SK.ink3).padding(.bottom, 4)
            }
            SKCard(title: "On screen") {
                SKLine(label: "Let Chirkut out of the notch", info: "It swings out, walks about, types while your agents work, waves when one needs you, cheers when one finishes and dances to your music. Click to tickle it, or pick it up.") {
                    SKSwitch(isOn: look.binding(\.creature), id: "appearance-creature")
                }
                if look.value.creature {
                    SKLine(label: "Size", sub: "\(Int(look.value.creatureSize)) pt") {
                        SKSlider(value: look.binding(\.creatureSize), range: 72...200, step: 4, left: "Tiny", right: "Large")
                            .accessibilityIdentifier("appearance-creature-size")
                    }
                    SKLine(label: "Point before clicking", info: "Before Chirkut clicks or types in an app, the character goes to the spot and points at it, then nods when it worked or shrugs when nothing changed. Each action waits up to 2.5 seconds for it to get there.") {
                        SKSwitch(isOn: look.binding(\.creaturePoints), id: "appearance-creature-points")
                    }
                }
                SKLine(label: "In banners and empty tabs", info: "Its face on the closed notch shows how your agents are doing.") {
                    SKSwitch(isOn: look.binding(\.character), id: "appearance-character")
                }
            }
            SKCard(title: "Voice") {
                SKLine(label: "Voice") {
                    Button("Play") { voice.playSample() }.buttonStyle(.skOutline).accessibilityIdentifier("settings-voice-sample")
                    VoicePicker(voice: voice)
                }
                SKLine(label: "Read answers aloud", sub: "When you ask by voice", info: "Talking again, Stop or ⌃⌥M (mute) ends it.") {
                    SKSwitch(isOn: Binding(get: { voice.spokenReplies }, set: { voice.spokenReplies = $0 }), id: "settings-spoken-replies")
                }
                SKLine(label: "Hindi in English letters", info: "\u{201C}Ek din\u{201D} instead of \u{201C}एक दिन\u{201D}, in Chat and beside the character. The voice is not affected.") {
                    SKSwitch(isOn: $hinglish, id: "settings-hinglish")
                }
            }
            SKSection(symbol: "waveform", title: "Voice packs", subtitle: "Male voices that run on this Mac.")
            ForEach(VoicePack.offered, id: \.kindName) { pack in VoicePackItem(pack: pack, voice: voice) }
        }
        .onAppear { voice.refreshVoices() }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in voice.refreshVoices() }
    }
}

/// The voice menu: the owner's picks, the other pack voices, then the Mac's own.
private struct VoicePicker: View {
    let voice: VoiceSettings

    var body: some View {
        let ready = VoicePack.all.filter(\.isReady)
        SKMenuButton(title: title) {
        Picker("", selection: Binding(get: { voice.voiceID }, set: { voice.voiceID = $0 })) {
            Text("Most natural installed" + (voice.voices.first.map { ": " + $0.name.replacingOccurrences(of: #" \((Premium|Enhanced)\)"#, with: "", options: .regularExpression) } ?? "")).tag("")
            ForEach(VoiceSettings.picks.filter { pick in ready.contains { pick.id.hasPrefix($0.prefix) } }, id: \.id) { Text($0.name).tag($0.id) }
            Divider()
            ForEach(ready, id: \.kindName) { pack in
                ForEach(pack.voices.filter { name in !VoiceSettings.picks.contains { $0.id == pack.prefix + name } }, id: \.self) { Text("\($0.capitalized) (\(pack.kindName))").tag(pack.prefix + $0) }
            }
            Divider()
            ForEach(voice.voices, id: \.identifier) { Text(VoiceSettings.label($0)).tag($0.identifier) }
        }
        .labelsHidden().pickerStyle(.inline)
        }
        .accessibilityIdentifier("settings-voice-choice")
    }

    private var title: String {
        let id = voice.voiceID
        if id.isEmpty { return "Most natural installed" }
        if let pick = VoiceSettings.picks.first(where: { $0.id == id }) { return pick.name }
        if let pack = VoicePack.all.first(where: { id.hasPrefix($0.prefix) }) { return "\(id.dropFirst(pack.prefix.count).capitalized) (\(pack.kindName))" }
        return voice.voices.first { $0.identifier == id }.map(VoiceSettings.label) ?? "Voice"
    }
}

struct VoicePackItem: View {
    let pack: VoicePack
    let voice: VoiceSettings

    var body: some View {
        let supertonic = pack.kind == .supertonic
        SKItem(tile: .symbol(supertonic ? "waveform" : "person.wave.2"), name: pack.kindName,
               badge: supertonic ? "Most emotion" : "Best Hindi",
               description: description,
               meta: supertonic ? "400 MB  •  0.5 GB while talking  •  OpenRAIL-M" : "1.2 GB  •  1.1 GB while talking  •  needs uv") {
            switch pack.state {
            case .ready:
                SKStatus(text: "Installed")
                SKMore {
                    Button("Delete") { pack.remove(); if voice.voiceID.hasPrefix(pack.prefix) { voice.voiceID = "" } }
                        .accessibilityIdentifier("settings-\(pack.kind.rawValue)-delete")
                }
            case .installing(let step):
                ProgressView().controlSize(.small)
                Text(step).font(.system(size: 11.5)).foregroundStyle(SK.ink3)
            case .missing, .failed:
                Button("Download") { Task { await pack.install() } }.buttonStyle(.skDark)
                    .accessibilityIdentifier("settings-\(pack.kind.rawValue)-install")
                SKInfo(text: supertonic
                       ? "By downloading you accept the model's licence and its use restrictions (huggingface.co/Supertone/supertonic-3): no harm, deception or impersonation, and no medical advice."
                       : "Includes espeak-ng (GPL-3.0), run as a separate program. Needs uv.")
            }
        }
    }

    private var description: String {
        if case .failed(let problem) = pack.state { return problem }
        return pack.kind == .supertonic ? "Five male voices that laugh, sigh and breathe." : "Five Indian male voices, English and Hindi."
    }
}

// MARK: - Listening

struct ListeningPage: View {
    let app: AppDelegate
    @AppStorage(DuplexAudio.dimKey) private var dimOthers = "mid"
    @AppStorage(HeyChirkut.siriKey) private var siri = false
    @AppStorage(SecondEar.recogniserKey) private var recogniserChoice = ""
    private var hey: HeyChirkut { app.heyChirkut }
    private var voice: VoiceSettings { app.voiceSettings }

    var body: some View {
        SKPage(title: "Listening", subtitle: "How Chirkut hears you, and only you.",
               pill: !hey.isEnabled ? SKPill(text: "Not listening", kind: .lock)
                   : hey.isAsleep ? SKPill(text: "Asleep", kind: .wait) : SKPill(text: "Listening on this Mac"),
               tip: "Nothing you say is saved. All hearing happens on this Mac.") {
            SKCard(title: "Hey Chirkut") {
                SKLine(label: "Listen for \u{201C}Hey Chirkut\u{201D}", sub: heard,
                       info: "Keeps your Mac's microphone on, so macOS shows its orange dot. No sound is saved, and it stops while the screen is locked. The conversation stays open until you say \u{201C}bye\u{201D} or are quiet for half a minute.") {
                    if hey.isEnabled || hey.lesson != nil { LevelBars(level: Double(hey.level)) }
                    SKSwitch(isOn: Binding(get: { hey.isEnabled }, set: { hey.isEnabled = $0 }), id: "settings-hey-chirkut")
                }
                if hey.isEnabled {
                    SKLine(label: "Stop listening when idle",
                           sub: hey.isAsleep ? "Asleep now. Tap your talk key, double-click Chirkut, or press Listen again."
                               : hey.effectiveIdleMinutes != hey.idleMinutes ? "\(hey.effectiveIdleMinutes) minutes while on battery (Calmer on battery, in General)." : nil,
                           info: "After this long with no conversation the microphone turns off and the orange dot goes away. The time counts from the end of each conversation, never during one, and music or other people talking do not keep it awake. Tap your talk key, double-click Chirkut or ask Siri to start again.") {
                        if hey.isAsleep {
                            Button("Listen again") { hey.wakeUp() }.buttonStyle(.skDark).accessibilityIdentifier("settings-hey-wake")
                        }
                        SKSegmented(selection: Binding(get: { hey.idleMinutes }, set: { hey.idleMinutes = $0 }),
                                    options: IdleClock.choices.map { ($0, $0 == 0 ? "Never" : "\($0) min") })
                            .accessibilityIdentifier("settings-hey-idle")
                    }
                }
                SpeechLanguageLine(hey: hey, voice: voice)
                teach
                // The download lives on the Language line above; here only what else is wrong.
                if let problem = hey.problem, !hey.needsModel {
                    SKLine(label: problem).foregroundStyle(SK.risk)
                }
            }
            if SecondEar.hasRecogniser || SecondEar.hasVoicePrint {
                SKCard(title: "Hearing") {
                    if SecondEar.hasRecogniser {
                        SKLine(label: "Hear Hinglish and its name better", info: "A second recogniser on this Mac listens to each sentence again. It writes \u{201C}Chirkut\u{201D} where dictation writes \u{201C}Chiku\u{201D}. Adds about a quarter of a second.") {
                            SKSwitch(isOn: Binding(
                                get: { UserDefaults.standard.object(forKey: HeyChirkut.hearsBetterKey) as? Bool ?? true },
                                set: { UserDefaults.standard.set($0, forKey: HeyChirkut.hearsBetterKey) }), id: "settings-hey-hears-better")
                        }
                    }
                    let installed = SecondEar.installedRecognisers
                    if installed.count > 1 {
                        SKLine(label: "Recogniser", info: "Qwen3-ASR keeps English in English letters and listens for the name. IndicConformer gets about half as many Hindi words wrong and is faster, but writes everything in Hindi letters, so Chirkut keeps dictation\u{2019}s words when you speak English.") {
                            SKSegmented(selection: Binding(
                                get: { SecondEar.choose(SecondEar.Recogniser(rawValue: recogniserChoice), installed: installed)?.rawValue ?? "" },
                                set: { recogniserChoice = $0 }),
                                options: installed.map { ($0.rawValue, $0.name) })
                                .accessibilityIdentifier("settings-hey-recogniser")
                        }
                    }
                    if SecondEar.hasVoicePrint {
                        let learned = hey.voiceProfile?.prints.count ?? 0
                        SKLine(label: "Only my voice",
                               sub: learned >= HeyChirkut.printsWanted ? "Knows your voice" : "Learning your voice: \(learned) of \(HeyChirkut.printsWanted)",
                               info: "Other people and the TV are ignored, unless they say its name. It learns from the times you call it by name.") {
                            if learned > 0 {
                                SKMore { Button("Forget my voice") { hey.forgetVoice() }.accessibilityIdentifier("settings-hey-forget-voice") }
                            }
                            SKSwitch(isOn: Binding(get: { hey.onlyMine }, set: { hey.onlyMine = $0 }), id: "settings-hey-only-mine")
                        }
                    }
                }
            }
            SKCard(title: "While you talk") {
                SKLine(label: "Other sound", info: "Music and videos keep playing, quieter, while you talk with Chirkut, and stop only if you ask.") {
                    SKSegmented(selection: $dimOthers, options: [("mid", "A lot quieter"), ("min", "A little quieter")])
                        .accessibilityIdentifier("settings-dim-others")
                }
                SKLine(label: "Let Siri start a conversation",
                       info: "In the Shortcuts app make one called Chirkut with the action \u{201C}Open URLs\u{201D} and this address: chirkut://talk. Then say \u{201C}Hey Siri, Chirkut\u{201D}. Siri is the one waiting, so the orange dot shows only while you talk.") {
                    SKSwitch(isOn: $siri, id: "settings-hey-siri")
                }
            }
        }
        .onAppear { voice.refresh(); hey.isWatched = true; Task { await hey.loadVoiceProfile(); await hey.updateStandIn() } }
        .onDisappear { hey.isWatched = false; if hey.lesson != nil { hey.stopTeaching() } }
    }

    private var heard: String? {
        guard hey.isEnabled || hey.lesson != nil else { return nil }
        guard let heard = hey.lastHeard else { return "Say something: the bars move when it hears you." }
        return "Heard: \u{201C}\(heard.text)\u{201D}" + (heard.woke ? "  ✓" : "")
    }

    @ViewBuilder private var teach: some View {
        if let lesson = hey.lesson {
            SKLine(label: lesson.count == 0 ? "Say \u{201C}Hey Chirkut\u{201D}, then pause" : "Got it. Say it again",
                   sub: "\(lesson.count) of \(HeyChirkut.lessons) learned") {
                Button("Stop") { hey.stopTeaching() }.buttonStyle(.skOutline).accessibilityIdentifier("settings-hey-teach-stop")
            }
        } else {
            SKLine(label: "Teach it how you say the name",
                   sub: hey.justLearned ? "Learned. Try it: \u{201C}Hey Chirkut, come here\u{201D}" : hey.learned.isEmpty ? nil : "Also answers to: " + hey.learned.joined(separator: ", "),
                   info: "Say \u{201C}Hey Chirkut\u{201D} four times, the way you say it.") {
                if !hey.learned.isEmpty {
                    SKMore { Button("Forget") { hey.forget() }.accessibilityIdentifier("settings-hey-forget") }
                }
                Button(hey.justLearned || !hey.learned.isEmpty ? "Teach more" : "Teach the name") { hey.teach() }
                    .buttonStyle(.skOutline).accessibilityIdentifier("settings-hey-teach")
            }
        }
    }
}

/// Five bars that rise with the microphone level.
/// The microphone level as a small voice waveform: bars mirrored around a centre line, tallest
/// in the middle, a row of dots in silence. Rising bars looked like a phone's signal strength,
/// which reads as a connection rather than sound (2026-12-10).
struct LevelBars: View {
    let level: Double
    private static let shape: [Double] = [0.35, 0.6, 0.85, 1, 0.8, 0.55, 0.3]
    private static let tallest: CGFloat = 20, dot: CGFloat = 3.5

    var body: some View {
        // Speech sits low on the scale: lift it so ordinary talking fills most of the height.
        let loud = min(level.squareRoot() * 2.5, 1)
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(Self.shape.indices, id: \.self) { index in
                Capsule().fill(loud > 0.08 ? SK.brown : SK.control)
                    .frame(width: 3.5, height: max(Self.dot, Self.tallest * CGFloat(loud * Self.shape[index])))
            }
        }
        .frame(height: Self.tallest)
        .animation(.easeOut(duration: 0.12), value: loud)
        .accessibilityIdentifier("settings-hey-heard")
        .accessibilityLabel("Microphone level")
    }
}

// MARK: - Assistant

struct AssistantPage: View {
    @AppStorage(TraceRecorder.key) private var keepTraces = false
    @AppStorage(VisionPrivacy.consentKey) private var cloudSees = false
    @AppStorage(LlamaServer.adapterKey) private var toolAdapter = false
    let app: AppDelegate
    @State private var tools = UserDefaults.standard.object(forKey: ProviderSettings.toolsKey) as? Bool ?? true
    @State private var askEvery = UserDefaults.standard.bool(forKey: CommitGate.askEveryKey)
    private var settings: ProviderSettings { app.providers }

    var body: some View {
        let brain = settings.choices.first { $0.id == settings.selectedID }?.name ?? "Apple Intelligence"
        SKPage(title: "Assistant", subtitle: "The brain Chirkut thinks with, and what it remembers.",
               pill: SKPill(text: brain.replacingOccurrences(of: " (on this Mac)", with: ""), kind: brain.contains("on this Mac") ? .lock : .ok),
               tip: "Say \u{201C}remember that…\u{201D} or \u{201C}forget…\u{201D} any time.") {
            ProfileCard(app: app)
            SKCard(title: "Brain") {
                SKLine(label: "Think with", info: "Apple Intelligence runs on this Mac and needs nothing. Downloaded models appear here, models other apps already put on this Mac (Ollama, LM Studio, the terminal), and any cloud service whose key you add under Models.") {
                    SKPopup(selection: Binding(get: { settings.selectedID }, set: { settings.select($0) }),
                            options: settings.choices.map { ($0.id, $0.name) })
                        .accessibilityIdentifier("settings-brain")
                }
                // The tool-call check on a new pick (slice 7.4): what it found, and "Use anyway" when it failed.
                if let note = settings.selectionNote {
                    HStack(spacing: 8) {
                        Text(note).font(.system(size: 11)).foregroundStyle(SK.ink.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                        if settings.failedPick != nil {
                            Button("Use anyway") { settings.useFailedPick() }.buttonStyle(.skOutline)
                                .accessibilityIdentifier("settings-brain-use-anyway")
                        }
                    }
                }
                SKLine(label: "Use tools", info: "Lets the assistant look things up on this Mac and act in your apps: the time, your calendar, the song playing, clicking and typing for you.") {
                    SKSwitch(isOn: Binding(get: { tools }, set: { tools = $0; settings.toolsEnabled = $0 }), id: "settings-tools")
                }
                // Only where an add-on file sits beside a downloaded model (the developer's Macs for now), never a dead switch.
                if LlamaServer.anyAdapter() {
                    SKLine(label: "Tool-call add-on", info: "A small add-on trained to help the model on this Mac pick the right tool and call it at once. It applies only to the model it was trained for, and the model restarts with it on its next use. In tests it chose the right tool more often in tasks it had not seen and answered about a third faster; it did not fill in details better. Off by default.") {
                        SKSwitch(isOn: $toolAdapter, id: "settings-tool-adapter")
                    }
                }
                SKLine(label: "Plan jobs with", info: "Before a job (a message starting \u{201C}job:\u{201D}) starts, a model writes its steps and the checks that prove it is done, and writes them again if a check fails. The steps still run on this Mac. A cloud planner receives the job's goal and, when planning again, the one-line list of steps taken and the checks still false, never the screen. Off by default.") {
                    SKPopup(selection: Binding(get: { settings.plannerChoice }, set: { settings.plannerChoice = $0 }),
                            options: settings.plannerChoices)
                        .accessibilityIdentifier("settings-job-planner")
                }
                SKLine(label: "Hand a stuck step to", info: "When the model on this Mac fails a job's step twice in a row, a stronger cloud model takes that one step (at most three times a job), then the model on this Mac carries on. It receives what the local model sees for that step, including the text of the app window it is working in, never a picture of it. Off by default.") {
                    SKPopup(selection: Binding(get: { settings.escalationChoice }, set: { settings.escalationChoice = $0 }),
                            options: settings.escalationChoices)
                        .accessibilityIdentifier("settings-job-escalation")
                }
                SKLine(label: "Keep jobs for training", info: "When a job is confirmed done, Chirkut keeps what the model saw at each step and what it did, on this Mac only (Application Support, Chirkut, Traces), to teach a future model. Never pictures. Jobs that were not confirmed are deleted. Off by default.") {
                    SKSwitch(isOn: $keepTraces, id: "settings-keep-traces")
                }
                SKLine(label: "Let cloud models see windows", info: "With a cloud brain, Chirkut may send a picture of the app window it is working in, for drawings, canvases and apps that give no text, and click what the model points at. The notch says each time a picture goes out. Never for password managers, Keychain, Messages, WhatsApp, Telegram or Signal. Off by default: with a brain on this Mac, pictures never leave it.") {
                    SKSwitch(isOn: $cloudSees, id: "settings-cloud-sees-windows")
                }
                SKLine(label: "Ask before every action", info: "Off: Chirkut clicks and types on its own, showing where with an outline and a Stop button, and asks you only before something that cannot be undone, such as sending, deleting, paying or buying. On: it asks before every action.") {
                    SKSwitch(isOn: Binding(get: { askEvery }, set: { askEvery = $0; UserDefaults.standard.set($0, forKey: CommitGate.askEveryKey) }), id: "settings-ask-every-action")
                }
            }
            WebCard(app: app)
            ToolServersCard(app: app)
            MemoryCard(memory: app.memory)
            ChatsCard(store: app.chatStore)
            // The extension is not in the shared app yet: the section appears once a browser was
            // set up (the developer's Mac), never as a dead end on a friend's.
            if !app.browserSettings.registered.isEmpty || app.browserSettings.connected != nil {
                BrowserItems(settings: app.browserSettings)
            }
        }
    }
}

/// Who the person is, in their own words: kept on this Mac and given to the brain as context.
/// Drawn as Chirkut's note about you rather than a form, in the same type as every other page:
/// the name large, what to call you, how to say it and the city in one sentence of inline fields.
private struct ProfileCard: View {
    let app: AppDelegate
    @State private var profile = UserProfile.load()
    @State private var city = ""

    var body: some View {
        SKCard(title: "You") {
            HStack(alignment: .center, spacing: 16) {
                initial
                VStack(alignment: .leading, spacing: 8) {
                    TextField("", text: bound(\.name), prompt: Text("Your name").foregroundStyle(SK.ink3.opacity(0.7)))
                        .textFieldStyle(.plain).font(.system(size: 20, weight: .semibold)).foregroundStyle(SK.ink)
                        .accessibilityLabel("Your name").accessibilityIdentifier("profile-name")
                    sentence
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            note
        }
    }

    /// The first letter in a pencil circle; Chirkut's face before there is a name.
    private var initial: some View {
        ZStack {
            Circle().fill(SK.tag)
            Circle().strokeBorder(SK.brown.opacity(0.55), lineWidth: 1.5)
            if let letter = profile.address.first ?? profile.name.first {
                Text(String(letter).uppercased()).font(.system(size: 24, weight: .semibold)).foregroundStyle(SK.brown)
            } else {
                SKIcon(name: "chirkut", symbol: "person").foregroundStyle(SK.brown).padding(14)
            }
        }
        .frame(width: 64, height: 64)
        .accessibilityHidden(true)
    }

    /// "Chirkut calls you Aman · says it Uh-mun 🔈 · lives in Pune", each word an inline field.
    private var sentence: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { callPart; dot; sayPart; dot; cityPart }
            VStack(alignment: .leading, spacing: 6) { callPart; HStack(spacing: 6) { sayPart; dot; cityPart } }
        }
        .font(.system(size: 13)).foregroundStyle(SK.ink2)
    }

    private var dot: some View { Text("·").foregroundStyle(SK.ink3) }

    private var callPart: some View {
        HStack(spacing: 5) {
            Text("Chirkut calls you")
            inline(profile.address.isEmpty ? "a nickname" : profile.address, \.callMe, width: 96, id: "profile-call-me")
            SKInfo(text: "What Chirkut calls you. Empty means your first name. Saying \u{201C}call me …\u{201D} to Chirkut changes it too.")
        }
    }

    private var sayPart: some View {
        HStack(spacing: 5) {
            Text("says it")
            inline("as it sounds", \.sayItAs, width: 96, id: "profile-say-it")
            Button { app.sayAloud("Hi \(profile.address)! Is that how you say it?") } label: {
                SKGlyph("person.wave.2", size: 17).foregroundStyle(profile.address.isEmpty ? SK.ink3 : SK.brown)
            }
            .buttonStyle(.plain).disabled(profile.address.isEmpty)
            .help("Hear Chirkut say it").accessibilityLabel("Hear Chirkut say your name").accessibilityIdentifier("profile-hear")
        }
    }

    private var cityPart: some View {
        HStack(spacing: 5) {
            Text("lives in")
            TextField("", text: $city, prompt: Text(app.weather.place?.name ?? "your city").foregroundStyle(app.weather.place == nil ? SK.ink3 : SK.ink))
                .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(SK.ink)
                .frame(width: 96).onSubmit(saveCity)
                .overlay(alignment: .bottom) { underline }
                .help("Type a city and press Return. Used for the weather; never an address.")
                .accessibilityLabel("Your city").accessibilityIdentifier("profile-city")
            if let error = app.weather.error { Text(error).font(.system(size: 11)).foregroundStyle(SK.risk) }
        }
    }

    /// Ruled paper in Chirkut's handwriting.
    private var note: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("Anything else Chirkut should know").font(.system(size: 13)).foregroundStyle(SK.ink)
                SKInfo(text: "Work, interests, how you like answers. Kept on this Mac and given to the brain you choose with each question.")
                Spacer()
                Text("\(profile.about.count) / \(UserProfile.aboutLimit)").font(.system(size: 11)).foregroundStyle(SK.ink3)
            }
            ZStack(alignment: .topLeading) {
                if profile.about.isEmpty {
                    Text("I make apps, love cricket, and like short answers in Hinglish…")
                        .font(.system(size: 13)).foregroundStyle(SK.ink3)
                        .padding(.horizontal, 13).padding(.top, 9).allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { profile.about }, set: { profile.about = String($0.prefix(UserProfile.aboutLimit)); profile.save() }))
                    .font(.system(size: 13)).foregroundStyle(SK.ink)
                    .scrollContentBackground(.hidden).padding(.horizontal, 8).padding(.top, 8)
                    .accessibilityLabel("Anything else Chirkut should know").accessibilityIdentifier("profile-about")
            }
            .frame(height: 84)
            .background(RoundedRectangle(cornerRadius: 10).fill(SK.field))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(SK.control))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(.top, 6)
    }

    private var underline: some View {
        Rectangle().fill(SK.brown.opacity(0.45)).frame(height: 1).offset(y: 3)
    }

    private func inline(_ prompt: String, _ key: WritableKeyPath<UserProfile, String>, width: CGFloat, id: String) -> some View {
        TextField("", text: bound(key), prompt: Text(prompt).foregroundStyle(profile[keyPath: key].isEmpty && key == \.callMe && !profile.address.isEmpty ? SK.ink : SK.ink3))
            .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(SK.ink)
            .frame(width: width)
            .overlay(alignment: .bottom) { underline }
            .accessibilityIdentifier(id)
    }

    private func bound(_ key: WritableKeyPath<UserProfile, String>) -> Binding<String> {
        Binding(get: { profile[keyPath: key] }, set: { profile[keyPath: key] = $0; profile.save() })
    }

    private func saveCity() {
        let name = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        city = ""
        Task { await app.weather.choose(name) }
    }
}

/// Looking things up online: context.dev with the person's own key, and Wikipedia without one.
private struct WebCard: View {
    let app: AppDelegate
    @AppStorage(WebTools.searchKey) private var search = true
    @AppStorage(WebTools.wikipediaKey) private var wikipedia = true
    @AppStorage(WebTools.withoutRetentionKey) private var withoutRetention = false
    @State private var hasKey = KeychainStore().contains(WebTools.keychainAccount)
    @State private var draft = ""
    @State private var problem: String?
    @State private var checking = false
    @State private var checked: String?

    var body: some View {
        SKCard(title: "Web") {
            SKLine(label: "Search the web", sub: hasKey ? (checked ?? "With your context.dev key, kept in your Keychain.") : (problem ?? "Add a context.dev key to search and read pages."),
                   info: "News, prices, scores and anything recent. Your question goes to context.dev, asked not to keep it (zero data retention); an answer without their confirmation is thrown away. Each search uses about 2 of your credits, each page about 1.") {
                if hasKey {
                    Button(checking ? "Checking…" : "Check", action: check).buttonStyle(.skOutline).disabled(checking)
                        .accessibilityIdentifier("settings-web-check")
                    SKSwitch(isOn: Binding(get: { search }, set: { search = $0; app.refreshWebTools() }), id: "settings-web-search")
                    SKMore {
                        Button("Remove key", role: .destructive) { removeKey() }.accessibilityIdentifier("settings-web-remove-key")
                    }
                } else {
                    SecureField("context.dev key", text: $draft)
                        .textFieldStyle(.roundedBorder).frame(width: 180)
                        .onSubmit(saveKey)
                        .accessibilityIdentifier("settings-web-key")
                    Button("Save", action: saveKey).buttonStyle(.skDark)
                        .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    SKMore { Link("Get a key", destination: URL(string: "https://www.context.dev/")!) }
                }
            }
            if hasKey {
                SKLine(label: "Search without zero data retention",
                       sub: withoutRetention ? "Accepted. Chirkut still asks for retention first, and uses it once your account has it." : "Off: searches stop if your account has no zero data retention.",
                       info: "Only matters while context.dev has not turned on zero data retention for your account. With this on, context.dev may keep what Chirkut searches for and the pages it reads, and its terms let it use them to train models. Its servers are in the US. Your questions can include personal details, so turn this on only if you accept that.") {
                    SKSwitch(isOn: Binding(get: { withoutRetention }, set: { withoutRetention = $0; checked = nil; app.refreshWebTools() }),
                             id: "settings-web-without-retention")
                }
                .disabled(!search)
            }
            SKLine(label: "Wikipedia", info: "Facts about people, places and things, from Wikipedia's free public service. No key. What you ask is sent to Wikipedia.") {
                SKSwitch(isOn: Binding(get: { wikipedia }, set: { wikipedia = $0; app.refreshWebTools() }), id: "settings-web-wikipedia")
            }
        }
    }

    private func saveKey() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try KeychainStore().save(key, for: WebTools.keychainAccount)
            draft = ""
            problem = nil
            hasKey = true
            search = true
            app.refreshWebTools()
        } catch {
            problem = "Could not save the key (\(error))."
        }
    }

    /// One real search (about 2 credits), and context.dev's answer in plain words.
    private func check() {
        // Read in the task below, off the main thread: a Keychain dialog must not freeze Settings.
        checking = true
        checked = nil
        Task {
            let key = try? await Task.detached(operation: { try KeychainStore().readChecked(WebTools.keychainAccount) }).value
            if let key {
                checked = await WebTools.check(key: key, withoutRetention: withoutRetention).text
            } else {
                checked = "Chirkut could not read the saved key. Save it again, or choose Always Allow when macOS asks."
            }
            checking = false
        }
    }

    private func removeKey() {
        try? KeychainStore().delete(WebTools.keychainAccount)
        hasKey = false
        app.refreshWebTools()
    }
}

private struct MemoryCard: View {
    @Bindable var memory: UserMemory
    @State private var showsFacts = false

    var body: some View {
        SKCard(title: "Memory") {
            SKLine(label: "Learn about me from what I say", info: "Picked out on this Mac and kept only here. Never passwords or long numbers. If you choose a cloud model, it sees these facts with your questions.") {
                SKSwitch(isOn: $memory.learns, id: "settings-memory-learns")
            }
            SKLine(label: "What it knows", sub: memory.facts.isEmpty ? "Nothing yet" : "\(memory.facts.count) \(memory.facts.count == 1 ? "fact" : "facts")") {
                if !memory.facts.isEmpty {
                    if memory.facts.count > 1 {
                        SKMore { Button("Forget everything", role: .destructive) { memory.forgetAll() }.accessibilityIdentifier("settings-memory-clear") }
                    }
                    Button(showsFacts ? "Hide" : "Show facts") { withAnimation(.snappy) { showsFacts.toggle() } }.buttonStyle(.skOutline)
                }
            }
            if showsFacts {
                ForEach(memory.facts) { fact in
                    HStack(alignment: .top) {
                        Text(fact.text).font(.system(size: 12.5)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { memory.forget(fact.id) } label: { SKGlyph("xmark.circle.fill", size: 15).foregroundStyle(SK.ink3) }
                            .buttonStyle(.plain).accessibilityLabel("Forget: \(fact.text)")
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }
}

private struct ChatsCard: View {
    let store: ChatStore

    var body: some View {
        SKCard(title: "Chats") {
            SKLine(label: "Keep past chats", info: "The last \(ChatArchive.limit) chats are saved on this Mac only. Reopen one from the clock in Chat. Turning this off stops saving and hides them; it does not delete them.") {
                SKMore { Button("Delete all past chats…", role: .destructive, action: confirmDelete).accessibilityIdentifier("settings-delete-chats") }
                SKSwitch(isOn: Binding(get: { store.keepsHistory }, set: {
                    UserDefaults.standard.set($0, forKey: AppDelegate.chatHistoryKey)
                    store.keepsHistory = $0
                }), id: "settings-keep-chats")
            }
        }
    }

    private func confirmDelete() {
        let alert = NSAlert()
        alert.messageText = "Delete all past chats?"
        alert.informativeText = "They are removed from this Mac and cannot be brought back."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { store.deleteHistory() }
    }
}

private struct BrowserItems: View {
    let settings: BrowserSettings

    var body: some View {
        SKSection(symbol: "globe", title: "Browser", subtitle: "With the Chirkut extension, the assistant reads pages you open and acts after you approve.")
        ForEach(settings.browsers) { browser in
            let ready = settings.registered.contains(browser.id)
            let live = settings.connected == browser.name
            SKItem(tile: browser.id == "chrome" ? .logo("chrome") : .symbol("globe"), name: browser.name,
                   description: live ? "Connected. Links open at once; buttons ask first." : ready ? "Ready. Load the extension (chirkut-chrome) in it." : "Not connected.",
                   meta: "Password and card fields are never touched") {
                if ready {
                    SKStatus(text: live ? "Connected" : "Ready", tone: live ? .ok : .wait)
                    SKMore { Button("Disconnect") { settings.disconnect(browser) }.accessibilityIdentifier("settings-browser-disconnect-\(browser.id)") }
                } else {
                    Button("Connect") { settings.connect(browser) }.buttonStyle(.skDark)
                        .accessibilityIdentifier("settings-browser-connect-\(browser.id)")
                }
            }
        }
        if let problem = settings.problem {
            Text(problem).font(.system(size: 12)).foregroundStyle(SK.risk)
        }
        Color.clear.frame(height: 0).onAppear { settings.refresh() }
    }
}

// MARK: - Models

struct ModelsPage: View {
    @Bindable var settings: ProviderSettings
    @State private var tab = Tab.device
    enum Tab: Hashable { case device, cloud }
    private let device = DeviceProfile.current

    var body: some View {
        SKPage(title: "Models", subtitle: "Choose and manage the models that power Chirkut.",
               pill: SKPill(text: "Downloads checked", kind: .ok),
               tip: tab == .device ? "On-device models work offline and keep what you say on this Mac." : "Keys stay in your Keychain and go only to that provider.") {
            ModelTabs(tab: $tab)
            if tab == .device {
                let recommended = ModelCatalog.recommended(for: device)?.id
                ForEach(CatalogModel.Tier.allCases, id: \.self) { tier in
                    let models = settings.catalogue.filter { $0.tier == tier }
                    if !models.isEmpty {
                        SKSection(symbol: "laptopcomputer", title: tier.title, subtitle: "Run on this Mac (\(Self.gigabytes(device.memoryBytes)) of memory).")
                        ForEach(models) { model in ModelItem(model: model, settings: settings, recommended: model.id == recommended) }
                    }
                }
                FoundItems(settings: settings, device: device)
                SKCard(title: "Add a model") {
                    HStack {
                        TextField("Paste a Hugging Face link to a GGUF model", text: $settings.linkDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { settings.addFromLink() }
                            .accessibilityIdentifier("model-link")
                        if settings.isLooking { ProgressView().controlSize(.small) }
                        Button("Add") { settings.addFromLink() }.buttonStyle(.skDark)
                            .disabled(settings.isLooking || settings.linkDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            .accessibilityIdentifier("model-link-add")
                        SKInfo(text: "Chirkut reads the model's public page (file size, checksum, licence) and nothing else. Text models only.")
                    }
                    if let message = settings.linkMessage {
                        Text(message).font(.system(size: 11.5)).foregroundStyle(SK.ink3).padding(.top, 4)
                    }
                }
            } else {
                SKSection(symbol: "cloud", title: "Cloud models", subtitle: "Bring your own key. Chirkut talks to the provider directly.")
                ForEach(CloudService.allCases) { service in CloudItem(service: service, settings: settings) }
            }
        }
    }

    static func gigabytes(_ bytes: Int64) -> String { String(format: "%.1f GB", Double(bytes) / 1_073_741_824) }
}

/// Models other apps or the terminal already put on this Mac: nothing to download.
private struct FoundItems: View {
    let settings: ProviderSettings
    let device: DeviceProfile

    var body: some View {
        SKSection(symbol: "externaldrive", title: "Already on this Mac", subtitle: "From Ollama, LM Studio, Hugging Face or the terminal. Nothing to download.")
        if settings.found.isEmpty {
            SKLine(label: settings.isFinding ? "Looking\u{2026}" : "None found",
                   info: "Chirkut looks for GGUF models where Ollama, LM Studio, Hugging Face, llama.cpp, GPT4All and Jan keep them, and in a models folder in your home folder. It also asks Ollama, LM Studio and llama-server on this Mac, if they are running. It never looks in Documents, Downloads or Desktop.") {
                Button("Look again") { settings.findModels() }.buttonStyle(.skOutline).disabled(settings.isFinding)
                    .accessibilityIdentifier("models-found-refresh")
            }
        }
        ForEach(settings.found) { model in
            let fit = model.bytes.map { ModelFit.of(bytes: $0, on: device) } ?? .comfortable
            SKItem(tile: .symbol("cpu"), name: model.name, description: description(model, fit),
                   meta: ([model.origin] + (model.bytes.map { [ModelsPage.gigabytes($0)] } ?? [])).joined(separator: "  \u{2022}  ")) {
                if settings.selectedID == model.id {
                    SKStatus(text: "In use")
                } else {
                    Button("Use") { settings.select(model.id) }.buttonStyle(.skDark)
                        .disabled(fit == .tooLarge).opacity(fit == .tooLarge ? 0.5 : 1)
                        .accessibilityIdentifier("models-found-use")
                }
            }
        }
        if !settings.found.isEmpty {
            Button("Look again") { settings.findModels() }.buttonStyle(.link).disabled(settings.isFinding)
                .accessibilityIdentifier("models-found-refresh")
        }
        Color.clear.frame(height: 0).onAppear { settings.findModels() }
    }

    private func description(_ model: FoundModel, _ fit: ModelFit) -> String {
        let runs = if case .server = model.source { "Answered by \(model.origin), which must be open." } else { "Runs in Chirkut. \(model.origin) does not need to be open." }
        switch fit {
        case .comfortable: return runs
        case .tight: return runs + " Fits if you close other apps."
        case .tooLarge: return "Too large for this Mac."
        }
    }
}

/// On-device or Cloud, over a hairline.
private struct ModelTabs: View {
    @Binding var tab: ModelsPage.Tab
    var body: some View {
        HStack(spacing: 26) {
            item(.device, "laptopcomputer", "On-device models")
            item(.cloud, "cloud", "Cloud models")
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(SK.line).frame(height: 1) }
    }

    private func item(_ value: ModelsPage.Tab, _ symbol: String, _ title: String) -> some View {
        Button { tab = value } label: {
            VStack(spacing: 9) {
                HStack(spacing: 7) { SKGlyph(symbol, size: 17); Text(title) }.font(.system(size: 13, weight: tab == value ? .semibold : .regular))
                    .foregroundStyle(tab == value ? SK.ink : SK.ink2)
                Rectangle().fill(tab == value ? SK.dark : .clear).frame(height: 2)
            }
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("models-tab-\(value == .device ? "device" : "cloud")")
    }
}

private struct ModelItem: View {
    let model: CatalogModel
    let settings: ProviderSettings
    let recommended: Bool
    private var downloader: ModelDownloader { settings.downloader }

    var body: some View {
        let fit = ModelFit.of(model, on: DeviceProfile.current)
        let open = ModelCatalog.openLicenses.contains(model.license.lowercased())
        SKItem(tile: tile, name: model.name, badge: recommended ? "Recommended" : open ? nil : "Read the licence",
               description: detail(fit),
               meta: [model.maker, ModelsPage.gigabytes(model.sizeBytes), model.license.uppercased()].joined(separator: "  •  ")
                   + (settings.stats[model.id].map { "\nOn this Mac: " + $0.summary } ?? "")) {
            actions(fit)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("model-\(model.id)")
    }

    private var tile: SKTileKind {
        switch model.maker {
        case "Google": .logo("google-icon")
        case "Hugging Face": .logo("hugging-face")
        default: .symbol("cpu")
        }
    }

    private func detail(_ fit: ModelFit) -> String {
        if settings.measuring == model.id { return "Measuring on this Mac…" }
        switch fit {
        case .comfortable: return model.summary
        case .tight: return model.summary + " Fits if you close other apps."
        case .tooLarge: return "Too large for this Mac."
        }
    }

    @ViewBuilder private func actions(_ fit: ModelFit) -> some View {
        switch downloader.state(model) {
        case .notDownloaded:
            Button("Download") { downloader.download(model) }.buttonStyle(.skDark)
                .disabled(fit == .tooLarge).opacity(fit == .tooLarge ? 0.5 : 1)
                .accessibilityIdentifier("download-\(model.id)")
            if model.id.hasPrefix("hf-") {
                SKMore { Button("Remove from the list") { settings.removeCustom(model) }.accessibilityIdentifier("remove-\(model.id)") }
            }
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 80).tint(SK.brown)
            Text("\(Int(fraction * 100))%").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(SK.ink3)
            Button("Pause") { downloader.pause(model) }.buttonStyle(.skOutline).accessibilityIdentifier("pause-\(model.id)")
        case .paused(let fraction):
            Text(fraction > 0 ? "Paused at \(Int(fraction * 100))%" : "Paused").font(.system(size: 11.5)).foregroundStyle(SK.ink3)
            Button("Resume") { downloader.download(model) }.buttonStyle(.skDark).accessibilityIdentifier("resume-\(model.id)")
            SKMore { Button("Cancel download") { downloader.cancel(model) } }
        case .verifying:
            ProgressView().controlSize(.small)
            Text("Checking…").font(.system(size: 11.5)).foregroundStyle(SK.ink3)
        case .installed:
            SKStatus(text: settings.selectedID == LocalModelProvider.id(for: model) ? "In use" : "Installed")
            Button(settings.stats[model.id] == nil ? "Measure" : "Measure again") { settings.measure(model) }
                .buttonStyle(.skOutline).disabled(settings.measuring != nil)
                .help("Loads the model and asks it one short question, to show its real memory and speed on this Mac.")
                .accessibilityIdentifier("measure-\(model.id)")
            SKMore { Button("Delete", role: .destructive) { downloader.delete(model) }.accessibilityIdentifier("delete-\(model.id)") }
        case .failed(let message):
            Text(message).font(.system(size: 11.5)).foregroundStyle(SK.risk).lineLimit(2)
            Button("Retry") { downloader.download(model) }.buttonStyle(.skDark)
        }
    }
}

private struct CloudItem: View {
    let service: CloudService
    let settings: ProviderSettings

    var body: some View {
        let state = settings.state(service)
        VStack(alignment: .leading, spacing: 0) {
            SKItem(tile: tile, name: service.displayName,
                   description: state.message ?? (state.hasKey ? "Key saved in your Keychain." : service == .bedrock
                       ? "Paste a Bedrock API key. A short-term key works only in its own region and for 12 hours."
                       : "Paste your API key to use it."),
                   meta: state.hasKey ? state.model.map { state.typed ? $0 + "  •  typed by you" : $0 } : nil) {
                if state.hasKey && typing {
                    TextField("Model id", text: Binding(get: { state.modelDraft }, set: { settings.setModelDraft($0, for: service) }))
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onSubmit { use() }
                        .help("Any model id the provider accepts, spelled as in its docs.")
                        .accessibilityIdentifier("settings-model-id-\(service.rawValue)")
                    Button("Use") { use() }.buttonStyle(.skDark)
                        .disabled(state.modelDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("settings-use-model-\(service.rawValue)")
                    Button("Cancel") { typing = false }.buttonStyle(.skOutline)
                } else if state.hasKey {
                    if service == .bedrock { regionPicker }
                    SKPopup(selection: Binding(get: { state.model ?? "" }, set: { settings.setModel($0, for: service) }),
                            options: TypedModel.options(listed: state.models, current: state.model).map { ($0, $0) })
                        .accessibilityIdentifier("settings-model-\(service.rawValue)")
                    SKMore {
                        Button("Type a model id…") { typing = true }
                            .accessibilityIdentifier("settings-type-model-\(service.rawValue)")
                        Button(state.loading ? "Loading…" : "Refresh models") { settings.loadModels(service) }.disabled(state.loading)
                        Button("Remove key", role: .destructive) { settings.removeKey(service) }
                            .accessibilityIdentifier("settings-remove-\(service.rawValue)")
                    }
                } else {
                    if service == .bedrock { regionPicker }
                    SecureField("API key", text: Binding(get: { state.keyDraft }, set: { settings.setDraft($0, for: service) }))
                        .textFieldStyle(.roundedBorder).frame(width: 180)
                        .onSubmit { settings.saveKey(service) }
                        .accessibilityIdentifier("settings-key-\(service.rawValue)")
                    Button("Save") { settings.saveKey(service) }.buttonStyle(.skDark)
                        .disabled(state.keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    SKMore { Link("Get a key", destination: service.keyPage) }
                }
            }
        }
    }

    @State private var typing = false

    private var regionPicker: some View {
        SKPopup(selection: Binding(get: { settings.bedrockRegion }, set: { settings.setBedrockRegion($0) }),
                options: Bedrock.regions.map { ($0, $0) })
            .help("The AWS region your key and models are in.")
            .accessibilityIdentifier("settings-bedrock-region")
    }

    private func use() {
        settings.useTypedModel(service)
        if settings.state(service).modelDraft.isEmpty { typing = false }
    }

    private var tile: SKTileKind {
        switch service {
        case .anthropic: .logo("claude")
        case .openAI: .logo("openai")
        case .gemini: .logo("gemini")
        case .openRouter: .symbol("arrow.triangle.branch")
        case .fireworks: .symbol("flame")
        case .bedrock: .symbol("cloud")
        }
    }
}


/// MCP servers from mcp.json (slice 7.5). A tool is offered only once approved here, and again after any change to
/// what it says it does: a changed description is how a server could slip new instructions in.
private struct ToolServersCard: View {
    let app: AppDelegate
    @State private var loading = false
    @State private var version = 0

    var body: some View {
        let hub = app.toolServers
        let servers = Set(hub.listed.map(\.server)).union(hub.problems.keys).sorted()
        SKCard(title: "Tool servers") {
            SKLine(label: "MCP servers", sub: servers.isEmpty ? "None. Add them to mcp.json." : "\(servers.count) \(servers.count == 1 ? "server" : "servers")",
                   info: "Programs that give Chirkut extra tools, which you add yourself in mcp.json in Chirkut's Application Support folder. A tool is offered only after you approve it here, and again whenever its description changes. Chirkut asks before every use, and treats what a server returns as data, never instructions.") {
                Button("Open mcp.json") { openConfig() }.buttonStyle(.skOutline).accessibilityIdentifier("settings-mcp-open")
                Button(loading ? "Loading…" : "Reload") { reload() }.buttonStyle(.skOutline).disabled(loading)
                    .accessibilityIdentifier("settings-mcp-reload")
            }
            ForEach(servers, id: \.self) { server in
                let tools = hub.listed.filter { $0.server == server }
                let waiting = hub.waiting.filter { $0.server == server }
                SKLine(label: server, sub: hub.problems[server] ?? (waiting.isEmpty ? "\(tools.count) tools approved"
                    : waiting.map { "\($0.name) (\(hub.pins.state(of: $0) == .changed ? "changed" : "new"))" }.joined(separator: ", "))) {
                    if !waiting.isEmpty {
                        Button("Approve \(waiting.count)") { app.approveToolServer(server); version += 1 }.buttonStyle(.skDark)
                            .accessibilityIdentifier("settings-mcp-approve-\(server)")
                    }
                }
            }
        }
        .id(version)
    }

    private func openConfig() {
        let file = MCPServerConfig.file
        if !FileManager.default.fileExists(atPath: file.path) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(#"{"servers": {}}"#.utf8).write(to: file)
        }
        NSWorkspace.shared.open(file)
    }

    private func reload() {
        loading = true
        Task { await app.reloadToolServers(); loading = false; version += 1 }
    }
}
