import CoreGraphics

/// What macOS shows at a camera of its own, such as the music that is playing.
///
/// macOS doesn't tell apps about it. But it keeps clicks there for itself, which gives its size away.
public enum CameraActivity: Equatable, Sendable {
    case none
    /// A wider pill around the camera, in screen coordinates.
    case compact(CGRect)
    /// It's open, and also covers some of the screen below the menu bar.
    case expanded

    /// Whether this only differs by how much the pointer makes a pill grow and lean, which is up to 5 points
    /// on each side.
    public func isSame(as other: Self) -> Bool {
        guard case .compact(let pill) = self, case .compact(let last) = other else { return self == other }
        return abs(pill.minX - last.minX) < 8 && abs(pill.maxX - last.maxX) < 8
    }

    /// Whether macOS probably still shows this. It only looks at a few points, so it can be asked often, but
    /// it misses changes of a few points.
    public func isCurrent(camera: CGRect, isClaimed: (CGPoint) -> Bool) -> Bool {
        func isPart(_ x: CGFloat) -> Bool { isClaimed(CGPoint(x: x, y: camera.midY)) }
        let isOpen = isClaimed(CGPoint(x: camera.midX, y: camera.minY - 12))
        // Outside of the pill is far enough away for how it grows under the pointer.
        return switch self {
        case .none: !isOpen && !isPart(camera.minX - 13) && !isPart(camera.maxX + 13)
        case .compact(let pill):
            !isOpen && isPart(pill.minX + 6) && isPart(pill.maxX - 6) && !isPart(pill.minX - 6) && !isPart(pill.maxX + 6)
        case .expanded: isOpen
        }
    }

    /// - Parameters:
    ///   - camera: The camera's own pill.
    ///   - top: The top edge of the screen.
    ///   - isClaimed: Whether macOS keeps clicks at a point for what is at the camera.
    public init(camera: CGRect, top: CGFloat, isClaimed: (CGPoint) -> Bool) {
        let limit: CGFloat = 300
        /// How far it goes to one side of the camera. A second activity is a part of its own next to it.
        func reach(from edge: CGFloat, _ direction: CGFloat) -> CGFloat {
            func isPart(_ distance: CGFloat) -> Bool {
                isClaimed(CGPoint(x: edge + direction * distance, y: camera.midY))
            }
            let step: CGFloat = 4
            var (last, next) = (CGFloat(0), step)
            while next - last <= 16, next <= limit {
                if isPart(next) { last = next }
                next += step
            }
            for smaller in [2, 1, 0.5] where isPart(last + smaller) { last += smaller }
            return last
        }
        let (left, right) = (reach(from: camera.minX, -1), reach(from: camera.maxX, 1))
        // The pointer makes the camera's own pill grow by about 10 points, and music by 76. Without a limit,
        // it's an ordinary window that happens to be there.
        guard left + right > 24, max(left, right) < limit - 16 else {
            self = .none
            return
        }
        guard !isClaimed(CGPoint(x: camera.midX, y: camera.minY - 12)) else {
            self = .expanded
            return
        }
        // Its border is outside of what macOS claims. Its height is always the same.
        let border: CGFloat = 2.5
        let bottom = camera.minY - border
        self = .compact(CGRect(
            x: camera.minX - left - border, y: bottom,
            width: camera.width + left + right + 2 * border, height: top - 5 - bottom))
    }
}
