import AppKit
import PulseCore
import SwiftUI

/// The lights as the device shows them.
struct LightBar: View {
    let model: AppModel
    @State private var isVisible = false

    var body: some View {
        // Paused instead of replaced by a still view, because that would also replace WindowVisibility,
        // and the old one reports that it's gone after the new one has reported that it's visible.
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isVisible || !model.isAnimating)) { _ in
            Lights(pixels: model.previewPixels)
        }
        .frame(height: 71)
        .padding(.horizontal, 28)
        .background(Color(white: 0.07))
        .background(WindowVisibility(isVisible: $isVisible))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Lights")
    }
}

/// Tells whether any part of the window around it can be seen. SwiftUI keeps animating closed windows.
private struct WindowVisibility: NSViewRepresentable {
    @Binding var isVisible: Bool

    func makeNSView(context: Context) -> Reader {
        let reader = Reader()
        reader.report = { isVisible = $0 }
        return reader
    }

    func updateNSView(_ reader: Reader, context: Context) {}

    final class Reader: NSView {
        var report: ((Bool) -> Void)?

        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(update),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
            update()
        }

        @objc private func update() {
            // Not right away, because this can run while SwiftUI is updating its views.
            Task { report?(window?.occlusionState.contains(.visible) == true) }
        }
    }
}

/// A layer for each light. A SwiftUI `Canvas` would take about 200 MB for as long as the lights move, and
/// changing SwiftUI views on every frame makes macOS lay out the whole window each time.
private struct Lights: NSViewRepresentable {
    let pixels: [RGB]

    func makeNSView(context: Context) -> LightsView { LightsView() }

    func updateNSView(_ view: LightsView, context: Context) { view.pixels = pixels }

    final class LightsView: NSView {
        var pixels: [RGB] = [] {
            didSet {
                if pixels.count != oldValue.count { needsLayout = true }
                if pixels != oldValue { color() }
            }
        }
        private var lights: [CALayer] = []

        override var wantsUpdateLayer: Bool { true }
        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError("Not in a nib") }

        override func layout() {
            super.layout()
            withoutAnimation {
                if lights.count != pixels.count {
                    lights.forEach { $0.removeFromSuperlayer() }
                    lights = pixels.map { _ in CALayer() }
                    lights.forEach { layer?.addSublayer($0) }
                    color()
                }
                let spacing: CGFloat = 10
                let width = (bounds.width - spacing * CGFloat(lights.count - 1)) / CGFloat(lights.count)
                for (index, light) in lights.enumerated() {
                    light.frame = CGRect(x: CGFloat(index) * (width + spacing), y: 26, width: width, height: 16)
                    light.cornerRadius = 8
                    light.shadowPath = CGPath(roundedRect: light.bounds, cornerWidth: 8, cornerHeight: 8, transform: nil)
                    light.shadowOffset = .zero
                    light.shadowRadius = 12
                }
            }
        }

        private func color() {
            withoutAnimation {
                for (light, pixel) in zip(lights, pixels) {
                    light.backgroundColor = pixel.over(gray: 40).cgColor
                    light.shadowColor = pixel.cgColor
                    // A dark LED casts no light, and a black shadow would look like one that does.
                    light.shadowOpacity = Float(pixel.peak)
                }
            }
        }

        private func withoutAnimation(_ change: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            change()
            CATransaction.commit()
        }
    }
}

private extension RGB {
    var cgColor: CGColor {
        CGColor(srgbRed: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: 1)
    }

    /// The color on top of an unlit gray lens, so that dim LEDs stay visible.
    func over(gray: UInt8) -> RGB {
        let lens = Double(gray) * (1 - peak)
        func add(_ value: UInt8) -> UInt8 { UInt8(min(Double(value) + lens, 255)) }
        return RGB(add(red), add(green), add(blue))
    }
}

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }
}
