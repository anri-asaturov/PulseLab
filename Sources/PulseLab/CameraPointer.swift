import AppKit
import PulseCore

/// Opens the list of sessions while the pointer rests on the camera, and a session on a click.
///
/// macOS keeps the pointer's events on the camera for itself, whatever window is there. But it tells about
/// them, so this only watches. If macOS shows an activity there, a click opens that. Resting on it does
/// nothing in macOS, so the list still opens.
@MainActor
final class CameraPointer {
    private let model: AppModel
    private lazy var panel = CameraPanel { [weak self] in self?.open($0) }
    private var rows: [SessionRow] = []
    private var moves: Any?
    /// Runs from when the pointer reaches the camera until it leaves the camera and the panel.
    private var visit: Task<Void, Never>?
    private var isOpen = false
    /// After a click, the list stays closed until the pointer has left the camera.
    private var isDismissed = false

    init(_ model: AppModel) {
        self.model = model
        follow()
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOnCamera, let first = self.rows.first else { return }
                self.model.updateCameraActivity()
                if self.model.cameraActivity == .none { self.open(first.address) } else { self.dismiss() }
            }
        }
    }

    /// The camera, or what macOS shows there. Nil while that is open, because it covers the list's place.
    private var notch: Notch? { model.notch?.around(model.cameraActivity) }

    private var isOnCamera: Bool {
        notch?.isCamera(at: NSEvent.mouseLocation, isHovered: model.pointerOnCamera != nil) == true
    }

    private func follow() {
        let (entries, notch) = withObservationTracking {
            (model.listedSessions, self.notch)
        } onChange: { [weak self] in
            // It's called just before the change.
            Task { @MainActor in self?.follow() }
        }
        rows = entries.map(SessionRow.init)
        // Every movement wakes the app, so it only listens while there is something to show.
        if notch == nil || rows.isEmpty {
            moves.map(NSEvent.removeMonitor)
            moves = nil
            updatePointer()
            close()
        } else if moves == nil {
            moves = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
                MainActor.assumeIsolated { self?.moved() }
            }
        }
        if isOpen, let notch { panel.show(rows, at: notch, middle: model.notch?.camera.midX) }
    }

    /// Tells the lights, which lean towards it.
    private func updatePointer() {
        let pointer = moves != nil && isOnCamera ? NSEvent.mouseLocation : nil
        if pointer != model.pointerOnCamera { model.pointerOnCamera = pointer }
    }

    private func moved() {
        updatePointer()
        guard visit == nil, isOnCamera else { return }
        visit = Task {
            defer { visit = nil }
            var lastInside = ContinuousClock.now
            /// When the pointer came to the camera, or nil while it's somewhere else.
            var arrival: ContinuousClock.Instant? = .now
            // A short way outside is fine, such as when cutting a corner.
            while lastInside.duration(to: .now) < .milliseconds(250) {
                try? await Task.sleep(for: .milliseconds(isOpen ? 33 : isDismissed ? 200 : 50))
                updatePointer()
                if isOpen ? panel.track(NSEvent.mouseLocation) : isOnCamera { lastInside = .now }
                guard isOnCamera else {
                    (arrival, isDismissed) = (nil, false)
                    continue
                }
                let start = arrival ?? .now
                arrival = start
                // Just passing over it shouldn't open anything.
                if !isOpen, !isDismissed, start.duration(to: .now) >= .milliseconds(300), let notch, !rows.isEmpty {
                    isOpen = true
                    panel.show(rows, at: notch, middle: model.notch?.camera.midX)
                }
            }
            close()
        }
    }

    private func open(_ session: SessionAddress) {
        dismiss()
        model.open(session)
    }

    private func dismiss() {
        isDismissed = true
        close()
    }

    private func close() {
        isOpen = false
        panel.close()
    }
}
