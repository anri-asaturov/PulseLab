import Foundation

/// Builds the text programs that a SidePulse plays when they are written to its LEDS.LED file.
/// The language is documented at https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md
public enum LEDProgram {
    /// The firmware rejects anything longer.
    public static let maxBytes = 512
    public static let maxLines = 20
    public static let fullBrightness = 255

    public static let off = "off"

    /// One fixed color per LED.
    public static func still(_ pixels: [RGB], brightness: Int = fullBrightness) -> String {
        lines(brightness, [pixels.map(\.hex).joined(separator: " ")])
    }

    /// A bar filled to `fraction`, with the last LED partly lit so that small changes show.
    public static func level(
        _ fraction: Double, color: RGB, ledCount: Int, brightness: Int = fullBrightness
    ) -> String {
        let lit = min(max(fraction, 0), 1) * Double(ledCount)
        return still((0..<ledCount).map { color.scaled(by: lit - Double($0)) }, brightness: brightness)
    }

    /// Whether the program only sets colors, without any timing.
    public static func isStill(_ program: String) -> Bool {
        program.split(separator: "\n").allSatisfy {
            $0.wholeMatch(of: /off|brightness \d+|[#0-9A-Fa-f ]+/) != nil
        }
    }

    static func lines(_ brightness: Int, _ body: [String]) -> String {
        let clamped = min(max(brightness, 0), fullBrightness)
        // Full brightness is the default, so leave the line out and save the bytes.
        let header = clamped == fullBrightness ? [] : ["brightness \(clamped)"]
        return (header + body).joined(separator: "\n")
    }
}

/// Looping animations. The device runs them by itself once the program is written.
public enum Effect: String, CaseIterable, Identifiable, Sendable {
    case breathe, wave, scanner, rainbow, alternate

    public var id: Self { self }
    public var usesColor: Bool { self != .rainbow }

    /// - Parameter period: Seconds for one full loop.
    public func program(
        color: RGB, period: Double, ledCount: Int, brightness: Int = LEDProgram.fullBrightness
    ) -> String {
        let total = Int((min(max(period, 0.2), 20) * 1000).rounded())
        let body: [String]
        switch self {
        case .breathe:
            body = ["off", "\(color.hex) \(total)ms pulse"]
        case .wave:
            body = ["off", Self.sweep(Array(0..<ledCount), color: color, over: total, overlap: 0.5)]
        case .scanner where ledCount > 2:
            // The ends are lit once per pass, so the way back skips both of them.
            let back = Array((1..<(ledCount - 1)).reversed())
            let there = total * ledCount / (ledCount + back.count)
            body = [
                "off",
                Self.sweep(Array(0..<ledCount), color: color, over: there, overlap: 0.35),
                Self.sweep(back, color: color, over: total - there, overlap: 0.35),
            ]
        case .scanner:
            body = ["off", Self.sweep(Array(0..<ledCount), color: color, over: total, overlap: 0.35)]
        case .rainbow:
            let palette = (0..<ledCount).map { RGB(hue: Double($0) / Double(ledCount)).hex }
            body = [palette.joined(separator: " "), "roll \(total)ms linear"]
        case .alternate:
            let halves = [0, 1].map { phase in
                (0..<ledCount).map { ($0 % 2 == phase ? color : .black).hex }.joined(separator: " ")
            }
            body = halves.map { "\($0) \(total / 2)ms none" }
        }
        return LEDProgram.lines(brightness, body + ["repeat"])
    }

    /// Pulses `leds` one after another on a single line that lasts `total` milliseconds.
    private static func sweep(_ leds: [Int], color: RGB, over total: Int, overlap: Double) -> String {
        let pulse = max(Int(Double(total) * overlap), 1)
        let step = leds.count > 1 ? Double(total - pulse) / Double(leds.count - 1) : 0
        return leds.enumerated()
            .map { "\($1):\(color.hex) \(pulse)ms pulse \(Int(Double($0) * step))ms" }
            .joined(separator: ";")
    }
}
