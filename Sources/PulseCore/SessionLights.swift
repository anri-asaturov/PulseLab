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

/// Divides the lights between sessions.
public enum SessionLights {
    /// One loop of all animations, in milliseconds. They share it because a program repeats as a whole.
    static let loop = 2000

    public static func program(
        for states: [SessionState], ledCount: Int, brightness: Int = LEDProgram.fullBrightness
    ) -> String {
        guard !states.isEmpty else { return LEDProgram.off }
        let states = shown(states, ledCount: ledCount)
        var pixels = Array(repeating: RGB.black, count: ledCount)
        var pulses: [String] = []

        for (state, lights) in zip(states, segments(states.count, ledCount: ledCount)) {
            for light in lights { pixels[light] = state.low ?? state.color }
            guard state.low != nil else { continue }

            // Work travels along the lights, a question makes them all breathe together.
            let travels = state == .working && lights.count > 1
            let pulse = travels ? loop / 2 : loop
            for (index, light) in lights.enumerated() {
                let delay = travels ? (loop - pulse) * index / (lights.count - 1) : 0
                pulses.append("\(light):\(state.color.hex) \(pulse)ms pulse \(delay)ms")
            }
        }

        let still = pixels.map(\.hex).joined(separator: " ")
        return LEDProgram.lines(
            brightness, pulses.isEmpty ? [still] : [still, pulses.joined(separator: ";"), "repeat"])
    }

    /// The states that get lights when there are more sessions than lights.
    static func shown(_ states: [SessionState], ledCount: Int) -> [SessionState] {
        shown(states, ledCount: ledCount) { $0 }
    }

    /// The same for anything that has a state.
    public static func shown<Session>(
        _ sessions: [Session], ledCount: Int, state: (Session) -> SessionState
    ) -> [Session] {
        guard sessions.count > ledCount else { return sessions }
        let states = sessions.map(state)
        let urgent = states.indices.sorted { (states[$0], $1) > (states[$1], $0) }
        // Two lights can't say anything useful about three sessions, so both show what matters most.
        return urgent.prefix(ledCount <= 2 ? 1 : ledCount).sorted().map { sessions[$0] }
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
