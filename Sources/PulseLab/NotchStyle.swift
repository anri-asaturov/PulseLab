import AppKit
import PulseCore
import SwiftUI

/// The ways to show sessions at the notch.
enum NotchStyle: String, CaseIterable, Identifiable {
    case strip, dots, outline, symbols, glow

    var id: Self { self }

    var name: String {
        switch self {
        case .strip: "Strip"
        case .dots: "Dots"
        case .outline: "Outline"
        case .symbols: "Symbols"
        case .glow: "Glow"
        }
    }
}

/// A session as the notch shows it.
struct NotchSession: Equatable {
    let state: SessionState
    /// When it began to need the user, finished or failed, if that was just now.
    var changed: Date?
}

/// A picture at the notch.
///
/// macOS plays the animations in it by itself. Redrawing them here would keep the app busy all day.
@MainActor
struct NotchDrawing {
    /// Where it goes, in screen coordinates. The layers use the same coordinates.
    let frame: CGRect
    let layers: [CALayer]

    init(_ sessions: [NotchSession], style: NotchStyle, highlight: Highlight, at notch: Notch) {
        let states = sessions.map(\.state)
        // More would be too small to see.
        let shown = SessionLights.shown(sessions, ledCount: 8, state: \.state)
        let picture = switch style {
        case .strip: Self.strip(shown.map(\.state), at: notch)
        case .dots: Self.dots(shown.map(\.state), at: notch)
        case .outline: Self.outline(shown, highlight: highlight, at: notch)
        case .symbols: Self.symbols(states, at: notch)
        case .glow: Self.glow(states.max() ?? .done, at: notch)
        }
        let news = sessions.compactMap { session in session.changed.map { (session.state, $0) } }
        guard let (state, changed) = news.max(by: <) else {
            self = picture
            return
        }
        let rings = Self.rings(state, since: changed, highlight: highlight, at: notch)
        self.init(frame: picture.frame.union(rings.frame), layers: rings.layers + picture.layers)
    }

    private init(frame: CGRect, layers: [CALayer]) {
        self.frame = frame
        self.layers = layers
    }

    // MARK: - Strip

    /// Any lights as a strip.
    static func strip(_ lights: [CALayer], at notch: Notch) -> Self {
        let space = notch.strip(height: 5)
        let shape = CALayer()
        shape.frame = space
        shape.bounds.origin = space.origin
        shape.backgroundColor = .black
        shape.cornerRadius = 4
        // It hangs from an edge, so only the lower corners are round.
        shape.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        shape.masksToBounds = true
        shape.sublayers = lights
        return Self(frame: space, layers: [shape])
    }

    /// The same as the device: a piece for each session.
    private static func strip(_ states: [SessionState], at notch: Notch) -> Self {
        let space = notch.strip(height: 5)
        let spacing: CGFloat = 3
        let step = (space.width + spacing) / CGFloat(states.count)
        func edge(_ index: Int) -> CGFloat { (step * CGFloat(index) * 2).rounded() / 2 }
        let lights = states.enumerated().map { index, state in
            let light = CAGradientLayer()
            light.startPoint = CGPoint(x: 0, y: 0.5)
            light.endPoint = CGPoint(x: 1, y: 0.5)
            light.frame = CGRect(
                x: space.minX + edge(index), y: space.minY,
                width: edge(index + 1) - spacing - edge(index), height: space.height)
            // A state that stays lit glows from its middle, because a single color looks flat.
            let glow = [(0.15, 0), (0.4, 0), (0.8, 0.04), (1.15, 0.13), (1.3, 0.2), (1.15, 0.13), (0.8, 0.04), (0.4, 0), (0.15, 0)]
            let levels = motion(state).levels
            if levels.count > 1 {
                play(levels.map { $0.map { state.color.screenColor(level: $0) } }, as: "colors", on: light)
            } else {
                light.colors = glow.map { state.color.screenColor(level: $0.0, white: $0.1) }
            }
            return light
        }
        return strip(lights, at: notch)
    }

    // MARK: - Dots

