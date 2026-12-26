import AppKit
import Observation
import PulseCore

@MainActor
@Observable
final class AppModel {
    private(set) var devices: [Device] = []
    private var selectedID: Device.ID?
    /// Without a device the app still works, as a preview of a Pro.
    var device: Device? { devices.first { $0.id == selectedID } }
    var ledCount: Int { device?.ledCount ?? 8 }

    // What the lights show

    /// Turns the lights off without forgetting what they should show.
    var isOn = true {
        didSet { updateLights() }
    }
    var brightness = UserDefaults.standard.object(forKey: "brightness") as? Double ?? 128 {
        didSet {
            UserDefaults.standard.set(brightness, forKey: "brightness")
            updateLights()
        }
    }
    /// What the lights of the device stand for. The camera shows sessions either way.
    var division = UserDefaults.standard.string(forKey: "division").flatMap(SessionLights.Division.init) ?? .sessions {
        didSet {
            UserDefaults.standard.set(division.rawValue, forKey: "division")
            updateLights()
        }
    }
    /// How to show the sessions at the notch, or nil to not show them there.
    var notchStyle = UserDefaults.standard.string(forKey: "notchStyle").map(NotchStyle.init) ?? .strip {
        didSet {
            UserDefaults.standard.set(notchStyle?.rawValue ?? "off", forKey: "notchStyle")
            if statuses.isEmpty { showNotchSample() } else { notchSample = nil }
        }
    }
    /// How thick the outline is, in points.
    static let outlineWidths = 1.5...5.0
    var outlineWidth = UserDefaults.standard.object(forKey: "outlineWidth") as? Double ?? 2.5 {
        didSet {
            guard outlineWidth != oldValue else { return }
            UserDefaults.standard.set(outlineWidth, forKey: "outlineWidth")
            // Without a change, because a piece that just changed is thicker for a moment.
            if notchSessions.isEmpty || notchSample != nil { showNotchSample(isNews: false) }
        }
    }
    /// How it draws attention to a change.
    var highlight = Highlight.saved {
        didSet {
            guard highlight != oldValue else { return }
            highlight.save()
            changeSessions { _ in }
            guard highlight.isOn else { return notchSample = nil }
            // Shows what was just turned on. Otherwise a question, because red looks like a real error.
            let added = highlight.states.subtracting(oldValue.states).max()
            showNotchSample(of: added ?? (highlight.states.contains(.waiting) ? .waiting : highlight.states.max()!))
        }
    }
    /// Nil without a notch, such as while the lid is closed.
    private(set) var notch = NSScreen.notch
    /// What macOS shows at the camera of its own. The lights go around it.
    private(set) var cameraActivity = CameraActivity.none
    @ObservationIgnored private var lastCameraChange = ContinuousClock.now
    /// Where the pointer is while it's on the camera, or on what macOS shows there.
    var pointerOnCamera: CGPoint? {
        didSet { lastHover = .now }
    }
    @ObservationIgnored private var lastHover = ContinuousClock.now
    /// Made-up sessions that show a style when there are no real ones.
    private var notchSample: [NotchSession]?
    @ObservationIgnored private var notchSampleEnd: Task<Void, Never>?
    /// What to show there. The device's brightness doesn't matter for it.
    var notchSessions: [NotchSession] {
        isOn && notchStyle != nil ? notchSample ?? zip(statuses, news).map(NotchSession.init) : []
    }
    /// The apps on this Mac that can report their sessions.
    private(set) var availableApps: [AgentApp] = []
    /// The apps that do. The hooks in their settings are the only record of this.
    private(set) var connectedApps: Set<AgentApp> = []
    @ObservationIgnored private var sessions = SessionBoard()
    private var statuses: [SessionStatus] = []
    private var news: [Date?] = []
    private var entries: [SessionEntry] = []
    /// The sessions that can be opened at the camera, most urgent first. Without lights there, it's just a
    /// camera.
    var listedSessions: [SessionEntry] { isOn && notchStyle != nil ? entries : [] }
    /// The hooks that Codex has run. It ignores new or changed ones until the user approves them.
    private var approvedHooks = UserDefaults.standard.string(forKey: "approvedCodexHooks") {
        didSet { UserDefaults.standard.set(approvedHooks, forKey: "approvedCodexHooks") }
    }
    var codexNeedsApproval: Bool {
        connectedApps.contains(.codex) && approvedHooks != AgentHooks(.codex).fingerprint
    }

