import Foundation

extension SessionState {
    /// The color that stands for this state.
    public var color: RGB {
        switch self {
        case .done: RGB(0, 110, 0)
        case .working: RGB(0, 64, 160)
        case .waiting: RGB(255, 80, 0)
        case .error: RGB(255, 0, 0)
        }
    }

    /// What the color fades down to, or nil if it stays lit. Never fully dark, so that every
    /// session can be seen at any moment.
    var low: RGB? {
        switch self {
        case .working: RGB(0, 8, 24)
        case .waiting: RGB(64, 16, 0)
        case .done, .error: nil
        }
    }
}

/// Divides the lights between sessions, or between the states that they are in. The lights of one part always
/// change together, and parts next to each other take turns, so that it's easy to see which lights belong
/// together.
public enum SessionLights {
    /// What gets a part of the lights.
    public enum Division: String, CaseIterable, Sendable {
        case sessions
        /// However many sessions are in a state. That's easier to read when there are many.
        case states
    }

    /// One loop of all animations, in milliseconds. They share it because a program repeats as a whole.
    static let loop = 2000

    public static func program(
        for sessions: [SessionStatus], dividedBy division: Division = .sessions, ledCount: Int,
        brightness: Int = LEDProgram.fullBrightness
    ) -> String {
        guard !sessions.isEmpty else { return LEDProgram.off }
        let parts = switch division {
        case .sessions: shown(sessions, ledCount: ledCount, state: \.state)
        case .states: states(of: sessions).prefix(ledCount).map(\.status)
        }
        let segments = switch division {
        case .sessions: segments(parts.count, ledCount: ledCount)
        case .states: shares(parts.count, ledCount: ledCount)
        }
        var pixels = Array(repeating: RGB.black, count: ledCount)
        // What the lights do in the first and in the second half of a loop.
        var halves: [[String]] = [[], []]

        for (index, (part, lights)) in zip(parts, segments).enumerated() {
            let color = part.state.color
            guard let low = part.state.low else {
                for light in lights { pixels[light] = color }
                continue
            }
            // Every other part starts bright and dims first.
            let (rest, peak) = index.isMultiple(of: 2) ? (low, color) : (color, low)
            // A cosine goes to a color. A pulse also goes back, so an overdue question breathes twice.
            let steps = part.isOverdue
                ? Array(repeating: "\(peak.hex) \(loop / 2)ms pulse", count: 2)
                : [peak, rest].map { "\($0.hex) \(loop / 2)ms cosine" }
            for light in lights {
                pixels[light] = rest
                for (half, step) in steps.enumerated() { halves[half].append("\(light):\(step)") }
            }
        }

        let still = pixels.map(\.hex).joined(separator: " ")
        return LEDProgram.lines(
            brightness, halves[0].isEmpty ? [still] : [still] + halves.map { $0.joined(separator: ";") } + ["repeat"])
    }

    /// The sessions that get lights when there are more of them than lights.
    public static func shown<Session>(
        _ sessions: [Session], ledCount: Int, state: (Session) -> SessionState
    ) -> [Session] {
        guard sessions.count > ledCount else { return sessions }
        let states = sessions.map(state)
        let urgent = states.indices.sorted { (states[$0], $1) > (states[$1], $0) }
        // Two lights can't say anything useful about three sessions, so both show what matters most.
        return urgent.prefix(ledCount <= 2 ? 1 : ledCount).sorted().map { sessions[$0] }
    }

    /// The states that sessions are in, most urgent first, and how many are in each. One overdue question
    /// makes its whole state overdue.
    public static func states(of sessions: [SessionStatus]) -> [(status: SessionStatus, count: Int)] {
        SessionState.allCases.sorted(by: >).compactMap { state in
            let group = sessions.filter { $0.state == state }
            return group.isEmpty ? nil : (SessionStatus(state, isOverdue: group.contains(where: \.isOverdue)), group.count)
        }
    }

    /// Shares that use every light. If they can't be equal, the first ones get one more.
    static func shares(_ count: Int, ledCount: Int) -> [Range<Int>] {
        let (share, extra) = ledCount.quotientAndRemainder(dividingBy: count)
        return (0..<count).map { index in
            let start = index * share + min(index, extra)
            return start..<start + share + (index < extra ? 1 : 0)
        }
    }

    /// Equal shares, with dark lights in between if each share can still have two lights or more.
    static func segments(_ count: Int, ledCount: Int) -> [Range<Int>] {
        for gap in 1..<max(ledCount, 2) where count > 1 {
            let lit = ledCount - (count - 1) * gap
            if lit >= 2 * count, lit % count == 0 {
                return (0..<count).map { $0 * (lit / count + gap)..<$0 * (lit / count + gap) + lit / count }
            }
        }
        let share = ledCount / count
        return (0..<count).map { $0 * share..<($0 + 1) * share }
    }
}
