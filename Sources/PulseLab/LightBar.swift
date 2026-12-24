import AppKit
import PulseCore
import SwiftUI

/// The lights as the device shows them.
struct LightBar: View {
    let model: AppModel
    /// Whether clicking a light selects it for painting.
    var isPaintable = false
    @State private var isVisible = false

    var body: some View {
        // Paused instead of replaced by a still view, because that would also replace WindowVisibility,
        // and the old one reports that it's gone after the new one has reported that it's visible.
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !isVisible || !model.isAnimating)) { _ in
            Lights(pixels: model.previewPixels)
        }
        .frame(height: 71)
        .overlay {
            if isPaintable {
                HStack(spacing: Lights.spacing) {
                    ForEach(0..<model.ledCount, id: \.self) { index in
                        Button { toggle(index) } label: {
                            Circle()
                                .fill(isSelected(index) ? .white : .clear)
                                .frame(width: 5, height: 5)
                                .padding(.bottom, 14)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Light \(index)")
                        .accessibilityAddTraits(isSelected(index) ? .isSelected : [])
                        .help("Light \(index)")
                    }
                }
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
        .background(Color(white: 0.07))
        .background(WindowVisibility(isVisible: $isVisible))
        .accessibilityElement(children: isPaintable ? .contain : .ignore)
        .accessibilityLabel("Lights")
    }

    private func isSelected(_ index: Int) -> Bool {
        isPaintable && model.controls.mode == .colors && model.selectedLEDs.contains(index)
    }

    private func toggle(_ index: Int) {
        if model.controls.mode != .colors {
            model.selectedLEDs = [index]
            model.controls.mode = .colors
        } else {
            model.selectedLEDs.formSymmetricDifference([index])
        }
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

/// One picture instead of a view per light, because changing views on every frame makes macOS lay
/// out the whole window each time.
private struct Lights: View {
    static let spacing: CGFloat = 10

    let pixels: [RGB]

    var body: some View {
        Canvas { context, size in
            let width = (size.width - Self.spacing * CGFloat(pixels.count - 1)) / CGFloat(pixels.count)
            for (index, pixel) in pixels.enumerated() {
                let x = CGFloat(index) * (width + Self.spacing)
                var light = context
                // A dark LED casts no light, and a black shadow would look like one that does.
                if pixel.peak > 0 {
                    light.addFilter(.shadow(color: Color(pixel).opacity(pixel.peak), radius: 12))
                }
                light.fill(
                    Path(roundedRect: CGRect(x: x, y: 26, width: width, height: 16), cornerRadius: 8),
                    with: .color(Color(pixel.over(gray: 40))))
            }
        }
    }
}

private extension RGB {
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
