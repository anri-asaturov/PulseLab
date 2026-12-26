import Foundation
import Testing
@testable import PulseCore

private func event(_ name: String, _ session: String = "a", agent: String? = nil, background: [String] = []) -> HookEvent {
    HookEvent(app: .claude, event: name, session: session, agent: agent, pid: 1, background: background)
}

private func codex(
    _ name: String, agent: String? = nil, tool: String? = nil, status: String? = nil, saved: Bool = true
) -> HookEvent {
    HookEvent(app: .codex, event: name, session: "c", agent: agent, pid: 1, tool: tool, status: status, saved: saved)
}

private func antigravity(
    _ name: String, agent: String? = nil, tool: String? = nil, call: String? = nil, limit: Double? = nil, reason: String? = nil,
    idle: Bool? = nil
) -> HookEvent {
    HookEvent(
        app: .antigravity, event: name, session: "g", agent: agent, pid: 1,
        tool: tool, call: call, limit: limit, reason: reason, idle: idle)
}

private extension SessionBoard {
    func states(at now: Date = .now) -> [SessionState] { statuses(at: now).map(\.state) }
    func mostUrgent(at now: Date) -> SessionAddress? { byUrgency(at: now).first?.address }
}

struct SessionBoardTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func states(after events: [HookEvent]) -> [SessionState] {
        var board = SessionBoard()
        for event in events { board.apply(event, at: start) }
        return board.states(at: start)
    }

    /// The state of a single session, for each of the given numbers of seconds later.
    private func state(after events: [HookEvent], later: [TimeInterval]) -> [SessionState?] {
        var board = SessionBoard()
        for event in events { board.apply(event, at: start) }
        return later.map { board.states(at: start + $0).first }
    }

    @Test func followsATurn() {
        #expect(states(after: [event("UserPromptSubmit")]) == [.working])
        #expect(states(after: [event("UserPromptSubmit"), event("Stop")]) == [.done])
        #expect(states(after: [event("UserPromptSubmit"), event("StopFailure")]) == [.error])
        #expect(states(after: [event("StopFailure"), event("UserPromptSubmit")]) == [.working])
        #expect(states(after: [event("UserPromptSubmit"), event("Interrupt")]) == [])
        #expect(states(after: [event("Stop"), event("SessionEnd")]) == [])
    }

    @Test(arguments: ["PreToolUse", "Notification"])
    func waitsUntilAQuestionIsAnswered(question: String) {
        let asked = [event("UserPromptSubmit"), event(question)]
        #expect(states(after: asked) == [.waiting])
        #expect(states(after: asked + [event("PostToolBatch")]) == [.working])
        #expect(states(after: asked + [event("Stop")]) == [.done])
        #expect(states(after: asked + [event("StopFailure")]) == [.error])
    }

    /// Whether the latest change of a single session is news, for each number of seconds after the last
    /// event. The events are a minute apart.
    private func isNews(
        after events: [HookEvent], later: [TimeInterval], of states: Set<SessionState> = Set(SessionState.allCases)
    ) -> [Bool] {
        var board = SessionBoard()
        for (index, event) in events.enumerated() { board.apply(event, at: start + Double(index) * 60) }
        let last = start + Double(events.count - 1) * 60
        return later.map { board.news(of: states, lasting: 8, at: last + $0) != [nil] }
    }

    @Test(arguments: ["PreToolUse", "Stop", "StopFailure"])
    func aChangeIsNewsForAWhile(name: String) {
        #expect(isNews(after: [event("UserPromptSubmit"), event(name)], later: [0, 7.9, 8]) == [true, true, false])
        // The same again isn't.
        let again = name == "PreToolUse" ? "Notification" : name
        #expect(isNews(after: [event("UserPromptSubmit"), event(name), event(again)], later: [0]) == [false])
    }

    @Test(arguments: [("PreToolUse", true), ("Stop", false), ("StopFailure", false)])
    func onlyAnOpenQuestionBecomesOverdue(name: String, isQuestion: Bool) {
        var board = SessionBoard()
        for name in ["UserPromptSubmit", name] { board.apply(event(name), at: start) }
        #expect([59.9, 60, 3600].map { board.statuses(at: start + $0)[0].isOverdue } == [false, isQuestion, isQuestion])
        // It's news once more after five minutes, but not all the time.
        #expect(isNews(after: [event("UserPromptSubmit"), event(name)], later: [299.9, 300, 307.9, 308, 600])
            == [false, isQuestion, isQuestion, false, false])
        board.apply(event("UserPromptSubmit"), at: start + 100)
        #expect(board.statuses(at: start + 3600) == [SessionStatus(.working)])
    }

    @Test func opensTheMostUrgentSession() {
        var board = SessionBoard()
        #expect(board.mostUrgent(at: start) == nil)
        func open(after name: String, _ session: String, at time: TimeInterval) -> String? {
            board.apply(event(name, session), at: start + time)
            return board.mostUrgent(at: start + time)?.id
        }
        #expect(open(after: "UserPromptSubmit", "a", at: 0) == "a")
        #expect(open(after: "UserPromptSubmit", "b", at: 1) == "b")
        #expect(open(after: "Stop", "a", at: 2) == "b")
        #expect(open(after: "PreToolUse", "b", at: 3) == "b")
        // Of two questions, the one that rang last.
        #expect(open(after: "PreToolUse", "c", at: 60) == "c")
        #expect(board.mostUrgent(at: start + 303)?.id == "b")
        #expect(board.mostUrgent(at: start + 360)?.id == "c")
        #expect(open(after: "PostToolBatch", "c", at: 361) == "b")
    }

    @Test func listsTheMostUrgentFirst() {
        var board = SessionBoard()
        for (name, session) in [("Stop", "a"), ("UserPromptSubmit", "b"), ("StopFailure", "c"), ("PreToolUse", "d")] {
            board.apply(event(name, session), at: start)
        }
        #expect(board.byUrgency(at: start + 1).map(\.address.id) == ["c", "d", "b", "a"])
    }

    @Test func tellsHowLongASessionIsInItsState() {
        var board = SessionBoard()
        func since(_ event: HookEvent?, at time: TimeInterval) -> TimeInterval? {
            if let event { board.apply(event, at: start + time) }
            return board.byUrgency(at: start + time).first?.since.timeIntervalSince(start)
        }
        #expect(since(codex("UserPromptSubmit"), at: 0) == 0)
        #expect(since(codex("PreModelRequest"), at: 10) == 0)
        // A failed request isn't an error until Codex gives up, so it's still the same work.
        #expect(since(codex("PostModelRequest", status: "failed"), at: 20) == 0)
        #expect(since(codex("PreModelRequest"), at: 22) == 0)
        #expect(since(codex("PermissionRequest"), at: 30) == 30)
        // The reminder is news, but the question is as old as before.
        #expect(since(nil, at: 400) == 30)
        #expect(since(codex("PreModelRequest"), at: 410) == 410)
        #expect(since(codex("Stop"), at: 420) == 420)
        #expect(since(codex("UserPromptSubmit"), at: 430) == 430)
    }

    @Test func workingIsNoNews() {
        #expect(isNews(after: [event("UserPromptSubmit")], later: [0]) == [false])
        #expect(isNews(after: [event("Stop"), event("UserPromptSubmit")], later: [0]) == [false])
        #expect(isNews(after: [event("PreToolUse"), event("PostToolBatch")], later: [0]) == [false])
    }

    @Test func onlyTheGivenStatesAreNews() {
        let finished = [event("UserPromptSubmit"), event("Stop")]
        #expect(isNews(after: finished, later: [0], of: [.done]) == [true])
        #expect(isNews(after: finished, later: [0], of: [.waiting, .error]) == [false])
        // A question at the end of a turn counts as a question.
        #expect(isNews(after: finished + [event("PreToolUse")], later: [0], of: [.done]) == [false])
    }

    @Test func aDelayedChangeIsNewsOnceItCounts() {
        let failed = [codex("UserPromptSubmit"), codex("PostModelRequest", status: "failed")]
        #expect(isNews(after: failed, later: [0, 4.9, 5, 12.9, 13]) == [false, false, true, true, false])
    }

    @Test func anotherAgentDoesNotAnswerAQuestion() {
        let asked = [event("UserPromptSubmit"), event("Notification", agent: "x")]
        #expect(states(after: asked + [event("PostToolBatch", agent: "y")]) == [.waiting])
        #expect(states(after: asked + [event("PostToolBatch", agent: "x")]) == [.working])
        #expect(states(after: [event("PreToolUse"), event("PostToolBatch", agent: "x")]) == [.waiting])
    }

    @Test func aBackgroundAgentKeepsTheSessionWorking() {
        #expect(states(after: [event("Stop", background: ["shell", "subagent"])]) == [.working])
        #expect(states(after: [event("Stop", background: ["shell"])]) == [.done])
        #expect(states(after: [event("Stop"), event("PostToolBatch", agent: "x")]) == [.done])
    }

    @Test func sessionsKeepTheirPlace() {
        let two = [event("UserPromptSubmit", "a"), event("UserPromptSubmit", "b")]
        #expect(states(after: two + [event("StopFailure", "b")]) == [.working, .error])
        #expect(states(after: two + [event("Stop", "a"), event("UserPromptSubmit", "a"), event("Stop", "b")]) == [.working, .done])
    }

    @Test func finishedSessionsLeaveAfterAWhile() {
        var board = SessionBoard()
        for (name, session) in [("Stop", "a"), ("StopFailure", "b"), ("UserPromptSubmit", "c"), ("PreToolUse", "d")] {
            board.apply(event(name, session), at: start)
        }
        board.removeStale(at: start + 179) { _ in true }
        #expect(board.states(at: start + 179) == [.done, .error, .working, .waiting])
        board.removeStale(at: start + 180) { _ in true }
        #expect(board.states(at: start + 180) == [.error, .working, .waiting])
        board.removeStale(at: start + 86400) { _ in true }
        #expect(board.states(at: start + 86400) == [.working, .waiting])
        board.removeStale(at: start + 86400) { _ in false }
        #expect(board.states() == [])
    }

    @Test func followsCodex() {
        #expect(states(after: [codex("UserPromptSubmit"), codex("PreModelRequest")]) == [.working])
        #expect(states(after: [codex("UserPromptSubmit"), codex("Stop")]) == [.done])
        for question in ["PermissionRequest", "PreToolUse"] {
            let asked = [codex("UserPromptSubmit"), codex(question)]
            #expect(states(after: asked) == [.waiting])
            #expect(states(after: asked + [codex("PreModelRequest", agent: "x")]) == [.waiting])
            #expect(states(after: asked + [codex("PreModelRequest")]) == [.working])
        }
        #expect(states(after: [codex("UserPromptSubmit"), codex("Interrupt")]) == [])
    }

    @Test func codexOnlyFailsWhenItGivesUp() {
        let failed = [codex("UserPromptSubmit"), codex("PostModelRequest", status: "failed")]
        #expect(state(after: failed, later: [0, 4.9, 5]) == [.working, .working, .error])
        #expect(state(after: failed + [codex("PreModelRequest")], later: [60]) == [.working])
        #expect(state(after: [codex("UserPromptSubmit"), codex("PostModelRequest", agent: "x", status: "failed")], later: [60]) == [.working])
        // A result that arrives late must not restart a finished turn.
        #expect(states(after: [codex("Stop"), codex("PostModelRequest", status: "completed")]) == [.done])
        #expect(states(after: [codex("UserPromptSubmit"), codex("PostModelRequest", status: "cancelled")]) == [.working])
    }

    @Test func anOpenQuestionWaitsForAPrompt() {
        let asked = [codex("UserPromptSubmit"), codex("PreToolUse", tool: "request_user_input_async")]
        #expect(states(after: asked + [codex("PreModelRequest")]) == [.waiting])
        #expect(states(after: asked + [codex("PreModelRequest"), codex("Stop")]) == [.waiting])
        #expect(states(after: asked + [codex("Stop"), codex("UserPromptSubmit")]) == [.working])

        var board = SessionBoard()
        for event in asked + [codex("Stop")] { board.apply(event, at: start) }
        board.removeStale(at: start + 599) { _ in true }
        #expect(board.states(at: start + 599) == [.waiting])
        board.removeStale(at: start + 600) { _ in true }
        #expect(board.states(at: start + 600) == [])
    }

    @Test func antigravityWaitsForASlowCommandForAMinute() {
        let waiting = [antigravity("PreInvocation"), antigravity("Stop", reason: "NO_TOOL_CALL", idle: false)]
        #expect(state(after: waiting, later: [0, 59, 60]) == [.working, .working, .done])
        #expect(state(after: waiting + [antigravity("PreInvocation")], later: [60]) == [.working])
        #expect(state(after: waiting + [antigravity("Stop", reason: "NO_TOOL_CALL", idle: true)], later: [0]) == [.done])

        // It then shows as done for as long as any other session.
        var board = SessionBoard()
        for event in waiting { board.apply(event, at: start) }
        board.removeStale(at: start + 239) { _ in true }
        #expect(board.states(at: start + 239) == [.done])
        board.removeStale(at: start + 240) { _ in true }
        #expect(board.states(at: start + 240) == [])
    }

    @Test func ignoresCodexHelpers() {
        #expect(states(after: [codex("UserPromptSubmit", saved: false), codex("PreModelRequest", saved: false)]) == [])
    }

    @Test func followsAntigravity() {
        #expect(states(after: [antigravity("PreInvocation")]) == [.working])
        #expect(states(after: [antigravity("PreInvocation"), antigravity("Stop", reason: "NO_TOOL_CALL")]) == [.done])
        #expect(states(after: [antigravity("PreInvocation"), antigravity("Stop", reason: "ERROR")]) == [.error])
        #expect(states(after: [antigravity("PreInvocation"), antigravity("Stop", reason: "USER_CANCELED")]) == [])
        #expect(states(after: [antigravity("PreInvocation"), antigravity("Stop", agent: "x", reason: "NO_TOOL_CALL")]) == [.working])
        #expect(states(after: [antigravity("PreInvocation"), antigravity("Stop", reason: "NO_TOOL_CALL", idle: true)]) == [.done])
        let asked = [antigravity("PreToolUse", tool: "ask_question", call: "1")]
        #expect(states(after: asked) == [.waiting])
        #expect(states(after: asked + [antigravity("PostToolUse", tool: "ask_question", call: "1")]) == [.working])
    }

    @Test func aSilentAntigravityToolNeedsPermission() {
        let command = [antigravity("PreInvocation"), antigravity("PreToolUse", tool: "run_command", call: "1", limit: 5000)]
        #expect(state(after: command, later: [0, 6.9, 7]) == [.working, .working, .waiting])
        #expect(state(after: command + [antigravity("PostToolUse", call: "1")], later: [60]) == [.working])
        #expect(state(after: command + [antigravity("PreInvocation")], later: [60]) == [.working])
        // Two tools at once: only the one that hasn't finished counts.
        let edit = antigravity("PreToolUse", tool: "edit_file", call: "2")
        #expect(state(after: command + [edit, antigravity("PostToolUse", call: "1")], later: [2.9, 3]) == [.working, .waiting])
        #expect(state(after: command + [edit, antigravity("PostToolUse", call: "2")], later: [3, 7]) == [.working, .waiting])
    }

    @Test func aCancelledSubagentTakesItsQuestionAlong() {
        let asked = [antigravity("PreInvocation"), antigravity("PreToolUse", agent: "x", tool: "ask_question", call: "1")]
        #expect(states(after: asked) == [.waiting])
        #expect(states(after: asked + [antigravity("Stop", agent: "x", reason: "USER_CANCELED")]) == [.working])
    }

    @Test func disconnectingAnAppRemovesItsSessions() {
        var board = SessionBoard()
        for event in [event("Stop"), codex("UserPromptSubmit"), antigravity("PreInvocation")] { board.apply(event, at: start) }
        board.removeAll(from: .codex)
        #expect(board.states(at: start) == [.done, .working])
    }
}

