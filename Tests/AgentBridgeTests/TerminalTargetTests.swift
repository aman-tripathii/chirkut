import Foundation
import Testing
@testable import AgentBridge

@Suite("TerminalTarget")
struct TerminalTargetTests {
    static let resolutions: [([String], String?, String?, TerminalTarget)] = [
        (["chirkut-hook", "sh", "claude", "-zsh", "login", "Terminal"], "/dev/ttys003", "com.apple.Terminal",
         .terminal(tty: "/dev/ttys003")),
        (["chirkut-hook", "sh", "claude", "zsh", "iTerm2"], "/dev/ttys007", "com.googlecode.iterm2",
         .iTerm(tty: "/dev/ttys007")),
        (["chirkut-hook", "sh", "claude", "zsh", "tmux: server"], "/dev/ttys009", nil,
         .tmux(tty: "/dev/ttys009", hostBundleID: nil)),
        (["chirkut-hook", "sh", "claude", "Code Helper", "Code"], "/dev/ttys004", "com.microsoft.VSCode",
         .appOnly(bundleID: "com.microsoft.VSCode")),
        (["chirkut-hook", "sh", "claude"], nil, nil, .unknown),
    ]

    @Test("Resolves Terminal, iTerm and tmux by tty; other apps are app-only", arguments: resolutions)
    func resolve(_ testCase: ([String], String?, String?, TerminalTarget)) {
        #expect(TerminalTarget.resolve(chainNames: testCase.0, tty: testCase.1, hostBundleID: testCase.2) == testCase.3)
    }

    @Test("Only Terminal, iTerm and tmux accept replies")
    func replies() {
        #expect(TerminalTarget.terminal(tty: "x").acceptsReplies)
        #expect(TerminalTarget.tmux(tty: "x", hostBundleID: nil).acceptsReplies)
        #expect(!TerminalTarget.appOnly(bundleID: "com.microsoft.VSCode").acceptsReplies)
        #expect(!TerminalTarget.unknown.acceptsReplies)
    }

    @Test("Replies become one line: a newline would send early")
    func singleLine() {
        #expect(TerminalScripts.singleLine("fix the tests\n\n  then  commit \r\n") == "fix the tests then  commit")
    }

    @Test("Reply scripts target the tty and escape quotes and backslashes")
    func replyScript() throws {
        let script = try #require(TerminalScripts.replyScript(.terminal(tty: "/dev/ttys003"), text: #"say "hi" \ bye"#))
        #expect(script.contains(#"if tty of t is "/dev/ttys003" then"#))
        #expect(script.contains(#"do script "say \"hi\" \\ bye" in t"#))
        let iTerm = try #require(TerminalScripts.replyScript(.iTerm(tty: "/dev/ttys007"), text: "go"))
        #expect(iTerm.contains(#"tell s to write text "go""#))
        #expect(TerminalScripts.replyScript(.appOnly(bundleID: "x"), text: "go") == nil)
    }

    @Test("Focus scripts select the matching tab and bring the window forward")
    func focusScript() throws {
        let script = try #require(TerminalScripts.focusScript(.terminal(tty: "/dev/ttys003")))
        #expect(script.contains("set selected of t to true"))
        #expect(script.contains("set index of w to 1"))
        #expect(TerminalScripts.focusScript(.tmux(tty: "x", hostBundleID: nil)) == nil)
    }
}