    /// A dot for each session.
    private static func dots(_ states: [SessionState], at notch: Notch) -> Self {
        let size: CGFloat = 5
        let step: CGFloat = 8
        let space = notch.strip(height: size + 4)
        let width = step * CGFloat(states.count) - (step - size)
        let start = ((space.midX - width / 2) * 2).rounded() / 2
        let y = ((space.midY - size / 2) * 2).rounded() / 2

        let shape = CALayer()
        shape.frame = CGRect(x: start - 5, y: space.minY, width: width + 10, height: space.height)
        shape.backgroundColor = .black
        shape.cornerRadius = 4
        shape.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]

        let dots = states.enumerated().map { index, state in
            let dot = CALayer()
            dot.frame = CGRect(x: start + step * CGFloat(index), y: y, width: size, height: size)
            dot.cornerRadius = size / 2
            // A dot has no room for movement, so it only gets brighter and darker.
            play(motion(state).levels.map { state.color.screenColor(level: $0[4]) }, as: "backgroundColor", on: dot)
            return dot
        }
        return Self(frame: shape.frame, layers: [shape] + dots)
    }

    // MARK: - Outline

    /// A line around the camera, with a piece for each session. A piece that just changed swells.
    private static func outline(_ sessions: [NotchSession], highlight: Highlight, at notch: Notch) -> Self {
        let line: CGFloat = 2.5
        let gap: CGFloat = 1.5
        let path = outlinePath(notch, distance: gap + line / 2)
        let frame = path.boundingBoxOfPath.insetBy(dx: -line, dy: -line)

        // Keeps the line apart from bright desktops.
        let back = CAShapeLayer()
        back.path = outlinePath(notch, distance: gap + line + 0.5)
        back.fillColor = .black

        // The colors go around this point, counterclockwise from where the line starts.
        let center = CGPoint(x: notch.camera.midX, y: notch.isPill ? notch.camera.midY : notch.top)
        let start = notch.isPill ? -Double.pi / 2 : Double.pi
        func turn(_ part: Double) -> Double {
            let point = Path(path).trimmedPath(from: 0, to: part).currentPoint ?? center
            let turn = (atan2(point.y - center.y, point.x - center.x) - start) / (2 * .pi)
            return turn - turn.rounded(.down)
        }

        let space = sessions.count > 1 ? 6 / length(of: path) : 0
        let share = 1 / Double(sessions.count)
        let lights = sessions.enumerated().map { index, session in
            let state = session.state
            let from = share * Double(index) + space / 2
            let to = share * Double(index + 1) - space / 2

            let mask = CAShapeLayer()
            mask.path = path
            mask.fillColor = nil
            mask.strokeColor = .black
            mask.lineWidth = line
            mask.lineCap = sessions.count > 1 || !notch.isPill ? .round : .butt
            mask.strokeStart = from
            mask.strokeEnd = to
            if let changed = session.changed {
                let swell = CAKeyframeAnimation(keyPath: "lineWidth")
                let widths: [CGFloat] = (0..<highlight.ringCount).flatMap { ring in
                    let strength = 1 - CGFloat(ring) / CGFloat(highlight.ringCount)
                    return [line + 4 * strength, line + 1.5 * strength]
                }
                swell.values = widths + [line]
                play(swell, for: highlight.duration, since: changed, on: mask)
            }

            let radius = max(frame.width, frame.height)
            let light = CAGradientLayer()
            light.type = .conic
            light.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            light.bounds.origin = light.frame.origin
            light.startPoint = CGPoint(x: 0.5, y: 0.5)
            light.endPoint = notch.isPill ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            light.mask = mask

            var levels = motion(state).levels
            let count = levels[0].count
            var turns = (0..<count).map { turn(from + (to - from) * (Double($0) + 0.5) / Double(count)) }
            if notch.isPill {
                // The line goes the other way around a pill.
                turns.reverse()
                levels = levels.map { $0.reversed() }
                if sessions.count == 1 {
                    // It's a full circle, so its ends have to match.
                    turns = [0] + turns + [1]
                    levels = levels.map { [($0[0] + $0[count - 1]) / 2] + $0 + [($0[0] + $0[count - 1]) / 2] }
                }
            }
            light.locations = turns.map { $0 as NSNumber }
            play(levels.map { $0.map { state.color.screenColor(level: $0) } }, as: "colors", on: light)
            return light
        }
        return Self(frame: frame, layers: [back] + lights)
    }

    /// Goes from left to right as far as possible: around a pill from its lowest point, and along the
    /// three sides of a notch from its upper left corner.
    private static func outlinePath(_ notch: Notch, distance: CGFloat) -> CGPath {
        let path = CGMutablePath()
        if notch.isPill {
            let box = notch.camera.insetBy(dx: -distance, dy: -distance)
            let radius = box.height / 2
            path.move(to: CGPoint(x: box.midX, y: box.minY))
            path.addArc(
                center: CGPoint(x: box.minX + radius, y: box.midY), radius: radius,
                startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
            path.addArc(
                center: CGPoint(x: box.maxX - radius, y: box.midY), radius: radius,
                startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
            path.closeSubpath()
        } else {
            let box = notch.camera.insetBy(dx: -distance, dy: -distance)
            let radius = 10 + distance
            path.move(to: CGPoint(x: box.minX, y: notch.top))
            path.addArc(
                center: CGPoint(x: box.minX + radius, y: box.minY + radius), radius: radius,
                startAngle: .pi, endAngle: 1.5 * .pi, clockwise: false)
            path.addArc(
                center: CGPoint(x: box.maxX - radius, y: box.minY + radius), radius: radius,
                startAngle: 1.5 * .pi, endAngle: 2 * .pi, clockwise: false)
            path.addLine(to: CGPoint(x: box.maxX, y: notch.top))
        }
        return path
    }

    private static func length(of path: CGPath) -> CGFloat {
        var length: CGFloat = 0
        var last = CGPoint.zero
        path.flattened(threshold: 0.1).applyWithBlock { element in
            guard element.pointee.type != .closeSubpath else { return }
            let point = element.pointee.points[0]
            if element.pointee.type == .addLineToPoint { length += hypot(point.x - last.x, point.y - last.y) }
            last = point
        }
        return length
    }

    // MARK: - Symbols

    /// Makes the camera's shape longer on its left, with a symbol for each state and how many sessions
    /// are in it. The only style that doesn't depend on telling colors apart.
    private static func symbols(_ states: [SessionState], at notch: Notch) -> Self {
        let camera = notch.camera
        let spacing: CGFloat = 9
        let groups = SessionState.allCases.reversed().compactMap { state in
            let count = states.count { $0 == state }
            return count > 0 ? (state, image(state, count: count)) : nil
        }
        let padding: CGFloat = notch.isPill ? 14 : 12
        let width = groups.reduce(padding + spacing - 4) { $0 + $1.1.size.width + spacing } - spacing

        let frame = CGRect(x: camera.minX - width, y: camera.minY, width: width + camera.width, height: camera.height)
        let shape = CALayer()
        shape.frame = frame
        shape.backgroundColor = .black
        shape.cornerRadius = notch.isPill ? camera.height / 2 : 10
        if !notch.isPill { shape.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner] }

        var x = frame.minX + padding
        let symbols = groups.map { state, image in
            let symbol = CALayer()
            symbol.frame = CGRect(
                x: x, y: ((camera.midY - image.size.height / 2) * 2).rounded() / 2,
                width: image.size.width, height: image.size.height)
            symbol.contents = image.layerContents(forContentsScale: 2)
            symbol.contentsScale = 2
            x += image.size.width + spacing
            fade(symbol, like: state)
            return symbol
        }
        return Self(frame: frame, layers: [shape] + symbols)
    }

    private static func image(_ state: SessionState, count: Int) -> NSImage {
        let name = switch state {
        case .working: "ellipsis"
        case .waiting: "questionmark"
        case .done: "checkmark"
        case .error: "xmark"
        }
        let color = NSColor(cgColor: state.color.screenColor(white: 0.15)) ?? .white
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .bold).applying(.init(paletteColors: [color])))
            ?? NSImage()
        let text = NSAttributedString(string: count > 1 ? "\(count)" : "", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold), .foregroundColor: color,
        ])
        let gap: CGFloat = count > 1 ? 3 : 0
        let height: CGFloat = 18
        let size = NSSize(width: (symbol.size.width + gap + text.size().width).rounded(.up), height: height)
        return NSImage(size: size, flipped: false) { _ in
            symbol.draw(at: CGPoint(x: 0, y: (height - symbol.size.height) / 2), from: .zero, operation: .sourceOver, fraction: 1)
            text.draw(at: CGPoint(x: symbol.size.width + gap, y: (height - text.size().height) / 2))
            return true
        }
    }

    // MARK: - Glow

    /// A soft light around the camera, in the color of the most urgent state.
    private static func glow(_ state: SessionState, at notch: Notch) -> Self {
        let frame = notch.camera.insetBy(dx: -26, dy: -26)
        // A wide and faint light, and a narrow one that is bright next to the camera.
        let light = CALayer()
        light.frame = frame
        light.bounds.origin = frame.origin
        light.sublayers = [(9.0, 3.0), (3.0, 1.0)].map { radius, distance in
            let glow = CALayer()
            glow.shadowPath = outlinePath(notch, distance: distance)
            glow.shadowColor = state.color.screenColor(level: 1.3)
            glow.shadowOffset = .zero
            glow.shadowRadius = radius
            glow.shadowOpacity = 1
            return glow
        }
        // Blurs it only once instead of for every frame.
        light.shouldRasterize = true
        light.rasterizationScale = 2
        fade(light, like: state)

        let camera = CAShapeLayer()
        camera.path = outlinePath(notch, distance: 0)
        camera.fillColor = .black
        return Self(frame: notch.onScreen(frame), layers: [light, camera])
    }

    // MARK: - Rings

    /// Rings that spread from the camera and get fainter, to draw attention to a change.
    private static func rings(
        _ state: SessionState, since start: Date, highlight: Highlight, at notch: Notch
    ) -> Self {
        let near: CGFloat = 4
        let far = highlight.size.reach
        let ring = CAShapeLayer()
        ring.fillColor = nil
        ring.strokeColor = state.color.screenColor(level: 1.3)
        ring.shadowColor = ring.strokeColor
        ring.shadowOffset = .zero
        ring.shadowRadius = 4
        ring.shadowOpacity = 1
        // It's only there while it moves.
        ring.opacity = 0

        func change(_ key: String, from: Any, to: Any, _ pace: CAMediaTimingFunctionName = .linear) -> CAAnimation {
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.toValue = to
            animation.timingFunction = CAMediaTimingFunction(name: pace)
            return animation
        }
        let spread = CAAnimationGroup()
        // Some people get dizzy from movement.
        let end = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? near : far
        spread.animations = [
            change("path", from: outlinePath(notch, distance: near), to: outlinePath(notch, distance: end), .easeOut),
            change("lineWidth", from: highlight.size.line, to: 2),
            // Bright for as long as possible, because it's meant to be seen from the corner of an eye.
            change("opacity", from: 1, to: 0, .easeIn),
        ]
        spread.repeatCount = Float(highlight.ringCount)
        play(spread, for: highlight.duration / Double(highlight.ringCount), since: start, on: ring)

        let rings = CALayer()
        rings.sublayers = [ring]
        play(change("opacity", from: 1, to: 0.3), for: highlight.duration, since: start, on: rings)
        // With room for the blur.
        return Self(frame: notch.onScreen(notch.camera.insetBy(dx: -far - 10, dy: -far - 10)), layers: [rings])
    }

    // MARK: - Animation

    private static var motions: [SessionState: SessionMotion] = [:]

    private static func motion(_ state: SessionState) -> SessionMotion {
        let motion = motions[state] ?? SessionMotion(state)
        motions[state] = motion
        return motion
    }

    private static func fade(_ layer: CALayer, like state: SessionState) {
        play(motion(state).levels.map { pow($0[4], 0.5) }, as: "opacity", on: layer)
    }

    /// Shows the values one after another, forever. A single one just stays.
    private static func play(_ values: [Any], as key: String, on layer: CALayer) {
        layer.setValue(values[0], forKey: key)
        guard values.count > 1 else { return }
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.duration = SessionMotion.duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        // Always at the same point of the loop, so that sessions stay in step when one of them changes.
        animation.beginTime = (CACurrentMediaTime() / animation.duration).rounded(.down) * animation.duration
        // At a screen's full rate, macOS would need about five times the processor time for this.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 15)
        layer.add(animation, forKey: "motion")
    }

    /// Plays something that began at a certain moment, so that it goes on where it was when another
    /// session changes in the meantime.
    private static func play(_ animation: CAAnimation, for duration: TimeInterval, since start: Date, on layer: CALayer) {
        animation.duration = duration
        animation.beginTime = CACurrentMediaTime() + start.timeIntervalSinceNow
        // It's short and moves, so it can be smoother than the rest.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
        layer.add(animation, forKey: "news")
    }
}

extension RGB {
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
