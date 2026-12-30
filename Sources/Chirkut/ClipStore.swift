import AppKit
import Assistant
import NotchShell
import Observation

/// Clipboard history: looks at the clipboard twice a second while it is on, and keeps the copies in files on
/// this Mac that only this user can read. Off until the user turns it on.
@MainActor
@Observable
final class ClipStore {
    enum Access { case off, blocked, on }
    static let keepChoices = [1, 7, 30]
    private static let onKey = "clips.on", daysKey = "clips.days"

    private(set) var history = ClipHistory()
    private(set) var isOn: Bool
    /// macOS lets an app read the clipboard by itself only when the user allows it for that app.
    private(set) var isBlocked = false
    /// The search field's text while it is open; nil when closed.
    var query: String?
    /// The copy just put back, so its row can say so.
    private(set) var copied: UUID?
    var days: Int { didSet { UserDefaults.standard.set(days, forKey: Self.daysKey); tidy() } }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var copiedTask: Task<Void, Never>?
    @ObservationIgnored private var tidiedAt = Date.distantPast

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Chirkut")
    private static let file = folder.appendingPathComponent("Clips.json")
    let images = ClipImages(folder: ClipStore.folder.appendingPathComponent("ClipImages"))

    init() {
        isOn = UserDefaults.standard.bool(forKey: Self.onKey)
        days = UserDefaults.standard.object(forKey: Self.daysKey) as? Int ?? 7
        if Demo.isOn { isOn = true; history = Demo.clips; return }
        if let data = try? Data(contentsOf: Self.file), let clips = try? JSONDecoder().decode([Clip].self, from: data) { history = ClipHistory(clips) }
        tidy()
        if isOn { start() }
    }

    var access: Access { !isOn ? .off : isBlocked ? .blocked : .on }
    var shown: [Clip] { history.search(query ?? "") }

    /// Copies made while it was off are never picked up. What was kept stays until it is cleared or runs out.
    func setOn(_ on: Bool) {
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.onKey)
        if on { start(asking: true) } else { timer?.invalidate(); timer = nil; query = nil }
    }

    func remove(_ id: UUID) { history.remove(id); save() }
    func togglePin(_ id: UUID) { history.togglePin(id); save() }
    func clear() { history = ClipHistory(); save() }

    /// Puts a copy back on the clipboard and on top of the list.
    func copy(_ clip: Clip) {
        // A picture whose file is gone cannot come back.
        guard ClipReader.write(clip, to: .general, images: images) else { return remove(clip.id) }
        seen = NSPasteboard.general.changeCount
        var again = clip
        again.date = Date()
        history.add(again)
        save()
        copied = clip.id
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.copied = nil }
        }
    }

    private func start(asking: Bool = false) {
        seen = NSPasteboard.general.changeCount
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        checkAccess()
        guard asking, NSPasteboard.general.accessBehavior == .default else { return }
        // The first read makes macOS ask, and lists Chirkut in its settings. Off the main thread: it waits for the answer.
        Task.detached { [weak self] in
            _ = NSPasteboard.general.string(forType: .string)
            await self?.checkAccess()
        }
    }

    /// Asking each time would put a system question on every copy, so then nothing is read.
    private func checkAccess() {
        let behavior = NSPasteboard.general.accessBehavior
        let blocked = behavior == .ask || behavior == .alwaysDeny
        if blocked != isBlocked { isBlocked = blocked }
    }

    private func look() {
        checkAccess()
        if Date().timeIntervalSince(tidiedAt) > 3600 { tidy() }
        let board = NSPasteboard.general
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        guard !isBlocked else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let clip = ClipReader.read(board, app: app) {
            history.add(clip)
            save()
        } else if let picture = ClipReader.readImage(board, app: app) {
            keep(picture, app: app, date: Date())
        }
    }

    /// Making the PNG and reading its words take a while, so both happen beside the main thread.
    private func keep(_ picture: Data, app: String?, date: Date) {
        Task { [weak self, images] in
            guard let ready = await Task.detached(priority: .utility, operation: { ClipImages.prepare(picture) }).value,
                  let self, self.isOn, (try? images.keep(ready)) != nil else { return }
            self.history.add(Clip(picture: ready, app: app, date: date))
            self.save()
            guard self.history.clips.contains(where: { $0.image == ready.name && $0.words == nil }) else { return }
            let words = await Task.detached(priority: .utility) { await images.words(in: ready.name) }.value
            self.history.setWords(words, for: ready.name)
            self.save()
        }
    }

    private func tidy() {
        tidiedAt = Date()
        let before = history
        history.expire(days: days, now: Date())
        if history != before { save() }
    }

    private func save() {
        guard !Demo.isOn else { return }
        images.sweep(keeping: history.imageNames)
        guard !history.clips.isEmpty else { try? FileManager.default.removeItem(at: Self.file); return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(history.clips), (try? data.write(to: Self.file, options: .atomic)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
        // Copies are short-lived; a backup would keep them for months.
        var url = Self.file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func appName(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map { FileManager.default.displayName(atPath: $0.path) }
    }
}
