import AppKit
import PulseCore

/// The camera at the top of a MacBook's screen, in screen coordinates.
struct Notch: Equatable {
    /// The black shape around the camera.
    let camera: CGRect
    /// Newer cameras are a pill with some screen above it. The others reach the top edge.
    let isPill: Bool
    /// The top edge of the screen.
    let top: CGFloat

    /// A place for lights that hangs from the edge of the screen or the notch. The space above a pill is
    /// fixed, so the height only matters without one.
    func strip(height: CGFloat) -> CGRect {
        guard isPill else {
            return CGRect(x: camera.minX, y: camera.minY - height, width: camera.width, height: height)
        }
        // Leaves a thin gap above the pill.
        let bottom = camera.maxY + 1.5
        return CGRect(x: camera.minX, y: bottom, width: camera.width, height: top - bottom)
    }

    /// Whether a click there is meant for the camera. The space above a pill counts too, because the
    /// pointer stops at the edge of the screen. The pill is larger while the pointer is on it.
    func isCamera(at point: CGPoint, isHovered: Bool = false) -> Bool {
        // The topmost position is on the edge itself, which a rectangle doesn't contain.
        let margin: CGFloat = isHovered ? 5 : 1
        return CGRect(x: camera.minX, y: camera.minY, width: camera.width, height: top - camera.minY)
            .insetBy(dx: -margin, dy: -margin).contains(point)
    }

    /// What macOS shows there of its own right now. That only exists around pills.
    @MainActor var activity: CameraActivity {
        isPill ? CameraActivity(camera: camera, top: top, isClaimed: isClaimed()) : .none
    }

    /// Whether that is probably still the same. This is much quicker.
    @MainActor func isShowing(_ activity: CameraActivity) -> Bool {
        isPill ? activity.isCurrent(camera: camera, isClaimed: isClaimed()) : activity == .none
    }

    /// Tells whether macOS keeps clicks at a point for what is at the camera.
    @MainActor private func isClaimed() -> (CGPoint) -> Bool {
        func window(at point: CGPoint) -> Int { NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) }
        let owner = window(at: CGPoint(x: camera.midX, y: camera.midY))
        return { window(at: $0) == owner }
    }

    /// The same with what macOS shows instead of the camera, or nil if that leaves no room for lights.
    func around(_ activity: CameraActivity) -> Notch? {
        switch activity {
        case .none: self
        case .compact(let pill): Notch(camera: pill, isPill: true, top: top)
        case .expanded: nil
        }
    }

    /// Without the part beyond the top edge, which may be on another screen.
    func onScreen(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.maxY, top) - rect.minY)
    }
}

extension NSScreen {
    /// The first notch of any screen, or nil without one.
    static var notch: Notch? {
        for screen in screens {
            guard screen.safeAreaInsets.top > 0,
                let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea
            else { continue }
            let box = CGRect(
                x: screen.frame.minX + left.width, y: screen.frame.maxY - screen.safeAreaInsets.top,
                width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            guard box.width > 0 else { continue }
            // macOS reports the box from the pill up to the top edge as the notch, so only its proportions
            // give the pill away. The box is also half a point larger than the pill on the other sides.
            let isPill = box.width < box.height * 2
            let camera = isPill
                ? CGRect(x: box.minX + 0.5, y: box.minY + 0.5, width: box.width - 1, height: box.height * 0.8 - 0.5) : box
            return Notch(camera: camera, isPill: isPill, top: screen.frame.maxY)
        }
        return nil
    }
}
