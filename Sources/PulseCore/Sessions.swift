import Foundation

/// What a session is up to, from least to most urgent.
public enum SessionState: Int, CaseIterable, Codable, Comparable, Sendable {
    case done, working, waiting, error

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// The sessions that have something to show, in the order they became active.
public struct SessionBoard: Sendable {
    static let doneLifetime: TimeInterval = 3 * 60
    static let errorLifetime: TimeInterval = 10 * 60
    /// For a question that is still open after the turn. Codex doesn't say when the user skips it.
    static let openQuestionLifetime: TimeInterval = 10 * 60

    private struct Question {
        let agent: String
        let call: String?
        /// When it starts to count.
        let start: Date
        /// Whether it stays until the user writes something.
        let isOpen: Bool
    }

    private struct Session {
        let id: String
        let app: AgentApp
        var pid: Int32
        /// How the current turn is going, apart from questions, and when that starts to count.
        var turn = SessionState.working
        var turnStart: Date
        var questions: [Question] = []
        var changed: Date

        func state(at now: Date) -> SessionState {
            if questions.contains(where: { $0.start <= now }) { return .waiting }
            return turnStart <= now ? turn : .working
        }

        /// When it began to need the user, finished or failed, or nil while it's working.
        func start(at now: Date) -> Date? {
            if let question = questions.map(\.start).filter({ $0 <= now }).min() { return question }
            return turn != .working && turnStart <= now ? turnStart : nil
        }

        mutating func set(_ turn: SessionState, at start: Date) {
            guard turn != self.turn || start < turnStart else { return }
            self.turn = turn
            turnStart = start
        }

        mutating func resolveQuestions(of agent: String?) {
            questions.removeAll { !$0.isOpen && [agent ?? SessionChange.main, SessionChange.unknown].contains($0.agent) }
        }
    }

    private var sessions: [Session] = []

    public init() {}

    public func states(at now: Date = .now) -> [SessionState] { sessions.map { $0.state(at: now) } }

    /// For each session, when it began to need the user, finished or failed, if that was within the last
    /// `lifetime` seconds and its state is one of `states`. Starting to work is no news, because that's
    /// something the user did.
    public func news(
        of states: Set<SessionState>, lasting lifetime: TimeInterval, at now: Date = .now
    ) -> [Date?] {
        sessions.map { session in
            guard states.contains(session.state(at: now)) else { return nil }
            return session.start(at: now).flatMap { now.timeIntervalSince($0) < lifetime ? $0 : nil }
        }
    }

    public mutating func apply(_ event: HookEvent, at now: Date = .now) {
        guard let change = event.change else { return }
        if change == .ended, event.agent == nil {
            sessions.removeAll { $0.id == event.session }
            return
        }
        let known = sessions.firstIndex { $0.id == event.session }
        // An unknown session was already running when PulseLab started.
        var session = known.map { sessions[$0] }
            ?? Session(id: event.session, app: event.app, pid: event.pid, turnStart: now, changed: now)
        let before = (session.turn, session.state(at: now))
        /// Only the session itself decides how its turn goes, not its subagents.
        let isMain = event.agent == nil

        switch change {
        case .prompted:
            session.set(.working, at: now)
            session.questions = []
        case .resumed:
            session.resolveQuestions(of: event.agent)
            if isMain { session.set(.working, at: now) }
        case .asked(let agent, let call, let delay, let isOpen):
            session.questions.removeAll { $0.agent == agent && $0.call == call && $0.isOpen == isOpen }
            session.questions.append(.init(agent: agent, call: call, start: now + delay, isOpen: isOpen))
        case .answered(let call):
            session.questions.removeAll { $0.call == call }
        case .finished(let delay):
            session.resolveQuestions(of: event.agent)
            if isMain { session.set(.done, at: now + delay) }
        case .failed(let delay):
            session.resolveQuestions(of: event.agent)
            if isMain {
                session.set(.error, at: now + delay)
                session.questions = []
            }
        case .ended:
            session.resolveQuestions(of: event.agent)
        }

        session.pid = event.pid
        if before != (session.turn, session.state(at: now)) { session.changed = now }
        if let known { sessions[known] = session } else { sessions.append(session) }
    }

    /// Drops sessions that have been finished for a while, and ones that were closed or crashed
    /// without saying so.
    public mutating func removeStale(at now: Date = .now, isRunning: (Int32) -> Bool = Self.isRunning) {
        sessions.removeAll { session in
            let age = now.timeIntervalSince(max(session.changed, session.turnStart))
            return switch session.state(at: now) {
            case .done: age >= Self.doneLifetime || !isRunning(session.pid)
            case .error: age >= Self.errorLifetime || !isRunning(session.pid)
            case .waiting where session.turn == .done: age >= Self.openQuestionLifetime || !isRunning(session.pid)
            case .working, .waiting: !isRunning(session.pid)
            }
        }
    }

    public mutating func removeAll(from app: AgentApp) {
        sessions.removeAll { $0.app == app }
    }

    public static func isRunning(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