struct ProjectNameTests {
    @Test(arguments: [
        ("/Users/me/src/shop", "shop"), ("/Users/me/src/shop/.claude/worktrees/eager-fox-1a2b", "shop"),
        ("/Volumes/Work/site/", "site"), ("/", nil), ("/Users/me", nil),
        ("/Users/me/Library/Application Support/Claude/scratch-1", nil),
    ])
    func comesFromTheFolder(folder: String, name: String?) {
        #expect(projectName(of: folder, home: "/Users/me") == name)
    }
}

struct AgentAppTests {
    @Test func linksToASession() {
        #expect(AgentApp.claude.link(to: "0a-1")?.url.absoluteString == "claude://resume?session=0a-1")
        #expect(AgentApp.codex.link(to: "0a-1")?.url.absoluteString == "codex://threads/0a-1")
        #expect(AgentApp.antigravity.link(to: "0a-1") == nil)
        for id in ["", "a&b=c", "../settings", "a b"] { #expect(AgentApp.codex.link(to: id) == nil) }
    }
}

private extension SessionLights {
    static func program(for states: [SessionState], ledCount: Int, brightness: Int = 255) -> LEDProgram {
        program(for: states.map { SessionStatus($0) }, ledCount: ledCount, brightness: brightness)
    }

    static func shown(_ states: [SessionState], ledCount: Int) -> [SessionState] {
        shown(states, ledCount: ledCount) { $0 }
    }
}

@MainActor
struct SessionLightsTests {
    @Test func dividesAPro() {
        let widths = (1...8).map { SessionLights.segments($0, ledCount: 8) }
        #expect(widths[0] == [0..<8])
        #expect(widths[1] == [0..<3, 5..<8])
        #expect(widths[2] == [0..<2, 3..<5, 6..<8])
        #expect(widths[3] == [0..<2, 2..<4, 4..<6, 6..<8])
        #expect(widths[4] == [0..<1, 1..<2, 2..<3, 3..<4, 4..<5])
        #expect(widths[7].last == 7..<8)
    }

