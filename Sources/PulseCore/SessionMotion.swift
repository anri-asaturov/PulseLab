import Foundation

/// How the lights of a session move on the device, for showing the same without redrawing every frame.
public struct SessionMotion: Sendable {
    /// The length of one loop, in seconds.
    public static let duration = Double(SessionLights.loop) / 1000
    static let lights = 8
    private static let steps = 40

    /// How bright each light is, from 0 to 1, at evenly spaced moments from the start of a loop to its
    /// end. A state that stays lit has a single moment.
    public let levels: [[Double]]

    @MainActor
    public init(_ state: SessionState) {
        guard state.low != nil else {
            levels = [Array(repeating: 1, count: Self.lights)]
            return
        }
        let engine = LEDEngine(ledCount: Self.lights)
        engine.run(SessionLights.program(for: [state], ledCount: Self.lights), at: 0)
        // The first loop starts from dark lights, so only the second one looks like all the others.
        levels = (0...Self.steps).map { step in
            engine.pixels(at: SessionLights.loop + SessionLights.loop * step / Self.steps).map { $0.peak / state.color.peak }
        }
    }
}
