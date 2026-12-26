import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var panel = MenuBarPanel(PanelView(model: model))
    private lazy var notchLights = NotchLights(model)
    private lazy var cameraPointer = CameraPointer(model)

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = shortcuts
        // The app doesn't keep it alive.
        withExtendedLifetime(delegate) { app.run() }
    }

    /// The app never shows a menu bar, but the shortcuts in it work while the panel is open.
    private static var shortcuts: NSMenu {
        let item = NSMenuItem()
        item.submenu = NSMenu()
        item.submenu?.addItem(withTitle: "Quit PulseLab", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        let bar = NSMenu()
        bar.addItem(item)
        return bar
    }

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
