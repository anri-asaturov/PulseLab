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

    public static let black = RGB(0, 0, 0)

    /// `#RRGGBB`, the notation LED programs use.
    public var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    /// This color at a `share` of 0, the other one at 1.
    func mixed(with other: RGB, _ share: Double) -> RGB {
        func mix(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) + (Double(b) - Double(a)) * share).rounded()) }
        return RGB(mix(red, other.red), mix(green, other.green), mix(blue, other.blue))
    }
}
