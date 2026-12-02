import Foundation
import Testing
@testable import AgentBridge

@Suite("New session")
struct NewSessionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("Claude in a named worktree with a quoted prompt")
    func claude() {
        let command = NewSession(agent: .claude, folder: "/Users/me/My Repo", worktree: true,
                                 prompt: "Fix the login bug, it's urgent").command(now: now)
        #expect(command == #"cd '/Users/me/My Repo' && claude --worktree 'fix-the-login-bug' 'Fix the login bug, it'\''s urgent'"#)
    }

    @Test("Codex uses --cd and its own --worktree")
    func codex() {
        #expect(NewSession(agent: .codex, folder: "/x/app", worktree: true, prompt: "").command(now: now)
                == "codex --cd '/x/app' --worktree")
        #expect(NewSession(agent: .codex, folder: "/x/app", worktree: false, prompt: "add tests").command(now: now)
                == "codex --cd '/x/app' 'add tests'")
    }

    @Test("No prompt: a worktree is still named; dashes and newlines cannot become flags")
    func edges() {
        let bare = NewSession(agent: .claude, folder: "/x", worktree: true, prompt: "").command(now: now)
        #expect(bare.hasPrefix("cd '/x' && claude --worktree 'chirkut-"))
        let dashed = NewSession(agent: .claude, folder: "/x", worktree: false, prompt: "--dangerously-skip-permissions\nrm").command(now: now)
        #expect(dashed == "cd '/x' && claude 'dangerously-skip-permissions rm'")
    }

    @Test("The terminal script types the command into a new window")
    func scripts() {
        #expect(TerminalScripts.newWindowScript(iTerm: true, command: "codex").contains("create window with default profile"))
        #expect(TerminalScripts.newWindowScript(iTerm: false, command: "codex").contains("do script \"codex\""))
    }
}
