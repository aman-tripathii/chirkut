import AppKit
import Assistant

/// What was dropped, as files for the shelf.
@MainActor
enum ShelfDrop {
    /// Takes what the drag carries; false when that is nothing. Files are taken before this returns, so a
    /// temporary one cannot go first; promised ones arrive a moment later.
    static func take(_ pasteboard: NSPasteboard, onto shelf: Shelf, failed: @escaping @MainActor () -> Void) -> Bool {
        let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !files.isEmpty { shelf.add(files); return true }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty {
            guard ready(shelf.folder) else { return false }
            for promise in promises {
                promise.receivePromisedFiles(atDestination: shelf.folder, options: [:], operationQueue: .main) { url, error in
                    MainActor.assumeIsolated { if error == nil { shelf.add([url]) } else { failed() } }
                }
            }
            return true
        }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff), let picture = ClipImages.prepare(data), ready(shelf.folder) else { return false }
        let name = "Picture \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted).dateTimeSeparator(.space))).png"
        let url = shelf.folder.appendingPathComponent(name)
        guard (try? picture.png.write(to: url, options: .atomic)) != nil else { return false }
        shelf.add([url])
        return true
    }

    private static func ready(_ folder: URL) -> Bool {
        (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil
    }
}
