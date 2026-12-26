import PulseCore
import SwiftUI

/// Everything needed day to day, shown below the menu bar icon.
struct PanelView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            LightBar(model: model)
            Form {
                Section {
                    ForEach(model.availableApps) { app in
                        Toggle(isOn: Binding { model.connectedApps.contains(app) } set: { model.setConnected(app, $0) }) {
                            Text(app.name)
                            if app == .codex, model.codexNeedsApproval {
                                Text("Approve its hooks in ChatGPT's Hooks settings")
                            }
                        }
                        .help("The hooks report when a session starts working, asks something or finishes. Turning this off removes them.")
                    }
                } header: {
                    Text("Show sessions from")
                } footer: {
                    Text("Adds hooks to the app's settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section {
                    if model.notch != nil {
                        Picker("Show at the notch", selection: $model.notchStyle) {
                            Text("Off").tag(NotchStyle?.none)
                            Divider()
                            ForEach(NotchStyle.allCases) { Text($0.name).tag(Optional($0)) }
                        }
                        .help("Glow shows only the most urgent session. The other styles show all of them. Rest the pointer on the camera for a list, or click it to open the most urgent session.")
                        if model.notchStyle == .outline {
                            SliderRow(
                                title: "Outline width",
                                value: Binding { model.outlineWidth } set: { model.outlineWidth = ($0 * 2).rounded() / 2 },
                                range: AppModel.outlineWidths, label: "\(model.outlineWidth.formatted()) pt")
                        }
                        LabeledContent("Highlight changes") {
                            Menu(model.highlight.isOn ? Highlight.name(model.highlight.duration) : "Off") {
                                HighlightMenu(highlight: $model.highlight)
                            }
                            .fixedSize()
                        }
                        .disabled(model.notchStyle == nil)
                        .help("Draws attention at the notch when a session finishes, fails or needs you")
                    }
                    if model.device != nil {
                        Picker("Device shows", selection: $model.division) {
                            Text("Each session").tag(SessionLights.Division.sessions)
                            Text("Each state").tag(SessionLights.Division.states)
                        }
                        .help("Each session gets its own lights, or all sessions in the same state share them. That's easier to read when there are many.")
                        SliderRow(
                            title: "Device brightness", value: $model.brightness, range: 0...255,
                            label: (model.brightness / 255).formatted(.percent.precision(.fractionLength(0))))
                    }
                } footer: {
                    Legend()
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], 16)
            }
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(model.device?.model ?? "No SidePulse connected")
                .font(.headline)
            Spacer()
            Menu {
                if model.device != nil {
                    if model.devices.count > 1 {
                        DevicePicker(model: model).pickerStyle(.inline)
                    }
                    Toggle("Keep Device Awake", isOn: $model.keepsAwake)
                    Button("Eject Device") { Task { await model.eject() } }
                    Divider()
                }
                Button("Quit PulseLab") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .menuStyle(.button)
            // The borderless style ignores the icon size.
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            Button { model.isOn.toggle() } label: {
                Label(model.isOn ? "Turn Lights Off" : "Turn Lights On", systemImage: "power")
                    .foregroundStyle(model.isOn ? .primary : .secondary)
            }
            .help(model.isOn ? "Turn the lights off" : "Turn the lights back on")
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .imageScale(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct SliderRow: View {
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

/// Everything about the highlight, in a menu so that the panel stays small.
struct HighlightMenu: View {
    @Binding var highlight: Highlight

    var body: some View {
        Picker("How long", selection: $highlight.duration) {
            Text("Off").tag(TimeInterval(0))
            ForEach(Highlight.durations, id: \.self) { Text(Highlight.name($0)).tag($0) }
        }
        .pickerStyle(.inline)
        Section("Which changes") {
            ForEach(Legend.states.filter(Highlight.allStates.contains), id: \.self) { state in
                Toggle(state.name, isOn: Binding { highlight.states.contains(state) } set: { isOn in
                    if isOn { highlight.states.insert(state) } else { highlight.states.remove(state) }
                })
            }
        }
        .disabled(!highlight.isOn)
        Picker("Rings", selection: $highlight.size) {
            ForEach(Highlight.Size.allCases) { Text($0.name).tag($0) }
        }
        .pickerStyle(.inline)
        .disabled(!highlight.isOn)
    }
}

private extension Highlight {
    static func name(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }
}

extension SessionState {
    var name: String {
        switch self {
        case .working: "Working"
        case .waiting: "Needs you"
        case .done: "Done"
        case .error: "Error"
        }
    }
}

/// Which color means what.
private struct Legend: View {
    static let states: [SessionState] = [.working, .waiting, .done, .error]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Self.states, id: \.self) { state in
                HStack(spacing: 6) {
                    Circle().fill(Color(state.color)).frame(width: 8, height: 8)
                    Text(state.name)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DevicePicker: View {
    let model: AppModel

    var body: some View {
        Picker("Device", selection: Binding { model.device?.id } set: { model.select($0) }) {
            ForEach(model.devices) { device in
                Text(device.status.serial ?? device.root.lastPathComponent).tag(Optional(device.id))
            }
        }
    }
}
