import Foundation

/// How the lights of a session change on the device, for showing the same without redrawing every frame.
public struct SessionMotion: Sendable {
    /// How long a loop takes, in seconds. An overdue question goes twice as fast.
    public static func duration(isOverdue: Bool) -> Double {
        let duration = Double(SessionLights.loop) / 1000
        return isOverdue ? duration / 2 : duration
    }

    private static let steps = 40

    /// How bright the session is, from 0 to 1, at evenly spaced moments from the start of a loop to its
    /// end. A state that stays lit has a single moment.
    public let levels: [Double]

    @MainActor
    public init(_ state: SessionState) {
        guard state.low != nil else {
            levels = [1]
            return
        }
        let engine = LEDEngine(ledCount: 8)
        engine.run(SessionLights.program(for: [SessionStatus(state)], ledCount: 8), at: 0)
        // The first loop starts from dark lights, so only the second one looks like all the others.
        levels = (0...Self.steps).map { step in
            engine.pixels(at: SessionLights.loop + SessionLights.loop * step / Self.steps)[0].peak / state.color.peak
        }
    }
}
