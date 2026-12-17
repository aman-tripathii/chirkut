import Foundation
import Testing
@testable import Assistant

/// The QuickJS-ng build scripts/fetch-quickjs.sh puts in .build.
let quickJSForTests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent(".build/quickjs/v0.18.0/qjs-wasi.wasm")

/// Needs .build/quickjs (scripts/fetch-quickjs.sh, which scripts/package.sh also runs). Skipped without it.
@Suite("JavaScript sandbox: exact compute, nothing else", .serialized,
       .enabled(if: FileManager.default.fileExists(atPath: quickJSForTests.path)))
@MainActor
struct JavaScriptToolTests {
    nonisolated static let wasm = quickJSForTests

    func run(_ code: String) async throws -> String {
        try await RunJavaScriptTool(wasm: Self.wasm).run(["code": code])
    }

    @Test("Exact arithmetic and data reshaping come back from console.log")
    func compute() async throws {
        let started = Date()
        #expect(try await run("console.log(1250 + 3400)") == "4650")
        _ = started
        // The engine is parsed once and reused: a second run is quick.
        let again = Date()
        #expect(try await run("console.log(2 + 2)") == "4")
        #expect(Date().timeIntervalSince(again) < 1.0, "a cached run took \(Date().timeIntervalSince(again)) s")
        #expect(try await run("console.log((4500 * 18 / 100).toFixed(2))") == "810.00")
        let grouped = try await run("""
            const rows = [["meera", 1250], ["kabir", 3400], ["meera", 100]];
            const totals = {}; for (const [who, n] of rows) totals[who] = (totals[who] || 0) + n;
            console.log(JSON.stringify(totals));
            """)
        #expect(grouped == #"{"meera":1350,"kabir":3400}"#)
    }

    @Test("An endless loop is stopped by the time limit")
    func endless() async {
        let started = Date()
        await #expect(throws: (any Error).self) { _ = try await run("while (true) {}") }
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test("No file can be read, and there is no network")
    func noAccess() async throws {
        let file = try await run("""
            let text = null; try { text = std.loadFile('/etc/hosts'); } catch (e) {}
            console.log(text === null ? 'no file' : 'READ: ' + text.slice(0, 20));
            """)
        #expect(file == "no file")
        let net = try await run("console.log(typeof fetch === 'undefined' ? 'no fetch' : 'fetch exists')")
        #expect(net == "no fetch")
    }

    @Test("Running out of memory fails the program, not Chirkut")
    func memory() async throws {
        // 200 MB in one go, past the 64 MB limit: refused at once (a slow loop of small ones meets the time limit first).
        let text = try await run("const big = new ArrayBuffer(200 * 1024 * 1024); console.log(big.byteLength)")
        #expect(text.hasPrefix("The program failed"), "\(text)")
        #expect(!text.contains("209715200"))
    }

    @Test("A syntax error is reported back")
    func syntax() async throws {
        let text = try await run("console.log(")
        #expect(text.hasPrefix("The program failed"))
        #expect(text.contains("SyntaxError"))
    }

    @Test("It never asks: it can change nothing outside itself")
    func noGate() {
        #expect(RunJavaScriptTool(wasm: Self.wasm).spec.effect == .read)
        #expect(RunJavaScriptTool(wasm: nil).precheck(["code": "1"]) != nil)
    }
}
