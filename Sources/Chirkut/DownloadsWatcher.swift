import Foundation
import NotchShell

/// Shows browser downloads on the resting island (the download image): "Downloading" while a
/// partial file sits in ~/Downloads, then "Downloaded" with the file's name. Off until turned on
/// in Settings › Appearance, because watching the folder makes macOS ask for Downloads access.
@MainActor
final class DownloadsWatcher {
    /// Chrome, Brave, Edge and Arc (.crdownload), Safari (.download), Firefox (.part).
    static let partialExtensions: Set<String> = ["crdownload", "download", "part", "partial"]

    private let notch: NotchController
    private var source: DispatchSourceFileSystemObject?
    private var partial: Set<String> = []

    init(notch: NotchController) { self.notch = notch }

    var isRunning: Bool { source != nil }

    func start() {
        guard source == nil else { return }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.rescan(folder) } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        partial = Self.partials(in: folder)
    }

    func stop() {
        source?.cancel()
        source = nil
        partial = []
    }

    private func rescan(_ folder: URL) {
        let now = Self.partials(in: folder)
        defer { partial = now }
        if !now.isEmpty {
            notch.showActivity(IslandActivity(id: "download", leadingSymbol: "arrow.down.circle.fill",
                                              leadingText: "Downloading",
                                              trailingText: now.count > 1 ? "\(now.count) files" : Self.short(Self.finalName(now.first!)),
                                              trailingSymbol: nil, tint: .blue), for: .seconds(600))
        } else if !partial.isEmpty {
            let name = partial.count == 1 ? Self.short(Self.finalName(partial.first!)) : "\(partial.count) files"
            notch.showActivity(IslandActivity(id: "downloaded", leadingSymbol: "checkmark.circle.fill", leadingText: "Downloaded",
                                              trailingText: name, tint: .green), for: .seconds(4))
        }
    }

    static func partials(in folder: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) })
    }

    /// "report.pdf.crdownload" → "report.pdf"; Chrome's "Unconfirmed 1234.crdownload" stays as is.
    static func finalName(_ partial: String) -> String { (partial as NSString).deletingPathExtension }

    static func short(_ name: String) -> String { name.count > 22 ? String(name.prefix(20)) + "…" : name }
}
