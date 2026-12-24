import Foundation

/// Adds and removes the hooks that make an app report its sessions to PulseLab. Their documentation:
/// - https://code.claude.com/docs/en/hooks
/// - https://developers.openai.com/codex/hooks
/// - https://antigravity.google/docs/hooks
public struct AgentHooks: Sendable {
    public struct UnreadableSettings: LocalizedError {
        let file: URL
        public var errorDescription: String? {
            "\(file.path) isn't valid JSON, so PulseLab left it alone."
        }
    }

    public let app: AgentApp
    let file: URL
    let socket: URL

    public init(_ app: AgentApp, file: URL? = nil, socket: URL = HookListener.defaultSocket) {
        self.app = app
        self.file = file ?? app.hooksFile
        self.socket = socket
    }

    // MARK: - The hooks

    /// The events PulseLab needs, and the tools or kinds they are limited to. `HookEvent.change`
    /// gives them meaning.
    var events: [(name: String, matcher: String?)] {
        switch app {
        case .claude: [
            ("UserPromptSubmit", nil),
            ("PreToolUse", "AskUserQuestion|ExitPlanMode"),
            ("Notification", "permission_prompt|elicitation_dialog|elicitation_url_dialog"),
            ("PostToolBatch", nil),
            ("Stop", nil),
            ("StopFailure", nil),
            ("Interrupt", nil),
            ("SessionEnd", nil),
        ]
        case .codex: [
            ("UserPromptSubmit", nil),
            ("PreToolUse", "^request_user_input"),
            ("PermissionRequest", nil),
            ("PreModelRequest", nil),
            ("PostModelRequest", nil),
            ("Stop", nil),
            ("Interrupt", nil),
            ("SessionEnd", nil),
        ]
        case .antigravity: [
            ("PreInvocation", nil),
            ("PreToolUse", Self.promptTools),
            ("PostToolUse", Self.promptTools),
            ("Stop", nil),
        ]
        }
    }

    /// Antigravity's tools that ask something, or that may need permission but otherwise finish
    /// within a known time.
    private static let promptTools = "^(ask_question|run_command|read_file|write_file|edit_file)$"

    /// What is passed on. Everything else, such as prompts and commands, is left out.
    private var fields: String {
        switch app {
        case .claude:
            "{app: \"claude\", event: .hook_event_name, session: .session_id, agent: .agent_id, "
                + "background: [.background_tasks[]?.type], pid: $pid}"
        case .codex:
            // Any change here makes Codex ask the user to approve the hooks again.
            "{app: \"codex\", event: .hook_event_name, session: .session_id, agent: .agent_id, "
                + "tool: .tool_name, status: .status, saved: (.transcript_path != null), pid: $pid}"
        case .antigravity:
            // A subagent is a conversation of its own that belongs to a root conversation.
            "(.rootConversationId // .conversationId) as $root | "
                + "{app: \"antigravity\", event: .hookEventName, session: $root, "
                + "agent: (if .conversationId == $root then null else .conversationId end), "
                + "tool: .toolCall.name, call: .toolCall.id, limit: .toolCall.args.WaitMsBeforeAsync, "
                + "reason: .terminationReason, idle: .fullyIdle, pid: $pid}"
        }
    }

    /// Does nothing when PulseLab isn't running, and never fails, because the apps would show that in
    /// the conversation.
    var command: String {
        // Antigravity expects an answer. This one leaves every decision to Antigravity.
        let answer = app == .antigravity ? "echo '{}'; " : ""
        // The first part does nothing. It says whose hook this is wherever an app shows the command.
        return ": PulseLab session lights; if [ -S \(quotedSocket) ]; then "
            + "/usr/bin/jq -c --argjson pid $PPID '\(fields)' 2>/dev/null"
            + " | /usr/bin/nc -U -w 1 \(quotedSocket) >/dev/null 2>&1; fi; \(answer)exit 0"
    }

    /// The socket's path for use in a shell. Its presence also tells our hooks from others.
    private var quotedSocket: String {
        "'" + socket.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Our hooks for each event, in the app's format.
    private var ours: [String: [[String: Any]]] {
        var result: [String: [[String: Any]]] = [:]
        for event in events {
            var handler: [String: Any] = ["type": "command", "command": command]
            // In the background, so that the app never waits for it. Antigravity can't do that, and Codex
            // warns about it for this event.
            if app != .antigravity, (app, event.name) != (.codex, "SessionEnd") { handler["async"] = true }
            // ChatGPT uses this as the hook's title. Antigravity shows the name of the section instead.
            if app != .antigravity { handler["statusMessage"] = "PulseLab" }
            var group: [String: Any] = ["hooks": [handler]]
            group["matcher"] = event.matcher
            // Antigravity only groups the events that have a matcher.
            result[event.name] = [app == .antigravity && event.matcher == nil ? handler : group]
        }
        return result
    }

    /// Changes whenever the hooks do.
    public var fingerprint: String {
        let data = try? JSONSerialization.data(withJSONObject: ours, options: .sortedKeys)
        return data.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: - Installing

    /// Antigravity gives every set of hooks a name. The other apps have one section for all.
    private var section: String { app == .antigravity ? "pulselab" : "hooks" }

    public var isInstalled: Bool {
        guard let hooks = try? read()[section] as? [String: Any], hooks["enabled"] as? Bool != false else { return false }
        return hooks.values.contains { ($0 as? [[String: Any]] ?? []).contains(where: containsOurs) }
    }

    /// Replaces hooks from an earlier version of PulseLab.
    public func install() throws {
        let current = try read()
        var settings = current
        var hooks = try withoutOurs(settings)
        for (event, groups) in ours { hooks[event] = (hooks[event] as? [Any] ?? []) + groups }
        settings[section] = hooks
        if settings as NSDictionary != current as NSDictionary { try write(settings) }
    }

    public func remove() throws {
        guard isInstalled else { return }
        var settings = try read()
        let hooks = try withoutOurs(settings)
        settings[section] = hooks.isEmpty ? nil : hooks
        try write(settings)
    }

    private func handlers(in group: [String: Any]) -> [[String: Any]] {
        group["hooks"] as? [[String: Any]] ?? []
    }

    private func isOurs(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.contains(quotedSocket) == true
    }

    private func containsOurs(_ group: [String: Any]) -> Bool {
        isOurs(group) || handlers(in: group).contains(where: isOurs)
    }

    /// The hooks section with only other people's hooks, exactly as they were.
    private func withoutOurs(_ settings: [String: Any]) throws -> [String: Any] {
        guard app != .antigravity, let section = settings[section] else { return [:] }
        guard var hooks = section as? [String: Any] else { throw UnreadableSettings(file: file) }
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]], groups.contains(where: containsOurs) else { continue }
            let kept = groups.compactMap { group -> [String: Any]? in
                guard containsOurs(group) else { return group }
                var group = group
                let others = handlers(in: group).filter { !isOurs($0) }
                group["hooks"] = others
                return others.isEmpty ? nil : group
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        return hooks
    }

    private func read() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        let data = try Data(contentsOf: file)
        guard let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UnreadableSettings(file: file)
        }
        return settings
    }

    private func write(_ settings: [String: Any]) throws {
        let data = try JSONSerialization.data(
            withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        // An atomic save replaces the file, which would turn a link into a dotfiles folder into a copy.
        let file = file.resolvingSymlinksInPath()
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (data + Data("\n".utf8)).write(to: file, options: .atomic)
    }
}