    @Test func dividesADot() {
        #expect(SessionLights.segments(1, ledCount: 2) == [0..<2])
        #expect(SessionLights.segments(2, ledCount: 2) == [0..<1, 1..<2])
        #expect(SessionLights.shown([.done, .waiting, .working], ledCount: 2) == [.waiting])
    }

    @Test func urgentSessionsWinWhenThereAreTooMany() {
        let states: [SessionState] = [.done, .working, .working, .working, .done, .working, .working, .working, .error, .waiting]
        #expect(SessionLights.shown(states, ledCount: 8) == [.working, .working, .working, .working, .working, .working, .error, .waiting])
    }

    @Test(arguments: [2, 8])
    func everyCombinationIsAValidProgram(ledCount: Int) {
        let engine = LEDEngine(ledCount: ledCount)
        for count in 0...ledCount + 1 {
            // Every mix of states for this many sessions, up to order.
            func check(_ states: [SessionState]) {
                guard states.count < count else {
                    for isOverdue in [false, true] {
                        let sessions = states.map { SessionStatus($0, isOverdue: isOverdue && $0 == .waiting) }
                        let program = SessionLights.program(for: sessions, ledCount: ledCount, brightness: 128)
                        #expect(program.text.utf8.count <= LEDEngine.maxBytes)
                        #expect(engine.run(program, at: 0), "\(program.text)")
                    }
                    return
                }
                for next in SessionState.allCases where next >= states.last ?? .done { check(states + [next]) }
            }
            check([])
        }
    }

