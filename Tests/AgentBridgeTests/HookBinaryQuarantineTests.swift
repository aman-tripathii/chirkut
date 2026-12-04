import Foundation
import Testing
@testable import AgentBridge

@Suite("Hook binary quarantine")
struct HookBinaryQuarantineTests {
    @Test("The installed helper loses the quarantine flag a downloaded app gives it")
    func dropsQuarantine() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chirkut-q-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appendingPathComponent("chirkut-hook")
        try Data("#!/bin/sh\n".utf8).write(to: source)
        let value = "0083;00000000;Safari;"
        #expect(setxattr(source.path, HookInstaller.quarantineAttribute, value, value.utf8.count, 0, 0) == 0)
        let destination = folder.appendingPathComponent("bin/chirkut-hook")
        try HookInstaller.installBinary(from: source, to: destination)
        #expect(getxattr(destination.path, HookInstaller.quarantineAttribute, nil, 0, 0, 0) < 0)
        #expect(FileManager.default.isExecutableFile(atPath: destination.path))
    }
}
