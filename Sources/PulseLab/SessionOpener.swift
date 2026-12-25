import AppKit
import PulseCore

/// Brings a session to the front.
enum SessionOpener {
    struct NoApp: LocalizedError {
        var errorDescription: String? { "it doesn't run in an app on this Mac" }
    }

    /// Shows the session itself if its app has links for that. Otherwise it only opens the app, such as
    /// the terminal that the session runs in.
    @MainActor
    static func open(_ session: SessionAddress) async throws {
        guard let app = SessionProcess.app(of: session.pid), let place = app.bundleURL else { throw NoApp() }
        let configuration = NSWorkspace.OpenConfiguration()
        if let link = session.app.link(to: session.id), link.bundleID == app.bundleIdentifier {
            _ = try await NSWorkspace.shared.open([link.url], withApplicationAt: place, configuration: configuration)
        } else {
            _ = try await NSWorkspace.shared.openApplication(at: place, configuration: configuration)
        }
    }
}
