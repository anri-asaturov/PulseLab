import AppKit

/// How the camera's pill changes while the pointer is on it: it grows, and leans towards the pointer.
///
/// macOS doesn't tell apps about that, and what can be found out comes in whole points, so following it
/// looks jerky. But it always moves in the same way. The numbers are from recordings on macOS 27.3.
struct CameraHover: Equatable {
    private(set) var scale: CGFloat = 1
    private(set) var shift = CGSize.zero

    init() {}

    /// - Parameter hasActivity: Whether the pill is an activity of macOS. These are larger and move less.
    init(_ pointer: CGPoint?, at notch: Notch, hasActivity: Bool) {
        // Only pills do that.
        guard let pointer, notch.isPill else { return }
        scale = hasActivity ? 1.05 : 1.14
        let lean = hasActivity ? CGSize(width: 0.04, height: 0.055) : CGSize(width: 0.07, height: 0.11)
        // In quarters of a point, because every change is an animation.
        shift = CGSize(
            width: ((pointer.x - notch.camera.midX) * lean.width * 4).rounded() / 4,
            height: ((pointer.y - notch.camera.midY) * lean.height * 4).rounded() / 4)
    }

    /// Starts to move a layer like the pill. macOS draws every frame of it by itself.
    @MainActor
    func play(from last: Self, on layer: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if scale != last.scale {
            let isGrowing = scale > last.scale
            // It swings a bit when it shrinks.
            let growth = Self.spring("transform.scale", damping: isGrowing ? 1 : 0.6)
            growth.fromValue = layer.presentation()?.value(forKeyPath: "transform.scale") ?? last.scale
            growth.toValue = scale
            if isGrowing {
                growth.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + 0.04
                growth.fillMode = .backwards
            }
            layer.add(growth, forKey: "growth")
            // In depth too, because the scale that a layer tells is the average of all three.
            layer.transform = CATransform3DMakeScale(scale, scale, scale)
        }
        if shift != last.shift {
            // Each one only adds what is new, so they blend when the pointer keeps moving.
            let lean = Self.spring("position", damping: 1)
            lean.isAdditive = true
            lean.fromValue = CGPoint(x: last.shift.width - shift.width, y: last.shift.height - shift.height)
            lean.toValue = CGPoint.zero
            layer.add(lean, forKey: nil)
            layer.position.x += shift.width - last.shift.width
            layer.position.y += shift.height - last.shift.height
        }
        CATransaction.commit()
    }

    private static func spring(_ key: String, damping: CGFloat) -> CASpringAnimation {
        let speed = 2 * CGFloat.pi / 0.44
        let spring = CASpringAnimation(keyPath: key)
        spring.stiffness = speed * speed
        spring.damping = 2 * damping * speed
        spring.duration = spring.settlingDuration
        spring.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return spring
    }
}
