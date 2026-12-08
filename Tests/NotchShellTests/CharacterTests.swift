import Foundation
import Testing
@testable import NotchShell

@Suite("The character")
@MainActor
struct CharacterTests {
    @Test("Every pose has its artwork in the repository")
    func artwork() {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../design/character")
        for pose in CharacterPose.allCases {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(pose.rawValue).jpg").path), "\(pose)")
        }
    }
}
