import Foundation

/// What a hook tells PulseLab. `AgentHooks` leaves out everything else, such as prompts and commands.
public struct HookEvent: Decodable, Sendable {
    public var app: AgentApp
    public var event: String
    public var session: String
    /// The subagent the event comes from, or nil for the session itself.
    public var agent: String?
    /// The process that runs the session.
    public var pid: Int32

    /// Claude Code: the kinds of tasks that still run when a turn ends.
    public var background: [String]?
    /// Codex and Antigravity: the tool.
    public var tool: String?
    /// Codex: how a request to the model went.
    public var status: String?
    /// Codex: whether the session is kept. The ones that aren't are temporary chats, and Codex's own
    /// helpers, such as the one that suggests the next prompt.
    public var saved: Bool?
    /// Antigravity: this use of the tool, and how many milliseconds a command may take before it goes
    /// on in the background.
    public var call: String?
    public var limit: Double?
    /// Antigravity: why a turn ended, and whether nothing is left running in the background.
    public var reason: String?
    public var idle: Bool?
}

/// What an event means for its session.
enum SessionChange: Equatable {
    /// A new turn starts.
    case prompted
    /// The model continues, so whatever this agent asked has been answered.
    case resumed
    /// There is a question, unless an answer or anything else arrives within `delay`. An `open` one
    /// doesn't stop the agent, and stays until the user writes something.
    case asked(agent: String, call: String? = nil, delay: TimeInterval = 0, isOpen: Bool = false)
    /// A tool finished that may have needed an answer.
    case answered(call: String)
    /// The turn ended, unless it resumes within `delay`.
    case finished(delay: TimeInterval = 0)
    /// The turn failed, unless it resumes within `delay`.
    case failed(delay: TimeInterval = 0)
    case ended

    static let main = "main"
    /// Claude Code's reminders don't always say which agent is asking.
    static let unknown = "unknown"
}

extension HookEvent {
    var change: SessionChange? {
        switch app {
        case .claude: claudeChange
        case .codex: codexChange
        case .antigravity: antigravityChange
        }
    }

    private var claudeChange: SessionChange? {
        switch event {
        case "UserPromptSubmit": .prompted
        // Only installed for the tools that ask a question.
        case "PreToolUse": .asked(agent: agent ?? SessionChange.main)
        // Only installed for questions that have gone unanswered for a few seconds.
        case "Notification": .asked(agent: agent ?? SessionChange.unknown)
        case "PostToolBatch": .resumed
        // Subagents and workflows wake the session when they finish. A shell command may be a server
        // that never does, so it doesn't count as work.
        case "Stop": background?.contains { ["subagent", "workflow"].contains($0) } == true ? .resumed : .finished()
        case "StopFailure": .failed()
        case "Interrupt", "SessionEnd": .ended
        default: nil
        }
    }

    private var codexChange: SessionChange? {
        guard saved != false else { return nil }
        return switch event {
        case "UserPromptSubmit": .prompted
        // Only installed for the tools that ask a question. The ChatGPT app has one that doesn't wait
        // for the answer, which then arrives as a prompt.
        case "PreToolUse": .asked(agent: agent ?? SessionChange.main, isOpen: tool == "request_user_input_async")
        case "PermissionRequest": .asked(agent: agent ?? SessionChange.main)
        case "PreModelRequest": .resumed
        // Codex tries a few times, with short breaks, and doesn't say when it gives up.
        case "PostModelRequest": status == "failed" ? .failed(delay: 5) : nil
        case "Stop": .finished()
        case "Interrupt", "SessionEnd": .ended
        default: nil
        }
    }

    private var antigravityChange: SessionChange? {
        switch event {
        case "PreInvocation": .resumed
        case "PreToolUse": .asked(agent: agent ?? SessionChange.main, call: call, delay: promptDelay)
        case "PostToolUse": call.map { .answered(call: $0) }
        case "Stop":
            switch reason {
            case "ERROR": .failed()
            case "USER_CANCELED": .ended
            // It ends its turn to wait for a slow command, and resumes when that finishes. But the
            // command may also be a server that keeps running.
            default: .finished(delay: idle == false ? 60 : 0)
            }
        default: nil
        }
    }

    /// Antigravity doesn't report permission prompts. But its commands return within a limit that it
    /// sets itself, and file tools return at once, so anything slower is waiting for permission.
    private var promptDelay: TimeInterval {
        switch tool {
        case "ask_question": 0
        case "run_command": (limit ?? 10_000) / 1000 + 2
        default: 3
        }
    }
}
