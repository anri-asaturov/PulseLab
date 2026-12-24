import PulseCore
import SwiftUI

/// Manual control, the program behind it, what was sent, and facts about the device.
struct DebugView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            LightBar(model: model, isPaintable: true)
            HStack(spacing: 0) {
                ControlsView(model: model)
                    .frame(width: 360)
                Divider()
                VStack(spacing: 0) {
                    ProgramView(model: model)
                    Divider()
                    ActivityView(log: model.log)
                        .frame(height: 180)
                }
            }
        }
        .frame(minWidth: 760, minHeight: 520)
        .navigationSubtitle(details)
        .toolbar {
            Button { Task { await model.measureWrites() } } label: {
                Label("Test Write Speed", systemImage: "speedometer")
            }
            .disabled(model.device == nil || model.isMeasuring)
            .help("Send 60 programs in a row and time them")
        }
    }

    private var details: String {
        guard let status = model.device?.status else { return "No SidePulse connected" }
        return [
            status.serial,
            status.firmware.map { "Firmware \($0)" },
            status.celsius.map { Measurement(value: $0, unit: UnitTemperature.celsius).formatted() },
        ].compactMap(\.self).joined(separator: " · ")
    }
}

/// The exact text that goes to the device.
private struct ProgramView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Program").font(.headline)
                Link("Language reference", destination: URL(string: "https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md")!)
                    .font(.callout)
                Spacer()
                Text(size)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $model.programText)
                .font(.system(size: 13, design: .monospaced))
                .autocorrectionDisabled()
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.background, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(.separator) }
                .accessibilityLabel("Program")
            HStack {
                if let issue = model.issue {
                    Label(issue.description, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                }
                Spacer()
                Button("Send") { model.send() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return)
                    .disabled(!model.canSend)
                    .help("Send the program (⌘↩)")
            }
        }
        .padding(16)
    }

    private var size: String {
        let lines = model.programText.split(separator: "\n", omittingEmptySubsequences: false).count
        return "\(model.programText.utf8.count) of \(LEDProgram.maxBytes) bytes, \(lines) of \(LEDProgram.maxLines) lines"
    }
}

private struct ActivityView: View {
    let log: [LogEntry]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(log.reversed()) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(entry.date, format: .dateTime.hour().minute().second())
                            .foregroundStyle(.tertiary)
                        Text(entry.text)
                            .foregroundStyle(entry.kind == .error ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                            .textSelection(.enabled)
                    }
                    .font(.callout)
                    .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
