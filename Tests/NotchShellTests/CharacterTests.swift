import Foundation
import Testing
@testable import NotchShell

@Suite("The character")
@MainActor
struct CharacterTests {
    @Test("Each state has its own face; only working changes with time")
    func looks() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let states: [IslandItem.Status] = [.needsYou, .done, .failed, .idle]
        #expect(states.map { CharacterFace.look($0, at: start) } == [.wide, .happy, .shocked, .closed])
        for state in states { #expect(CharacterFace.look(state, at: start) == CharacterFace.look(state, at: start + 4)) }
        #expect(CharacterFace.look(.working, at: start) != CharacterFace.look(.working, at: start + 1.6))
    }

    @Test("Every pose has its artwork in the repository")
    func artwork() {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../design/character")
        for pose in CharacterPose.allCases {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(pose.rawValue).jpg").path), "\(pose)")
        }
    }
}
