import AppKit

/// Short and quiet transitions between the pictures at the notch, because they change often.
extension CALayer {
    /// Moves and reshapes this layer, and the ones in it, to match the same ones of a newer picture.
    func glide(to target: CALayer) {
        let shown = presentation() ?? self
        var keys = ["position", "bounds", "cornerRadius", "shadowPath"]
        if self is CAShapeLayer { keys += ["path", "lineWidth", "strokeStart", "strokeEnd"] }
        for key in keys {
            guard let goal = target.value(forKey: key) as AnyObject?, !goal.isEqual(value(forKey: key)) else { continue }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                // Sizes come in one after another while macOS moves something. Each one starts from where
                // the last one got to, so it's a single movement.
                transition(key, from: shown.value(forKey: key), to: goal, during: 0.08, .easeOut)
            }
            setValue(goal, forKey: key)
        }
        // These have the place in them.
        if let news = target.animation(forKey: "news") { add(news, forKey: "news") }
        for (layer, target) in zip(sublayers ?? [], target.sublayers ?? []) { layer.glide(to: target) }
    }

    func fade(to goal: Float, during duration: TimeInterval, _ pace: CAMediaTimingFunctionName = .easeOut) {
        transition("opacity", from: (presentation() ?? self).opacity, to: goal, during: duration, pace)
        opacity = goal
    }

    private func transition(
        _ key: String, from: Any?, to: Any, during duration: TimeInterval, _ pace: CAMediaTimingFunctionName
    ) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: pace)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        add(animation, forKey: "transition." + key)
    }
}
