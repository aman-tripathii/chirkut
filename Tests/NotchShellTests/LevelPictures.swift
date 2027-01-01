import AppKit
import SwiftUI
import Testing
@testable import NotchShell

/// Development: draws the volume and brightness activities off screen, as they sit around a MacBook's
/// cutout. CHIRKUT_LEVEL_PICTURES=<folder> writes one PNG; skipped without it.
@MainActor
@Suite("Level pictures", .enabled(if: ProcessInfo.processInfo.environment["CHIRKUT_LEVEL_PICTURES"] != nil))
struct LevelPictures {
    @Test func draw() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CHIRKUT_LEVEL_PICTURES"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cutout = CGSize(width: 185, height: 32)
        let shown: [IslandActivity] = [.volume(0), .volume(0.2), .volume(0.5), .volume(1), .brightness(0.3), .brightness(0.85), .charging(percent: 64)]
        let sheet = VStack(spacing: 14) {
            ForEach(shown.indices, id: \.self) { index in
                let width = cutout.width + 2 * NotchLayout.compactActivityWing + 2 * NotchLayout.restingShoulder
                ZStack {
                    UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12).fill(.black).padding(.horizontal, NotchLayout.restingShoulder)
                    // The camera housing, lighter here only so the wings can be told from it.
                    UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9).fill(Color(white: 0.09)).frame(width: cutout.width)
                    ActivityRow(activity: shown[index], cutoutWidth: cutout.width)
                        .padding(.horizontal, NotchLayout.restingShoulder + 12)
                }
                .frame(width: width, height: cutout.height)
            }
        }
        .padding(24)
        .background(Color(red: 0.35, green: 0.45, blue: 0.6))
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 3
        let image = try #require(renderer.nsImage)
        let data = try #require(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
        try data.write(to: folder.appendingPathComponent("levels.png"))
    }
}
