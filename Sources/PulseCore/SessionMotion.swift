import Foundation

/// How the lights of a session change on the device, for showing the same without redrawing every frame.
public struct SessionMotion: Sendable {
    /// How long a loop takes, in seconds. An overdue question goes twice as fast.
    public static func duration(isOverdue: Bool) -> Double {
        let duration = Double(LEDProgram.loop) / 1000
        return isOverdue ? duration / 2 : duration
    }

    private static let steps = 40

    /// How bright the session is, from 0 to 1, at evenly spaced moments from the start of a loop to its
    /// end. A state that stays lit has a single moment.
    public let levels: [Double]

    public init(_ state: SessionState) {
        let program = SessionLights.program(for: [SessionStatus(state)], ledCount: 1)
        levels = program.isStill ? [1] : (0...Self.steps).map { step in
            program.pixels(at: Double(LEDProgram.loop * step / Self.steps))[0].peak / state.color.peak
        }
    }
}