    private var output: LEDProgram {
        guard isOn, !connectedApps.isEmpty else { return .off(ledCount: ledCount) }
        return SessionLights.program(
            for: statuses, dividedBy: division, ledCount: ledCount, brightness: Int(brightness.rounded()))
    }

    // The device

    var keepsAwake = true
    /// The latest error, until something works again.
    private(set) var problem: String?

    @ObservationIgnored private let io = DeviceIO()
    /// The last program sent, or nil while it's unknown what the device shows.
    private var running: LEDProgram?
    @ObservationIgnored private var runningSince = ContinuousClock.now
    /// The same as on the device.
    var previewPixels: [RGB] {
        (running ?? .off(ledCount: ledCount)).pixels(at: runningSince.duration(to: .now) / .milliseconds(1))
    }
    /// Whether the lights change by themselves.
    var isAnimating: Bool { running?.isStill == false }
    @ObservationIgnored private var queued: LEDProgram?
    @ObservationIgnored private var isSending = false
    /// Without this, macOS slows the app down while its windows are hidden, and the lights lag behind.
    @ObservationIgnored private let activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Showing sessions on the lights")

    /// Everything here runs for as long as the app does, with or without windows.
    init() {
        updateHooks()
        Task { await refreshDevices() }
        Task { await keepAwake() }
        Task { await followSessions() }
        Task { await updateSessions() }
        Task { await followCameraActivity() }
        Task {
            let changes = NotificationCenter.default.notifications(named: NSApplication.didChangeScreenParametersNotification)
            for await _ in changes.map({ _ in }) { notch = NSScreen.notch }
        }
        let changes = [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didWakeNotification,
        ]
        for name in changes {
            Task {
                for await _ in NSWorkspace.shared.notificationCenter.notifications(named: name).map({ _ in }) {
                    await refreshDevices()
                    // The device may have lost power while the Mac slept.
                    if name == NSWorkspace.didWakeNotification { await refreshStatus() }
                }
            }
        }
    }

    /// The device would otherwise go on showing sessions that nobody follows any more.
    func prepareToQuit() async {
        guard !connectedApps.isEmpty, running != nil, let device else { return }
        queued = nil
        _ = try? await io.write(.off(ledCount: device.ledCount), to: device)
    }

    // MARK: - Sessions

    func setConnected(_ app: AgentApp, _ connects: Bool) {
        let hooks = AgentHooks(app)
        do {
            if connects { try hooks.install() } else { try hooks.remove() }
        } catch {
            problem = "Couldn't change the \(app.name) settings: \(error.localizedDescription)"
        }
        checkHooks()
    }

    /// Someone may have edited the settings in the meantime.
    func checkHooks() {
        availableApps = AgentApp.allCases.filter(\.isAvailable)
        let installed = Set(availableApps.filter { AgentHooks($0).isInstalled })
        guard installed != connectedApps else { return }
        connectedApps = installed
        changeSessions { sessions in
            for app in AgentApp.allCases where !installed.contains(app) { sessions.removeAll(from: app) }
        }
    }

    /// Hooks that an earlier version installed may be outdated.
    private func updateHooks() {
        checkHooks()
        for app in connectedApps { setConnected(app, true) }
    }

    private func followSessions() async {
        do {
            for await event in try HookListener.events() where connectedApps.contains(event.app) {
                if event.app == .codex, codexNeedsApproval { approvedHooks = AgentHooks(.codex).fingerprint }
                changeSessions { $0.apply(event) }
            }
        } catch {
            problem = "Couldn't listen for sessions: \(error.localizedDescription)"
        }
    }