    @Test func showsEachSessionInItsPart() {
        let engine = LEDEngine(ledCount: 8)
        engine.run(SessionLights.program(for: [.working, .waiting, .done], ledCount: 8), at: 0)
        for time in stride(from: 0, through: 6000, by: 100) {
            let pixels = engine.pixels(at: time)
            #expect(pixels[2] == .black && pixels[5] == .black)
            #expect(pixels[0].blue > 0 && pixels[1].blue > 0)
            #expect(pixels[3].red >= 64 && pixels[3] == pixels[4])
            #expect(pixels[6] == SessionState.done.color && pixels[7] == SessionState.done.color)
        }
    }

    /// Several sessions in the same state are the hardest to tell apart.
    @Test(arguments: [SessionState.working, .waiting], 1...8)
    func lightsOfASessionChangeTogether(state: SessionState, count: Int) {
        let engine = LEDEngine(ledCount: 8)
        engine.run(SessionLights.program(for: Array(repeating: state, count: count), ledCount: 8), at: 0)
        let segments = SessionLights.segments(count, ledCount: 8)
        for time in stride(from: 0, through: 6000, by: 50) {
            let pixels = engine.pixels(at: time)
            #expect(segments.allSatisfy { Set(pixels[$0]).count == 1 })
        }
        // Halfway through a loop, every other session is bright and those between them are dim.
        let pixels = engine.pixels(at: LEDProgram.loop * 7 / 2)
        for (index, lights) in segments.enumerated() {
            let level = pixels[lights.lowerBound].peak / state.color.peak
            #expect(index.isMultiple(of: 2) ? level > 0.95 : level < 0.3)
        }
    }

