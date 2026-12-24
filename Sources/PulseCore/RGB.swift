import Foundation

public struct RGB: Hashable, Sendable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(_ red: UInt8, _ green: UInt8, _ blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// How bright the LED is, from 0 to 1.
    public var peak: Double { Double(max(red, green, blue)) / 255 }

    /// A fully saturated color. `hue` wraps around at 1.
    public init(hue: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        let rising = UInt8((h.truncatingRemainder(dividingBy: 1) * 255).rounded())
        let falling = 255 - rising
        switch Int(h) {
        case 0: self.init(255, rising, 0)
        case 1: self.init(falling, 255, 0)
        case 2: self.init(0, 255, rising)
        case 3: self.init(0, falling, 255)
        case 4: self.init(rising, 0, 255)
        default: self.init(255, 0, falling)
        }
    }

    public static let black = RGB(0, 0, 0)

    /// `#RRGGBB`, the notation LED programs use.
    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    public func scaled(by factor: Double) -> RGB {
        func scale(_ value: UInt8) -> UInt8 { UInt8((Double(value) * min(max(factor, 0), 1)).rounded()) }
        return RGB(scale(red), scale(green), scale(blue))
    }
}
