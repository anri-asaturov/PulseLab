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

    /// Whether the app has been used on this Mac.
    public var isAvailable: Bool {
        FileManager.default.fileExists(atPath: hooksFile.deletingLastPathComponent().path)
    }

    private static func folder(_ variable: String, default name: String) -> URL {
        ProcessInfo.processInfo.environment[variable].map { URL(filePath: $0) }
            ?? URL.homeDirectory.appending(path: name)
    }
}
