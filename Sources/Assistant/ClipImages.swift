import AppKit
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The pictures of the clipboard history: one PNG each, named after its content, so the same picture copied twice is
/// one file. The history says which files are in use; the rest are swept.
public struct ClipImages: Sendable {
    /// A picture ready to keep.
    public struct Ready: Sendable {
        public let png: Data
        public let name: String
        public let width: Int, height: Int
    }

    /// Bigger pictures are left out.
    static let largest = 25_000_000

    let folder: URL
    public init(folder: URL) { self.folder = folder }

    /// PNG data as it was copied, or made from another format. Slow for a big screenshot: not for the main thread.
    public static func prepare(_ data: Data) -> Ready? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        var png = data
        if CGImageSourceGetType(source) as String? != UTType.png.identifier {
            let made = NSMutableData()
            guard let out = CGImageDestinationCreateWithData(made, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImageFromSource(out, source, 0, nil)
            guard CGImageDestinationFinalize(out) else { return nil }
            png = made as Data
        }
        guard png.count <= largest, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              // Spacers and tracking dots.
              width > 1, height > 1 else { return nil }
        return Ready(png: png, name: SHA256.hash(data: png).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png", width: width, height: height)
    }

    /// Writes the file, readable only by the user, unless it is there already.
    public func keep(_ image: Ready) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var kept = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? kept.setResourceValues(values)
        let file = folder.appendingPathComponent(image.name)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try image.png.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public func data(_ name: String) -> Data? { try? Data(contentsOf: folder.appendingPathComponent(name)) }

    /// A smaller version, without decoding the whole picture.
    public func thumbnail(_ name: String, pixels: Int) -> CGImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: pixels] as [CFString: Any]
        return CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
    }

    /// The words in a picture, read on this Mac, so a search finds it.
    public func words(in name: String) async -> String {
        guard let source = CGImageSourceCreateWithURL(folder.appendingPathComponent(name) as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let lines = try? await ScreenText.recognize(image, in: CGRect(x: 0, y: 0, width: 1, height: 1), accurate: true) else { return "" }
        return String(lines.map(\.text).joined(separator: "\n").prefix(5_000))
    }

    /// Deletes this folder's pictures that no copy uses any more.
    public func sweep(keeping names: Set<String>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".png") && !names.contains(name) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