    @Test func anOverdueQuestionBreathesTwiceAsFast() {
        let engine = LEDEngine(ledCount: 8)
        let sessions = [SessionStatus(.waiting, isOverdue: true), SessionStatus(.waiting)]
        engine.run(SessionLights.program(for: sessions, ledCount: 8), at: 0)
        let levels = stride(from: 2000, to: 4000, by: 500).map { time in
            let pixels = engine.pixels(at: time)
            return [pixels[0], pixels[7]].map { ($0.peak / SessionState.waiting.color.peak * 10).rounded() / 10 }
        }
        #expect(levels.map { $0[0] > 0.8 } == [false, true, false, true])
        #expect(levels.map { $0[1] > 0.8 } == [true, false, false, false])
    }

    @Test func noSessionsMeansOff() {
        for division in SessionLights.Division.allCases {
            #expect(SessionLights.program(for: [SessionStatus](), dividedBy: division, ledCount: 8).text == "off")
        }
    }

    @Test func sharesUseEveryLight() {
        #expect((1...4).map { SessionLights.shares($0, ledCount: 8).map(\.count) } == [[8], [4, 4], [3, 3, 2], [2, 2, 2, 2]])
        #expect((1...2).map { SessionLights.shares($0, ledCount: 2).map(\.count) } == [[2], [1, 1]])
        for count in 1...8 { #expect(SessionLights.shares(count, ledCount: 8).flatMap(Array.init) == Array(0..<8)) }
    }

    @Test func onlyTheStatesMatterWhenTheyShareTheLights() {
        func program(_ states: [SessionState]) -> LEDProgram {
            SessionLights.program(for: states.map { SessionStatus($0) }, dividedBy: .states, ledCount: 8)
        }
        #expect(program([.working]) == program([.working, .working, .working, .working, .working]))
        #expect(program([.working, .done]) == program([.done, .working, .done, .done, .working]))
        #expect(program([.working]) != program([.working, .done]))
        // One overdue question is enough.
        let questions = [SessionStatus(.waiting), SessionStatus(.waiting, isOverdue: true)]
        #expect(SessionLights.program(for: questions, dividedBy: .states, ledCount: 8)
            == SessionLights.program(for: [SessionStatus(.waiting, isOverdue: true)], dividedBy: .states, ledCount: 8))
    }

