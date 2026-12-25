import AppKit
import SwiftUI

@main
struct PulseLabApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Debug", id: "debug") {
            DebugView(model: delegate.model)
        }
        .defaultSize(width: 860, height: 620)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var panel = MenuBarPanel(PanelView(model: model))
    private lazy var notchLights = NotchLights(model)
    private lazy var cameraPointer = CameraPointer(model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = panel
        _ = notchLights
        _ = cameraPointer
        // Until it's set up, show where the app is.
        if model.connectedApps.isEmpty { panel.show() }
    }

    /// Opening the app again, for example from Spotlight, shows the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel.show()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.checkHooks()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
