import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// What the shelf does with files, away from the main thread. Nothing here overwrites a file: a taken name gets a number.
enum FileWork {
    /// "Report.pdf", then "Report 2.pdf".
    static func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        for number in 1... {
            let url = folder.appendingPathComponent((number == 1 ? base : "\(base) \(number)") + (ext.isEmpty ? "" : "." + ext))
            if !FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return folder.appendingPathComponent(name)
    }

    // MARK: Reading

    static let readLimit = 20_000

    /// A file's words: text, PDF, Word and RTF files, the words in a picture, or a folder's list.
    static func text(of url: URL) async throws -> String {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey])
        if values.isDirectory == true, values.isPackage != true {
            let names = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }.sorted()
            return names.isEmpty ? "An empty folder." : "A folder with \(names.count) items:\n" + names.prefix(200).joined(separator: "\n")
        }
        let type = values.contentType ?? .data
        if type.conforms(to: .pdf) { return try await pdf(url) }
        if type.conforms(to: .image) { return try await picture(url) }
        if type.conforms(to: .rtf) || type.conforms(to: .rtfd) || ["docx", "doc", "odt"].contains(url.pathExtension.lowercased()) {
            return cut(try NSAttributedString(url: url, options: [:], documentAttributes: nil).string)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: readLimit * 4) ?? Data()
        // A file without a known type is text when it has no zero bytes.
        guard type.conforms(to: .text) || !data.contains(0) else { throw ToolFailure("\(url.lastPathComponent) is a \(type.localizedDescription ?? "file") and cannot be read as text.") }
        return data.isEmpty ? "The file is empty." : cut(String(decoding: data, as: UTF8.self))
    }

    private static func cut(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "The file has no text." }
        return text.count > readLimit ? text.prefix(readLimit) + "\n(The file goes on; this is its start.)" : text
    }

    private static func pdf(_ url: URL) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw ToolFailure("\(url.lastPathComponent) could not be opened as a PDF.") }
        guard !document.isLocked else { throw ToolFailure("\(url.lastPathComponent) is locked with a password.") }
        var text = ""
        for index in 0..<document.pageCount where text.count <= readLimit { text += (document.page(at: index)?.string ?? "") + "\n" }
        if text.contains(where: \.isLetter) { return cut(text) }
        // A scan: read the first pages as pictures.
        let pages = min(document.pageCount, 5)
        text = ""
        for index in 0..<pages {
            guard let page = document.page(at: index) else { continue }
            let size = page.bounds(for: .mediaBox).size, scale = 1800 / max(size.width, size.height, 1)
            var frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            if let image = page.thumbnail(of: frame.size, for: .mediaBox).cgImage(forProposedRect: &frame, context: nil, hints: nil) { text += try await words(in: image) + "\n" }
        }
        return cut(text) + (document.pageCount > pages ? "\n(A scan of \(document.pageCount) pages; only the first \(pages) were read.)" : "")
    }

    private static func picture(_ url: URL) async throws -> String {
        guard let image = image(url, longest: 3000) else { throw ToolFailure("\(url.lastPathComponent) could not be opened as a picture.") }
        let words = try await words(in: image)
        return words.isEmpty ? "A picture without words in it." : "Words in the picture:\n" + cut(words)
    }

    private static func words(in image: CGImage) async throws -> String {
        do {
            return try await ScreenText.recognize(image, in: CGRect(x: 0, y: 0, width: 1, height: 1), accurate: true).map(\.text).joined(separator: "\n")
        } catch {
            // macOS can refuse without a reason (seen on a virtual Mac, 2026-12-30).
            throw ToolFailure("macOS could not read the words in this picture.")
        }
    }

    /// Turned the right way up, and no longer than `longest` on its long side.
    private static func image(_ url: URL, longest: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = size[kCGImagePropertyPixelWidth] as? Int, let height = size[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: min(longest ?? .max, max(width, height))] as [CFString: Any]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: Changing

    static let formats: [String: UTType] = ["jpeg": .jpeg, "jpg": .jpeg, "png": .png, "heic": .heic]

    /// A copy of a picture in another format, smaller when `longest` says so.
    static func convert(_ url: URL, to format: String, longest: Int?, in folder: URL) throws -> URL {
        guard let type = formats[format.lowercased()] else { throw ToolFailure("Pictures can become JPEG, PNG or HEIC.") }
        guard let image = image(url, longest: longest) else { throw ToolFailure("\(url.lastPathComponent) is not a picture.") }
        let target = free(url.deletingPathExtension().lastPathComponent + "." + (type == .jpeg ? "jpg" : type == .png ? "png" : "heic"), in: folder)
        guard let out = CGImageDestinationCreateWithURL(target as CFURL, type.identifier as CFString, 1, nil) else { throw ToolFailure("Could not write \(target.lastPathComponent).") }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw ToolFailure("Could not write \(target.lastPathComponent).") }
        return target
    }

    /// One zip with everything in it, without the "__MACOSX" extras that Finder adds and other systems show as litter.
    static func zip(_ files: [URL], named name: String, in folder: URL) async throws -> URL {
        let target = free(name, in: folder)
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        // Copies, which on APFS take no room and no time.
        for file in files { try FileManager.default.copyItem(at: file, to: free(file.lastPathComponent, in: staging)) }
        let process = Process(), problem = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", "--noextattr", staging.path, target.path]
        process.standardError = problem
        let status: Int32 = try await withTaskCancellationHandler {
            try await Task.detached {
                try process.run()
                _ = problem.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return process.terminationStatus
            }.value
        } onCancel: { if process.isRunning { process.terminate() } }
        guard status == 0, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: target)
            throw ToolFailure("Could not make the zip.")
        }
        return target
    }

    /// The folder someone means by "Downloads", "Documents/Invoices" or "~/Work". Only inside the home folder or on
    /// another disk, and never a hidden or a Library folder.
    static func folder(_ text: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        var name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw ToolFailure("Say which folder.") }
        if name.lowercased().hasSuffix(" folder") { name = String(name.dropLast(7)) }
        if name == "~" || name.lowercased() == "home" { return home }
        let url = (name.hasPrefix("/") ? URL(fileURLWithPath: name) : home.appendingPathComponent(name.hasPrefix("~/") ? String(name.dropFirst(2)) : name)).standardizedFileURL.resolvingSymlinksInPath()
        let base = home.standardizedFileURL.resolvingSymlinksInPath().path
        let inside = url.path.hasPrefix(base + "/") ? String(url.path.dropFirst(base.count + 1)) : url.path.hasPrefix("/Volumes/") ? String(url.path.dropFirst(9)) : nil
        guard let inside, !inside.split(separator: "/").contains(where: { $0.hasPrefix(".") }), inside.split(separator: "/").first?.lowercased() != "library" else {
            throw ToolFailure("Files can only be moved to a folder of the user's own.")
        }
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue { throw ToolFailure("\(url.lastPathComponent) is a file, not a folder.") }
        return url
    }
}
