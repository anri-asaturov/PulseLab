import AppKit
import PulseCore

/// A strip of light at the notch, with a piece for each session.
///
/// macOS plays the animations of sessions by itself. Drawing them here would keep the app busy all day.
@MainActor
final class NotchLights {
    private static let spacing: CGFloat = 3
    /// A state that stays lit glows from its middle, because a single color looks flat on a screen.
    /// These are the levels from one end to the other, and how much white is in them.
    private static let glow = [(0.15, 0), (0.4, 0), (0.8, 0.04), (1.15, 0.13), (1.3, 0.2), (1.15, 0.13), (0.8, 0.04), (0.4, 0), (0.15, 0)]

    private let model: AppModel
    private let window = Overlay()
    private var motions: [SessionState: SessionMotion] = [:]
    private var player: Task<Void, Never>?

    init(_ model: AppModel) {
        self.model = model
        follow()
    }

    private func follow() {
        let (space, states, pixels, isAnimating) = withObservationTracking {
            let pixels = model.notchPixels
            return (model.notchSpace, model.notchStates, pixels, pixels != nil && model.isAnimating)
        } onChange: { [weak self] in
            // It's called just before the change.
            Task { @MainActor in self?.follow() }
        }
        player?.cancel()
        if let space, let pixels, isAnimating || pixels.contains(where: { $0 != .black }) {
            play(pixels, isAnimating: isAnimating, in: space)
        } else if let space, pixels == nil, !states.isEmpty {
            show(states, in: space)
        } else {
            window.orderOut(nil)
        }
    }

    /// Mirrors a program from the Debug window. It can do anything, so this redraws it all the time.
    private func play(_ pixels: [RGB], isAnimating: Bool, in space: CGRect) {
        let light = gradient(pixels.map { $0.screenColor() })
        light.frame = CGRect(origin: .zero, size: space.size)
        show([light], in: space)
        guard isAnimating else { return }
        player = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .milliseconds(66))
                guard !Task.isCancelled, let pixels = self?.model.notchPixels else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                light.colors = pixels.map { $0.screenColor() }
                CATransaction.commit()
            }
        }
    }

    private func show(_ states: [SessionState], in space: CGRect) {
        let states = SessionLights.shown(states, ledCount: 8)
        let step = (space.width + Self.spacing) / CGFloat(states.count)
        func edge(_ index: Int) -> CGFloat { (step * CGFloat(index) * 2).rounded() / 2 }
        let lights = states.enumerated().map { index, state in
            let light = light(for: state)
            light.frame = CGRect(
                x: edge(index), y: 0, width: edge(index + 1) - Self.spacing - edge(index), height: space.height)
            return light
        }
        show(lights, in: space)
    }

    private func show(_ lights: [CALayer], in space: CGRect) {
        // Windows only come in whole points.
        let frame = space.integral
        // It hangs from the edge of the screen or the notch, so only the lower corners are round.
        let shape = CALayer()
        shape.frame = space.offsetBy(dx: -frame.minX, dy: -frame.minY)
        shape.backgroundColor = .black
        shape.cornerRadius = 4
        shape.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        shape.masksToBounds = true
        shape.sublayers = lights

        window.setFrame(frame, display: false)
        window.contentView?.layer?.sublayers = [shape]
        window.orderFrontRegardless()
    }

    private func light(for state: SessionState) -> CALayer {
        let motion = motions[state] ?? SessionMotion(state)
        motions[state] = motion
        guard motion.levels.count > 1 else {
            return gradient(Self.glow.map { state.color.screenColor(level: $0.0, white: $0.1) })
        }
        let colors = motion.levels.map { levels in levels.map { state.color.screenColor(level: $0) } }
        let light = gradient(colors[0])
        let animation = CAKeyframeAnimation(keyPath: "colors")
        animation.values = colors
        animation.duration = SessionMotion.duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // Always at the same point of the loop, so that sessions stay in step when one of them changes.
        animation.beginTime = (CACurrentMediaTime() / animation.duration).rounded(.down) * animation.duration
        // At a screen's full rate, macOS would need about five times the processor time for this.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 15)
        light.add(animation, forKey: "motion")
        return light
    }

    private func gradient(_ colors: [CGColor]) -> CAGradientLayer {
        let light = CAGradientLayer()
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = colors
        return light
    }
}

/// Stays above the menu bar on every desktop, and lets clicks through.
private final class Overlay: NSWindow {
    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        canHide = false
        isReleasedWhenClosed = false
        contentView?.wantsLayer = true
        setAccessibilityElement(false)
    }

    /// macOS would otherwise move it below the menu bar.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

extension NSScreen {
    /// The free space next to the notch, on the desktop, if a screen has one.
    static var notchSpace: CGRect? {
        for screen in screens {
            guard screen.safeAreaInsets.top > 0,
                let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea
            else { continue }
            let notch = CGRect(
                x: screen.frame.minX + left.width, y: screen.frame.maxY - screen.safeAreaInsets.top,
                width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            guard notch.width > 0 else { continue }
            // Newer cameras are a pill with some screen above it. macOS reports the box from there up to
            // the top edge as the notch, so only its proportions give the pill away.
            if notch.width < notch.height * 2 {
                // Leaves a thin gap above the pill.
                let height = notch.height * 0.2 - 1.5
                return CGRect(x: notch.minX, y: notch.maxY - height, width: notch.width, height: height)
            }
            return CGRect(x: notch.minX, y: notch.minY - 5, width: notch.width, height: 5)
        }
        return nil
    }
}

private extension RGB {
    /// What the color looks like on the device. Half the value is half the light on an LED, but much less
    /// than that on a screen.
    func screenColor(level: Double = 1, white: Double = 0) -> CGColor {
        func channel(_ value: UInt8) -> Double {
            let value = pow(min(Double(value) / 255 * level, 1), 0.5)
            return value + (1 - value) * white
        }
        return CGColor(srgbRed: channel(red), green: channel(green), blue: channel(blue), alpha: 1)
    }
}