    /// Some states change just because time passes.
    private func updateSessions() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            changeSessions { $0.removeStale() }
        }
    }

    /// There is nothing that tells about it, so this has to look all the time. It only takes a moment.
    private func followCameraActivity() async {
        var lastLook = ContinuousClock.now
        while !Task.isCancelled {
            guard !notchSessions.isEmpty else {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            // Follows it while it grows or shrinks.
            var isMoving: Bool { lastCameraChange.duration(to: .now) < .milliseconds(400) }
            if isMoving || lastLook.duration(to: .now) > .milliseconds(500) || notch?.isShowing(cameraActivity) == false {
                updateCameraActivity()
                lastLook = .now
            }
            try? await Task.sleep(for: .milliseconds(isMoving ? 16 : 100), tolerance: .milliseconds(isMoving ? 0 : 20))
        }
    }

    func updateCameraActivity() {
        let latest = notch?.activity ?? .none
        guard latest != cameraActivity else { return }
        // `CameraHover` does what the pointer does to it, until it's back to normal.
        let isHovered = pointerOnCamera != nil || lastHover.duration(to: .now) < .milliseconds(600)
        // While it really changes, that is in every look.
        let isSettled = lastCameraChange.duration(to: .now) > .milliseconds(100)
        if isHovered, isSettled, latest.isSame(as: cameraActivity) { return }
        cameraActivity = latest
        lastCameraChange = .now
    }

    private func changeSessions(_ change: (inout SessionBoard) -> Void) {
        change(&sessions)
        let new = sessions.statuses()
        let latest = sessions.news(of: highlight.states, lasting: highlight.duration)
        if latest != news { news = latest }
        let list = sessions.byUrgency()
        if list != entries { entries = list }
        guard new != statuses else { return }
        // Nobody looked while there was nothing to show.
        if statuses.isEmpty { updateCameraActivity() }
        statuses = new
        notchSample = nil
        updateLights()
    }

    func open(_ session: SessionAddress) {
        Task { await SessionOpener.open(session) }
    }

    /// Shows for a moment what the notch looks like when a session changes to a state.
    private func showNotchSample(of state: SessionState = .waiting, isNews: Bool = true) {
        updateCameraActivity()
        let isNews = isNews && highlight.isOn && highlight.states.contains(state)
        notchSample = [
            NotchSession(status: SessionStatus(.working)),
            NotchSession(status: SessionStatus(state), changed: isNews ? .now : nil),
            NotchSession(status: SessionStatus(.done)),
        ]
        notchSampleEnd?.cancel()
        notchSampleEnd = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { notchSample = nil }
        }
    }

    // MARK: - Devices

    private func refreshDevices() async {
        devices = await io.connectedDevices()
        // Stay on the current device for as long as it's there.
        if device == nil { select(devices.first?.id) }
    }

    func select(_ id: Device.ID?) {
        guard id != selectedID else { return }
        selectedID = id
        deviceChanged()
    }

    private func deviceChanged() {
        // What the new device is showing is unknown, so the preview starts dark.
        running = nil
        problem = nil
        if !connectedApps.isEmpty { updateLights() }
    }

    /// Reads the status now and then. The read itself is what keeps the card reader powered.
    private func keepAwake() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(45))
            if keepsAwake { await refreshStatus() }
        }
    }

    private func refreshStatus() async {
        guard let device else { return }
        do {
            let status = try await io.status(of: device)
            guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
            devices[index].status = status
            problem = nil
            // If it lost power, it went back to its startup animation.
            if let before = device.status.uptime, let now = status.uptime, now < before, let running { enqueue(running) }
        } catch {
            problem = "Couldn't read the status: \(error.localizedDescription)"
        }
    }

    func eject() async {
        guard let device else { return }
        do {
            try await FileManager.default.unmountVolume(at: device.root, options: .allPartitionsAndEjectDisk)
        } catch {
            problem = "Couldn't eject: \(error.localizedDescription)"
        }
    }

    // MARK: - Programs

    private func updateLights() {
        let program = output
        if program != queued ?? running { enqueue(program) }
    }

    /// Only the newest program matters, so anything still waiting is replaced.
    private func enqueue(_ program: LEDProgram) {
        queued = program
        guard !isSending else { return }
        isSending = true
        Task {
            while let program = queued {
                queued = nil
                await write(program)
                // A steady pace is smoother than bursts, and faster than a frame gains nothing.
                try? await Task.sleep(for: .milliseconds(16))
            }
            isSending = false
        }
    }

    private func write(_ program: LEDProgram) async {
        running = program
        runningSince = .now
        guard let device else { return }
        do {
            try await io.write(program, to: device)
            problem = nil
        } catch {
            problem = "Couldn't write: \(error.localizedDescription)"
        }
    }
}
