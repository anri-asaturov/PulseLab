import Foundation
import PulseCore

/// How the notch draws attention to a session that just changed.
struct Highlight: Codable, Equatable {
    enum Size: String, CaseIterable, Codable, Identifiable {
        case small, medium, large

        var id: Self { self }
        var name: String { rawValue.capitalized }
        /// How far the rings spread.
        var reach: CGFloat {
            switch self {
            case .small: 14
            case .medium: 26
            case .large: 60
            }
        }
        /// How thick they are at first.
        var line: CGFloat {
            switch self {
            case .small: 3
            case .medium: 5
            case .large: 8
            }
        }
    }

    static let durations: [TimeInterval] = [4, 8, 15, 30, 60]
    /// The changes that can be highlighted. Starting to work isn't one, because that's something the user did.
    static let allStates: Set<SessionState> = [.waiting, .done, .error]

    /// How long it lasts, in seconds, or 0 for no highlight.
    var duration: TimeInterval = 8
    /// The new states that get it.
    var states = allStates {
        // Without any, it's off. The next time it's on, it should do something.
        didSet { if states.isEmpty { (duration, states) = (0, Self.allStates) } }
    }
    var size = Size.medium

    var isOn: Bool { duration > 0 }
    /// How many rings there are, one after another.
    var ringCount: Int { max(Int((duration / 1.6).rounded()), 1) }

    // MARK: - Saving

    private static let key = "highlight"

    static var saved: Self {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
