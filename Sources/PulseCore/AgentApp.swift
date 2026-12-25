import Foundation

/// The apps whose sessions PulseLab can show.
public enum AgentApp: String, CaseIterable, Decodable, Identifiable, Sendable {
    case claude, codex, antigravity

    public var id: Self { self }

    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }

    /// The file with the user's own hooks. Both the desktop apps and the command line tools read it.
    public var hooksFile: URL {
        switch self {
        case .claude: Self.folder("CLAUDE_CONFIG_DIR", default: ".claude").appending(path: "settings.json")
        case .codex: Self.folder("CODEX_HOME", default: ".codex").appending(path: "hooks.json")
        case .antigravity: URL.homeDirectory.appending(path: ".gemini/config/hooks.json")
        }
    }

    /// The desktop app, if it can show a session by its ID, and the link that does that. It's only for
    /// sessions that run in that app: Claude would take over one that runs in a terminal.
    public func link(to session: String) -> (bundleID: String, url: URL)? {
        // Anything else isn't a session's ID.
        guard session.wholeMatch(of: /[0-9A-Za-z-]+/) != nil else { return nil }
        return switch self {
        case .claude: URL(string: "claude://resume?session=\(session)").map { ("com.anthropic.claudefordesktop", $0) }
        case .codex: URL(string: "codex://threads/\(session)").map { ("com.openai.codex", $0) }
        case .antigravity: nil
        }
    }

    /// Whether the app has been used on this Mac.
    public var isAvailable: Bool {
        FileManager.default.fileExists(atPath: hooksFile.deletingLastPathComponent().path)
    }

    private static func folder(_ variable: String, default name: String) -> URL {
        ProcessInfo.processInfo.environment[variable].map { URL(filePath: $0) }
            ?? URL.homeDirectory.appending(path: name)
    }
}
