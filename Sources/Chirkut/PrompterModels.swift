import Assistant
import Foundation
import Observation

/// The prompter's scripts, kept on this Mac in UserDefaults.
@MainActor
@Observable
final class PrompterStore {
    struct Script: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        var text: String
    }

    private static let key = "prompter.scripts"
    private static let selectedKey = "prompter.selected"

    private(set) var scripts: [Script] = []
    var selectedID: UUID? {
        didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: Self.selectedKey) }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([Script].self, from: data), !stored.isEmpty {
            scripts = stored
        } else {
            scripts = [Script(title: "Welcome to the prompter", text: """
            This is your teleprompter. Put your notes here and read them while you look at the camera.

            Press Start and you get three seconds to get ready. In Scroll mode the text moves at the speed you set. In Voice mode it follows you as you speak, so you can pause, breathe, and carry on.

            Edit or add scripts in Settings, Prompter.
            """)]
        }
        selectedID = UserDefaults.standard.string(forKey: Self.selectedKey).flatMap(UUID.init(uuidString:))
            .flatMap { id in scripts.contains { $0.id == id } ? id : nil } ?? scripts.first?.id
    }

    var selected: Script? { scripts.first { $0.id == selectedID } ?? scripts.first }

    @discardableResult
    func add() -> UUID {
        let script = Script(title: "Untitled script", text: "")
        scripts.append(script)
        selectedID = script.id
        save()
        return script.id
    }

    func update(_ id: UUID, title: String? = nil, text: String? = nil) {
        guard let index = scripts.firstIndex(where: { $0.id == id }) else { return }
        if let title { scripts[index].title = title }
        if let text { scripts[index].text = text }
        save()
    }

    func remove(_ id: UUID) {
        scripts.removeAll { $0.id == id }
        if scripts.isEmpty { scripts = [Script(title: "Untitled script", text: "")] }
        if selectedID == id { selectedID = scripts.first?.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(scripts) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// One reading of a script: the countdown, then the text moving at a set speed (Scroll) or
/// following the reader's voice (Voice, on-device speech recognition), with pause and restart.
@MainActor
@Observable
final class PrompterSession {
    enum Mode: String { case scroll, voice }
    enum Phase: Equatable { case idle, countdown(Int), running, paused, finished }

    /// Average reading pace at 1.0×, in words per second (about 140 words a minute).
    static let wordsPerSecond = 2.3
    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    static let sizes = 3

    var mode: Mode = .scroll {
        didSet { if mode != oldValue, phase == .running || phase == .paused { stop() } }
    }
    private(set) var speedIndex = 2
    private(set) var size = 0
    private(set) var phase: Phase = .idle
    /// The word the reader is at, fractional while scrolling.
    private(set) var position: Double = 0
    private(set) var totalWords = 0
    var locked = false { didSet { reportHold() } }
    private(set) var error: String?

    /// Called with whether the island must stay open (counting down, running, or locked).
    @ObservationIgnored var onHold: ((Bool) -> Void)?
    @ObservationIgnored private var anchor: (date: Date, position: Double)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var words: [String] = []
    @ObservationIgnored private let voice = VoiceInput()

    var speed: Double { Self.speeds[speedIndex] }

    func position(at now: Date) -> Double {
        guard phase == .running, mode == .scroll, let anchor else { return position }
        return min(Double(totalWords), anchor.position + now.timeIntervalSince(anchor.date) * Self.wordsPerSecond * speed)
    }

    func changeSpeed(by step: Int) {
        let now = Date()
        position = position(at: now)
        speedIndex = min(max(speedIndex + step, 0), Self.speeds.count - 1)
        if anchor != nil { anchor = (now, position) }
    }

    func changeSize(by step: Int) { size = min(max(size + step, 0), Self.sizes - 1) }

    /// Start, pause or resume.
    func toggle(script: String) {
        switch phase {
        case .idle, .finished: begin(script: script, from: 0)
        case .paused: begin(script: script, from: position, countdown: false)
        case .running: pause()
        case .countdown: stop()
        }
    }

    /// Back to the first word; keeps running if it was.
    func restart(script: String) {
        let wasRunning = phase == .running
        stop()
        position = 0
        if wasRunning { begin(script: script, from: 0, countdown: false) }
    }

    func stop() {
        task?.cancel()
        task = nil
        anchor = nil
        if voice.isListening { Task { await voice.cancel() } }
        phase = position > 0 && position < Double(totalWords) ? .paused : .idle
        reportHold()
    }

    private func pause() {
        position = position(at: Date())
        stop()
        phase = .paused
        reportHold()
    }

    private func begin(script: String, from start: Double, countdown: Bool = true) {
        task?.cancel()
        error = nil
        words = PrompterText.normalize(script)
        totalWords = words.count
        guard totalWords > 0 else { error = "This script is empty. Add text in Settings, Prompter."; return }
        position = start
        task = Task { [weak self] in
            guard let self else { return }
            if countdown {
                for n in stride(from: 3, through: 1, by: -1) {
                    self.phase = .countdown(n)
                    self.reportHold()
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
            }
            self.phase = .running
            self.reportHold()
            if self.mode == .voice {
                await self.listen()
            } else {
                self.anchor = (Date(), self.position)
            }
            // Watch for the end.
            while !Task.isCancelled, self.phase == .running {
                if self.position(at: Date()) >= Double(self.totalWords) {
                    self.finish()
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func listen() async {
        voice.maxDuration = .seconds(60 * 60)
        do {
            try await voice.start { [weak self] heard in
                guard let self, self.phase == .running else { return }
                if let next = PrompterText.follow(spoken: heard, script: self.words, from: Int(self.position)),
                   Double(next) > self.position {
                    self.position = Double(next)
                }
            }
        } catch {
            self.error = error.localizedDescription
            phase = .paused
            reportHold()
        }
    }

    private func finish() {
        position = Double(totalWords)
        anchor = nil
        if voice.isListening { Task { await voice.cancel() } }
        phase = .finished
        reportHold()
    }

    private func reportHold() {
        let busy: Bool
        switch phase {
        case .countdown, .running: busy = true
        case .idle, .paused, .finished: busy = false
        }
        onHold?(busy || locked)
    }
}
