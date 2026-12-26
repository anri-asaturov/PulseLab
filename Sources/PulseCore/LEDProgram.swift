import Foundation

/// What the lights do: each one stays as it is, or breathes. A SidePulse plays this by itself once its text is
/// written to the LEDS.LED file, and `pixels(at:)` tells what it shows at any moment. The language of the text is
/// documented at https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md
public struct LEDProgram: Equatable, Sendable {
    struct Light: Equatable, Sendable {
        /// Its color at the start of a loop.
        var rest = RGB.black
        /// What it fades to and back from, or nil if it doesn't change.
        var peak: RGB?
        /// Whether it does that twice in a loop.
        var isFast = false
    }

    public static let fullBrightness = 255
    /// How long a loop takes, in milliseconds. All lights share it because a program repeats as a whole.
    static let loop = 2000
    /// The device shows the first line, which sets the colors at rest, for one frame before each loop.
    private static let frame = 1000.0 / 60

    let lights: [Light]
    let brightness: Int

    init(_ lights: [Light], brightness: Int = fullBrightness) {
        self.lights = lights
        self.brightness = min(max(brightness, 0), Self.fullBrightness)
    }

    public static func off(ledCount: Int) -> Self {
        Self(Array(repeating: Light(), count: ledCount))
    }

    /// Whether the lights never change.
    public var isStill: Bool { lights.allSatisfy { $0.peak == nil } }

    /// What to write to the device.
    public var text: String {
        guard lights.contains(where: { $0 != Light() }) else { return "off" }
        var lines = [lights.map(\.rest.hex).joined(separator: " ")]
        // Full brightness is the default, and there is only room for 512 bytes.
        if brightness < Self.fullBrightness { lines.insert("brightness \(brightness)", at: 0) }
        guard !isStill else { return lines.joined(separator: "\n") }
        let half = Self.loop / 2
        for isSecond in [false, true] {
            lines.append(lights.enumerated().compactMap { index, light in
                guard let peak = light.peak else { return nil }
                // A cosine goes to a color. A pulse also goes back.
                return light.isFast
                    ? "\(index):\(peak.hex) \(half)ms pulse"
                    : "\(index):\((isSecond ? light.rest : peak).hex) \(half)ms cosine"
            }.joined(separator: ";"))
        }
        return (lines + ["repeat"]).joined(separator: "\n")
    }

    /// The color of each light, like the device shows it.
    /// - Parameter time: Milliseconds since the program was written.
    public func pixels(at time: Double) -> [RGB] {
        let moment = max(time.truncatingRemainder(dividingBy: Double(Self.loop) + Self.frame) - Self.frame, 0)
        return lights.map { light in
            var color = light.rest
            if let peak = light.peak {
                let breath = Double(light.isFast ? Self.loop / 2 : Self.loop)
                color = color.mixed(with: peak, (1 - cos(2 * .pi * moment / breath)) / 2)
            }
            return color.mixed(with: .black, 1 - Double(brightness) / Double(Self.fullBrightness))
        }
    }
}
