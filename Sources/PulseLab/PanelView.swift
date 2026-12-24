import PulseCore
import SwiftUI

/// Everything needed day to day, shown below the menu bar icon.
struct PanelView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow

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
                    if model.notchSpace != nil {
                        Toggle("Show at the notch", isOn: $model.showsOnNotch)
                    }
                    SliderRow(
                        title: "Device brightness", value: $model.brightness, range: 0...255,
                        label: (model.brightness / 255).formatted(.percent.precision(.fractionLength(0))))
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
                if model.devices.count > 1 {
                    DevicePicker(model: model).pickerStyle(.inline)
                }
                Toggle("Keep Device Awake", isOn: $model.keepsAwake)
                Button("Eject Device") { Task { await model.eject() } }
                    .disabled(model.device == nil)
                Divider()
                Button("Debug") {
                    openWindow(id: "debug")
                    NSApp.activate()
                }
                Divider()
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

/// Which color means what.
private struct Legend: View {
    private static let names: [(SessionState, String)] = [
        (.working, "Working"), (.waiting, "Needs you"), (.done, "Done"), (.error, "Error"),
    ]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(Self.names, id: \.0) { state, name in
                HStack(spacing: 6) {
                    Circle().fill(Color(state.color)).frame(width: 8, height: 8)
                    Text(name)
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