    /// Every mix of states: no light is ever dark, and each has the color of its state, most urgent first.
    @Test(arguments: [2, 8], [false, true])
    func statesShareAllLights(ledCount: Int, isOverdue: Bool) {
        for mix in 1..<16 {
            let engine = LEDEngine(ledCount: ledCount)
            let states = SessionState.allCases.filter { mix & 1 << $0.rawValue != 0 }
            let sessions = (states + states).map { SessionStatus($0, isOverdue: isOverdue && $0 == .waiting) }
            let program = SessionLights.program(for: sessions, dividedBy: .states, ledCount: ledCount, brightness: 128)
            #expect(program.text.utf8.count <= LEDEngine.maxBytes)
            #expect(engine.run(program, at: 0), "\(program.text)")
            let shown = states.sorted(by: >).prefix(ledCount)
            let shares = SessionLights.shares(shown.count, ledCount: ledCount)
            for time in stride(from: 0, through: 6000, by: 100) {
                let pixels = engine.pixels(at: time)
                for (state, lights) in zip(shown, shares) {
                    #expect(Set(pixels[lights]).count == 1)
                    let pixel = pixels[lights.lowerBound]
                    #expect(pixel != .black)
                    switch state {
                    case .working: #expect(pixel.blue > pixel.green && pixel.red == 0)
                    case .waiting: #expect(pixel.red > pixel.green && pixel.green > 0 && pixel.blue == 0)
                    case .done: #expect(pixel.green > 0 && pixel.red == 0 && pixel.blue == 0)
                    case .error: #expect(pixel.red > 0 && pixel.green == 0 && pixel.blue == 0)
                    }
                }
            }
        }
    }
}

struct AgentHooksTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "pl-\(UUID().uuidString.prefix(8))")
    private var file: URL { folder.appending(path: "hooks.json") }
    private var socket: URL { folder.appending(path: "it's.sock") }

    private func hooks(_ app: AgentApp) -> AgentHooks { AgentHooks(app, file: file, socket: socket) }

    private func json() throws -> NSDictionary {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary)
    }

    private func write(_ text: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @Test(arguments: AgentApp.allCases)
    func installsOnceAndRemovesWithoutATrace(app: AgentApp) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let hooks = hooks(app)
        #expect(!hooks.isInstalled)
        try hooks.install()
        let once = try json()
        try hooks.install()
        #expect(hooks.isInstalled)
        #expect(try json() == once)
        try hooks.remove()
        #expect(!hooks.isInstalled)
        #expect(try json() == [:])
    }

    @Test(arguments: [
        (AgentApp.claude, """
            {"model": "opus", "enabled": true, "hooks": {
              "Stop": [{"hooks": [{"type": "command", "command": "say done"}]}],
              "SessionStart": [{"matcher": "startup", "hooks": []}]}}
            """),
        (.codex, """
            {"description": "mine", "hooks": {"Stop": [{"hooks": [{"type": "command", "command": "say done", "timeout": 3}]}]}}
            """),
        (.antigravity, """
            {"mine": {"enabled": false, "Stop": [{"type": "command", "command": "say done"}]}}
            """),
    ])
    func leavesOtherSettingsAlone(app: AgentApp, text: String) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write(text)
        let original = try json()
        try hooks(app).install()
        #expect(try json() != original)
        try hooks(app).remove()
        #expect(try json() == original)
    }

    @Test(arguments: AgentApp.allCases)
    func everyHookSaysWhoseItIs(app: AgentApp) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try hooks(app).install()
        let section = try #require(try json()[app == .antigravity ? "pulselab" : "hooks"] as? [String: [[String: Any]]])
        #expect(section.count == hooks(app).events.count)
        for group in section.values.joined() {
            let handler = try #require((group["hooks"] as? [[String: Any]])?.first ?? group)
            #expect((handler["command"] as? String)?.hasPrefix(": PulseLab ") == true)
            #expect(handler["statusMessage"] as? String == (app == .antigravity ? nil : "PulseLab"))
        }
    }

    @Test(arguments: AgentApp.allCases)
    func refusesAFileItCannotRead(app: AgentApp) throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try write("{ // a comment\n}")
        #expect(throws: AgentHooks.UnreadableSettings.self) { try hooks(app).install() }
        #expect(try String(contentsOf: file, encoding: .utf8) == "{ // a comment\n}")
    }

    private func runHook(_ app: AgentApp, _ input: String) throws -> (status: Int32, output: String) {
        let process = Process()
        let (stdin, stdout) = (Pipe(), Pipe())
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", hooks(app).command]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stdout
        try process.run()
        try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    /// Runs the real hook command and returns what arrives.
    private func send(_ app: AgentApp, _ input: String) async throws -> HookEvent {
        defer { try? FileManager.default.removeItem(at: folder) }
        let events = try HookListener.events(at: socket)
        let result = try runHook(app, input)
        #expect(result.status == 0 && result.output == (app == .antigravity ? "{}\n" : ""))
        let event = try #require(await events.first { _ in true })
        #expect(event.app == app && event.pid == getpid())
        #expect(!"\(event)".contains("private"))
        return event
    }

    @Test func claudeReachesPulseLab() async throws {
        let event = try await send(.claude, """
            {"hook_event_name": "Stop", "session_id": "s1", "last_assistant_message": "private",
             "background_tasks": [{"type": "shell", "command": "private"}, {"type": "subagent"}]}
            """)
        #expect(event.event == "Stop" && event.session == "s1" && event.agent == nil)
        #expect(event.background == ["shell", "subagent"])
    }

    @Test func codexReachesPulseLab() async throws {
        let event = try await send(.codex, """
            {"hook_event_name": "PermissionRequest", "session_id": "s2", "agent_id": "x", "tool_name": "Bash",
             "tool_input": {"command": "private"}}
            """)
        #expect(event.event == "PermissionRequest" && event.session == "s2" && event.agent == "x")
    }

    @Test func codexTellsWhetherASessionIsKept() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let events = try HookListener.events(at: socket)
        for path in ["null", "\"/private/rollout.jsonl\""] {
            _ = try runHook(.codex, """
                {"hook_event_name": "PostModelRequest", "session_id": "s", "status": "failed", "error": "private", "transcript_path": \(path)}
                """)
        }
        var received: [HookEvent] = []
        for await event in events.prefix(2) { received.append(event) }
        #expect(received.map(\.saved) == [false, true] && received.map(\.status) == ["failed", "failed"])
        #expect(!"\(received)".contains("private"))
    }

    @Test func antigravityReachesPulseLab() async throws {
        let event = try await send(.antigravity, """
            {"hookEventName": "PreToolUse", "conversationId": "s3", "rootConversationId": "s3", "lastUserInput": "private",
             "toolCall": {"id": "7", "name": "run_command", "args": {"CommandLine": "private", "WaitMsBeforeAsync": 5000}}}
            """)
        #expect(event.event == "PreToolUse" && event.session == "s3" && event.agent == nil)
        #expect(event.tool == "run_command" && event.call == "7" && event.limit == 5000)
    }

    @Test func antigravitySubagentsBelongToTheirSession() async throws {
        let event = try await send(.antigravity, """
            {"hookEventName": "Stop", "conversationId": "s5", "rootConversationId": "s4", "terminationReason": "ERROR", "error": "private"}
            """)
        #expect(event.session == "s4" && event.agent == "s5" && event.reason == "ERROR")
    }

    @Test(arguments: AgentApp.allCases)
    func theHookIsHarmlessWithoutPulseLab(app: AgentApp) throws {
        let result = try runHook(app, "{}")
        #expect(result.status == 0 && result.output == (app == .antigravity ? "{}\n" : ""))
    }
}
