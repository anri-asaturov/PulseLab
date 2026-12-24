import AppKit
import PulseCore

/// Shows the sessions at the notch, or the program from the Debug window.
@MainActor
final class NotchLights {
    private let model: AppModel
    private let window = Overlay()
    private var player: Task<Void, Never>?

    init(_ model: AppModel) {
        self.model = model
        follow()
    }

    private func follow() {
        let (notch, style, highlight, sessions, pixels, isAnimating) = withObservationTracking {
            let pixels = model.notchPixels
            return (
                model.notch, model.notchStyle, model.highlight, model.notchSessions, pixels,
                pixels != nil && model.isAnimating
            )
        } onChange: { [weak self] in
            // It's called just before the change.
            Task { @MainActor in self?.follow() }
        }
        player?.cancel()
        if let notch, let pixels, isAnimating || pixels.contains(where: { $0 != .black }) {
            play(pixels, isAnimating: isAnimating, at: notch)
        } else if let notch, let style, pixels == nil, !sessions.isEmpty {
            show(NotchDrawing(sessions, style: style, highlight: highlight, at: notch))
        } else {
            window.orderOut(nil)
        }
    }

    /// Mirrors a program from the Debug window as a strip, whatever the style. It can do anything, so
    /// this redraws it all the time.
    private func play(_ pixels: [RGB], isAnimating: Bool, at notch: Notch) {
        let light = CAGradientLayer()
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        light.colors = pixels.map { $0.screenColor() }
        let strip = NotchDrawing.strip([light], at: notch)
        light.frame = strip.frame
        show(strip)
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

    private func show(_ drawing: NotchDrawing) {
        // Windows only come in whole points.
        let frame = drawing.frame.integral
        window.setFrame(frame, display: false)
        // Lets the layers use screen coordinates.
        let canvas = CALayer()
        canvas.frame = CGRect(origin: .zero, size: frame.size)
        canvas.bounds.origin = frame.origin
        canvas.sublayers = drawing.layers
        window.contentView?.layer?.sublayers = [canvas]
        window.orderFrontRegardless()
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
