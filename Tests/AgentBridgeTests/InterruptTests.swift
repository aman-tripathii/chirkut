import Foundation
import Testing
@testable import AgentBridge

@Suite("Stop a turn")
struct InterruptTests {
    @Test("Only iTerm and tmux can take a lone Escape")
    func targets() {
        #expect(TerminalTarget.iTerm(tty: "/dev/ttys001").acceptsInterrupt)
        #expect(TerminalTarget.tmux(tty: "/dev/ttys001", hostBundleID: nil).acceptsInterrupt)
        #expect(!TerminalTarget.terminal(tty: "/dev/ttys001").acceptsInterrupt, "do script always adds Return")
        #expect(!TerminalTarget.appOnly(bundleID: "com.microsoft.VSCode").acceptsInterrupt)
    }

    @Test("iTerm gets one Escape with no Return, to the matching tty only")
    func script() throws {
        let script = try #require(TerminalScripts.interruptScript(.iTerm(tty: "/dev/ttys004")))
        #expect(script.contains("write text (character id 27) newline no"))
        #expect(script.contains("\"/dev/ttys004\""))
        #expect(TerminalScripts.interruptScript(.terminal(tty: "/dev/ttys004")) == nil)
    }
}
