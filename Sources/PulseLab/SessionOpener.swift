import AppKit
import PulseCore

/// Brings a session to the front.
enum SessionOpener {
    /// Shows the session itself if its app has links for that. Otherwise it only opens the app, such as
    /// the terminal that the session runs in.
    @MainActor
    static func open(_ session: SessionAddress) async {
        guard let app = SessionProcess.app(of: session.pid), let place = app.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if let link = session.app.link(to: session.id), link.bundleID == app.bundleIdentifier {
            _ = try? await NSWorkspace.shared.open([link.url], withApplicationAt: place, configuration: configuration)
        } else {
            _ = try? await NSWorkspace.shared.openApplication(at: place, configuration: configuration)
        }
    }
}
