import AppKit
import PulseCore
import SwiftUI

/// Sets the lights by hand.
struct ControlsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Picker("Mode", selection: $model.controls.mode) {
                ForEach(Controls.Mode.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch model.controls.mode {
            case .colors:
                Section {
                    ColorRow(model: model)
                } footer: {
                    Text(paintTarget)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .effect:
                Section {
                    Picker("Effect", selection: $model.controls.effect) {
                        ForEach(Effect.allCases) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    if model.controls.effect.usesColor { ColorRow(model: model) }
                    SliderRow(
                        title: "Loop time", value: $model.controls.period, range: 0.4...6,
                        label: "\(model.controls.period.formatted(.number.precision(.fractionLength(1)))) s")
                }
            case .level:
                Section {
                    SliderRow(
                        title: "Level", value: $model.controls.level, range: 0...1,
                        label: model.controls.level.formatted(.percent.precision(.fractionLength(0))))
                    ColorRow(model: model)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.isMeasuring)
    }

    private var paintTarget: String {
        switch model.selectedLEDs.count {
        case 0: "Colors all lights. Click lights above to choose some of them."
        case 1: "Colors the selected light."
        case let count: "Colors the \(count) selected lights."
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range) { Text(title) }
                    .labelsHidden()
                Text(label)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }
}

private struct ColorRow: View {
    let model: AppModel

    private static let swatches: [(name: String, color: RGB)] = [
        ("Red", RGB(255, 0, 0)), ("Orange", RGB(255, 58, 0)), ("Yellow", RGB(255, 170, 0)),
        ("Green", RGB(0, 255, 60)), ("Cyan", RGB(0, 229, 255)), ("Blue", RGB(0, 40, 255)),
        ("Purple", RGB(170, 0, 255)), ("White", RGB(255, 255, 255)),
    ]

    var body: some View {
        LabeledContent("Color") {
            HStack(spacing: 6) {
                ForEach(Self.swatches, id: \.name) { swatch in
                    Button { model.pick(swatch.color) } label: {
                        Circle()
                            .fill(Color(swatch.color))
                            .stroke(.primary.opacity(0.2))
                            .frame(width: 16, height: 16)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                    .help(swatch.name)
                }
                ColorPicker("Custom color", selection: custom, supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }

    private var custom: Binding<Color> {
        Binding { Color(model.controls.color) } set: { color in
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
            func byte(_ value: CGFloat) -> UInt8 { UInt8((min(max(value, 0), 1) * 255).rounded()) }
            model.pick(RGB(byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent)))
        }
    }
}
