import AppKit
import SwiftUI

/// The menu bar icon and the panel below it. SwiftUI's MenuBarExtra can't be opened from code, which
/// is needed when the icon is hard to find.
///
/// It closes the panel itself. A popover that does so on its own (`.transient`) also closes when the
/// app becomes active, which happens at some point after it opens.
@MainActor
final class MenuBarPanel: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()

    init(_ content: some View) {
        super.init()
        item.button?.image = NSImage(systemSymbolName: "light.strip.2", accessibilityDescription: "PulseLab")
        item.button?.target = self
        item.button?.action = #selector(toggle)
        // Like a menu: right when the mouse is pressed, and without fading in.
        item.button?.sendAction(on: .leftMouseDown)
        popover.animates = false
        popover.behavior = .applicationDefined
        popover.contentViewController = NSHostingController(rootView: content)
        closeWhenLeaving()
    }

    func show() {
        open()
        NSApp.activate()
        guard !popover.isShown else { return }
        // At launch, nothing opens until macOS has put the icon in the menu bar.
        Task {
            for _ in 0..<20 where !popover.isShown {
                try? await Task.sleep(for: .milliseconds(100))
                open()
            }
        }
    }

    private func open() {
        guard let button = item.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKey()
        // With keyboard navigation on, the first button would otherwise get a focus ring when no device is
        // connected. Tab still starts there.
        window.makeFirstResponder(nil)
    }

    @objc private func toggle() {
        if popover.isShown { popover.close() } else { show() }
    }

    // MARK: - Closing

    private func closeWhenLeaving() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: nil)
        // Clicks in other apps, including ones that don't activate the app, such as on the menu bar.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isEscape = event.keyCode == 53
            let isHandled = MainActor.assumeIsolated { isEscape && self?.closeIfKey() == true }
            return isHandled ? nil : event
        }
    }

    @objc private func appActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app != .current { popover.close() }
    }

    @objc private func windowBecameKey(_ notification: Notification) {
        let window = notification.object as? NSWindow
        if window != popover.contentViewController?.view.window, window != item.button?.window { popover.close() }
    }

    private func clickedElsewhere() {
        // The icon closes the panel by itself.
        if item.button?.window?.frame.contains(NSEvent.mouseLocation) != true { popover.close() }
    }

    private func closeIfKey() -> Bool {
        guard popover.isShown, popover.contentViewController?.view.window?.isKeyWindow == true else { return false }
        popover.close()
        return true
    }
}
