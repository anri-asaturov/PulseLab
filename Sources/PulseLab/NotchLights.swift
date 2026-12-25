import AppKit
import PulseCore

/// Shows the sessions at the notch, or the program from the Debug window.
@MainActor
final class NotchLights {
    private let model: AppModel
    private let window = Overlay()
    /// Holds the pictures. It moves like the camera's pill does under the pointer.
    private let stage = CALayer()
    private var picture = CALayer()
    /// What the picture shows, or nil for a program from the Debug window.
    private var content: Content?
    private var isShown = false
    private var hiding: Task<Void, Never>?
    private var hover = CameraHover()
    private var player: Task<Void, Never>?

    private struct Content: Equatable {
        let sessions: [NotchSession]
        let style: NotchStyle
        let outlineWidth: Double
    }

    private enum Transition { case none, glide, fade }

    init(_ model: AppModel) {
        self.model = model
        stage.opacity = 0
        window.contentView?.layer?.addSublayer(stage)
        follow()
        followPointer()
    }

    private func follow() {
        let (notch, style, width, highlight, sessions, pixels, isAnimating) = withObservationTracking {
            let pixels = model.notchPixels
            return (
                model.notch?.around(model.cameraActivity), model.notchStyle, model.outlineWidth, model.highlight,
                model.notchSessions, pixels,
                pixels != nil && model.isAnimating
            )
        } onChange: { [weak self] in
            // It's called just before the change.
            Task { @MainActor in self?.follow() }
        }
        player?.cancel()
        // Above the menu bar, and above the list of sessions. But macOS's own activity goes first.
        window.level = model.cameraActivity == .none ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .statusBar
        if let notch, let pixels, isAnimating || pixels.contains(where: { $0 != .black }) {
            play(pixels, isAnimating: isAnimating, at: notch)
        } else if let notch, let style, pixels == nil, !sessions.isEmpty {
            let next = Content(sessions: sessions, style: style, outlineWidth: width)
            // The width follows a slider, so it changes at once.
            let transition: Transition = if next == content { .glide } else if next.outlineWidth == content?.outlineWidth { .fade } else { .none }
            content = next
            show(NotchDrawing(sessions, style: style, outlineWidth: width, highlight: highlight, at: notch), at: notch, transition)
        } else {
            hide()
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
        content = nil
        show(strip, at: notch, .none)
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

    private func show(_ drawing: NotchDrawing, at notch: Notch, _ transition: Transition) {
        hiding?.cancel()
        hiding = nil
        // With room to grow under the pointer, and for most of what macOS shows there. The window's size
        // doesn't always change in the same moment as its content. Windows only come in whole points.
        let room = model.notch?.camera.insetBy(dx: -110, dy: -30) ?? .null
        let frame = notch.onScreen(drawing.frame.insetBy(dx: -14, dy: -14).union(room)).integral
        if frame != window.frame { window.setFrame(frame, display: false) }
        let camera = CGPoint(x: notch.camera.midX, y: notch.camera.midY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Lets the layers use screen coordinates, and grows from the middle of the camera.
        stage.bounds = frame
        stage.anchorPoint = CGPoint(x: (camera.x - frame.minX) / frame.width, y: (camera.y - frame.minY) / frame.height)
        stage.position = CGPoint(
            x: camera.x - frame.minX + hover.shift.width, y: camera.y - frame.minY + hover.shift.height)
        if transition == .glide, isShown {
            for (layer, target) in zip(picture.sublayers ?? [], drawing.layers) { layer.glide(to: target) }
        } else {
            replacePicture(with: drawing.layers, isFading: transition == .fade && isShown)
        }
        if !isShown { stage.fade(to: 1, during: 0.2) }
        isShown = true
        CATransaction.commit()
        window.orderFrontRegardless()
    }

    private func replacePicture(with layers: [CALayer], isFading: Bool) {
        let last = picture
        picture = CALayer()
        picture.sublayers = layers
        stage.addSublayer(picture)
        guard isFading else { return last.removeFromSuperlayer() }
        picture.opacity = 0
        picture.fade(to: 1, during: 0.2)
        // It stays a bit longer, so that the desktop doesn't shine through.
        last.fade(to: 0, during: 0.2, .easeIn)
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            last.removeFromSuperlayer()
        }
    }

    private func hide() {
        guard isShown else { return }
        isShown = false
        stage.fade(to: 0, during: 0.12)
        hiding = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            window.orderOut(nil)
        }
    }

    private func followPointer() {
        let (pointer, notch, activity) = withObservationTracking {
            (model.pointerOnCamera, model.notch, model.cameraActivity)
        } onChange: { [weak self] in
            Task { @MainActor in self?.followPointer() }
        }
        let next = notch?.around(activity).map { CameraHover(pointer, at: $0, hasActivity: activity != .none) } ?? CameraHover()
        guard next != hover else { return }
        next.play(from: hover, on: stage)
        hover = next
    }
}

/// Stays above the menu bar on every desktop, and lets clicks through.
private final class Overlay: NSWindow {
    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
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
