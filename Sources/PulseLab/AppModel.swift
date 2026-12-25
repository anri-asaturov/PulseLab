import AppKit
import Observation
import PulseCore

/// The manual controls in the Debug window, and the program they produce.
struct Controls {
    enum Mode: String, CaseIterable, Identifiable {
        case colors, effect, level
        var id: Self { self }
    }

    var mode = Mode.effect
    var color = RGB(255, 58, 0)
    /// One color per LED, for the colors mode.
    var pixels = (0..<8).map { RGB(hue: Double($0) / 8) }
    var effect = Effect.wave
    var period = 1.6
    var level = 0.6

    func program(ledCount: Int, brightness: Int) -> String {
        switch mode {
        case .colors:
            LEDProgram.still(Array(pixels.prefix(ledCount)), brightness: brightness)
        case .effect:
            effect.program(color: color, period: period, ledCount: ledCount, brightness: brightness)
        case .level:
            LEDProgram.level(level, color: color, ledCount: ledCount, brightness: brightness)
        }
    }
}

struct LogEntry: Identifiable {
    enum Kind { case info, error }

    let id = UUID()
    var date = Date.now
    var kind = Kind.info
    var text: String
    /// How many writes this entry stands for. Dragging a slider sends dozens.
    var writes = 0
}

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
            if manualProgram != nil { sendControls() } else { updateLights() }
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
            if statuses.isEmpty || manualProgram != nil { showNotchSample() } else { notchSample = nil }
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
    /// What to show there instead while the Debug window controls the lights: the same as the device.
    var notchPixels: [RGB]? {
        isOn && notchStyle != nil && notchSample == nil && manualProgram != nil ? previewPixels : nil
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
    /// A program from the Debug window. It stays until a session changes.
    private var manualProgram: String?

    private var output: String {
        guard isOn else { return LEDProgram.off }
        if let manualProgram { return manualProgram }
        guard !connectedApps.isEmpty else { return LEDProgram.off }
        return SessionLights.program(
            for: statuses, dividedBy: division, ledCount: ledCount, brightness: Int(brightness.rounded()))
    }

    // Manual control, in the Debug window

    /// Changes go to the device right away.
    var controls = Controls() {
        didSet { sendControls() }
    }
    /// The LEDs that the colors mode paints. Empty means all of them.
    var selectedLEDs: Set<Int> = []

    /// Follows the controls, and can also be edited by hand and sent.
    var programText = "" {
        didSet { issue = validator.run(programText) }
    }
    private(set) var issue: ProgramIssue?
    var canSend: Bool {
        issue == nil && !isMeasuring && !programText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // The device

    var keepsAwake = true
    private(set) var isMeasuring = false
    private(set) var log: [LogEntry] = []
    /// The latest error, until something works again.
    private(set) var problem: String?

    /// Plays the same program as the device.
    @ObservationIgnored private var preview = LEDEngine(ledCount: 8)
    var previewPixels: [RGB] {
        // The engine can't be observed, so this makes views notice a new program.
        _ = running
        return preview.pixels()
    }
    @ObservationIgnored private var validator = LEDEngine(ledCount: 8)
    @ObservationIgnored private let io = DeviceIO()
    /// The last program sent, or nil while it's unknown what the device shows.
    private var running: String?
    /// Whether the lights change by themselves.
    var isAnimating: Bool { running.map { !LEDProgram.isStill($0) } ?? false }
    @ObservationIgnored private var queued: String?
    @ObservationIgnored private var isSending = false
    /// Without this, macOS slows the app down while its windows are hidden, and the lights lag behind.
    @ObservationIgnored private let activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Showing sessions on the lights")

    /// Everything here runs for as long as the app does, with or without windows.
    init() {
        programText = controlsProgram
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
        guard !connectedApps.isEmpty, manualProgram == nil, running != nil, let device else { return }
        queued = nil
        _ = try? await io.write(LEDProgram.off, to: device)
    }

    // MARK: - Sessions

    func setConnected(_ app: AgentApp, _ connects: Bool) {
        let hooks = AgentHooks(app)
        do {
            if connects { try hooks.install() } else { try hooks.remove() }
        } catch {
            record("Couldn't change the \(app.name) settings: \(error.localizedDescription)", kind: .error)
        }
        checkHooks()
    }

    /// Someone may have edited the settings in the meantime.
    func checkHooks() {
        availableApps = AgentApp.allCases.filter(\.isAvailable)
        let installed = Set(availableApps.filter { AgentHooks($0).isInstalled })
        for app in installed.symmetricDifference(connectedApps).sorted(by: { $0.name < $1.name }) {
            record(installed.contains(app) ? "Following \(app.name)" : "Stopped following \(app.name)")
        }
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
            record("Couldn't listen for sessions: \(error.localizedDescription)", kind: .error)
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
            guard !notchSessions.isEmpty || notchPixels != nil else {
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
        let names = statuses.map { $0.isOverdue ? "\($0.state) for long" : "\($0.state)" }
        record("Sessions: " + (names.isEmpty ? "none" : names.joined(separator: ", ")))
        manualProgram = nil
        updateLights()
    }

    func open(_ session: SessionAddress) {
        Task {
            do {
                try await SessionOpener.open(session)
                record("Opened a \(session.app.name) session")
            } catch {
                record("Couldn't open the \(session.app.name) session: \(error.localizedDescription)")
            }
        }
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
        let previous = devices
        devices = await io.connectedDevices()
        for device in previous where !devices.contains(where: { $0.id == device.id }) {
            record("\(device.model) disconnected")
        }
        for device in devices where !previous.contains(where: { $0.id == device.id }) {
            record("\(device.model) connected at \(device.root.path)")
        }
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
        manualProgram = nil
        problem = nil
        selectedLEDs = []
        if preview.ledCount != ledCount { validator = LEDEngine(ledCount: ledCount) }
        preview = LEDEngine(ledCount: ledCount)
        programText = controlsProgram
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
        guard let device, !isMeasuring else { return }
        do {
            let status = try await io.status(of: device)
            guard let index = devices.firstIndex(where: { $0.id == device.id }) else { return }
            devices[index].status = status
            problem = nil
            if let before = device.status.uptime, let now = status.uptime, now < before {
                // It lost power and went back to its startup animation.
                record("The device restarted")
                if let running { enqueue(running) }
            }
        } catch {
            record("Couldn't read the status: \(error.localizedDescription)", kind: .error)
        }
    }

    func eject() async {
        guard let device else { return }
        do {
            try await FileManager.default.unmountVolume(at: device.root, options: .allPartitionsAndEjectDisk)
        } catch {
            record("Couldn't eject: \(error.localizedDescription)", kind: .error)
        }
    }

    // MARK: - Programs

    /// Uses `color` for whatever the current mode colors.
    func pick(_ color: RGB) {
        var next = controls
        next.color = color
        if next.mode == .colors {
            for led in next.pixels.indices where selectedLEDs.isEmpty || selectedLEDs.contains(led) {
                next.pixels[led] = color
            }
        }
        controls = next
    }

    func send() {
        guard canSend else { return }
        manualProgram = programText
        isOn = true
        enqueue(programText)
    }

    private var controlsProgram: String {
        controls.program(ledCount: ledCount, brightness: Int(brightness.rounded()))
    }

    private func sendControls() {
        programText = controlsProgram
        send()
    }

    private func updateLights() {
        let program = output
        if program != queued ?? running { enqueue(program) }
    }

    /// Only the newest program matters, so anything still waiting is replaced.
    private func enqueue(_ program: String) {
        queued = program
        guard !isSending, !isMeasuring else { return }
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

    private func write(_ program: String) async {
        running = program
        preview.run(program)
        guard let device else { return }
        do {
            recordWrite(program, took: try await io.write(program, to: device))
        } catch {
            record("Couldn't write: \(error.localizedDescription)", kind: .error)
        }
    }

    /// Times a burst of writes, then goes back to what was showing.
    func measureWrites(count: Int = 60) async {
        guard let device, !isMeasuring else { return }
        isMeasuring = true
        do {
            var times: [Duration] = []
            for index in 0..<count {
                let pixels = (0..<ledCount).map { $0 == index % ledCount ? RGB(0, 40, 48) : .black }
                times.append(try await io.write(LEDProgram.still(pixels), to: device))
            }
            times.sort()
            record("\(count) writes: median \(times[count / 2].inMilliseconds), slowest \(times[count - 1].inMilliseconds)")
        } catch {
            record("The speed test stopped: \(error.localizedDescription)", kind: .error)
        }
        isMeasuring = false
        enqueue(queued ?? running ?? LEDProgram.off)
    }

    // MARK: - Activity

    private func record(_ text: String, kind: LogEntry.Kind = .info) {
        if kind == .error { problem = text }
        log.append(LogEntry(kind: kind, text: text))
        log.removeFirst(max(log.count - 200, 0))
    }

    private func recordWrite(_ program: String, took duration: Duration) {
        problem = nil
        if let last = log.last, last.writes > 0, Date.now.timeIntervalSince(last.date) < 1 {
            let writes = last.writes + 1
            log[log.count - 1].writes = writes
            log[log.count - 1].date = .now
            log[log.count - 1].text = "Sent \(writes) updates, the last in \(duration.inMilliseconds)"
        } else {
            record("Sent \(program.utf8.count) bytes in \(duration.inMilliseconds)")
            log[log.count - 1].writes = 1
        }
    }
}

extension Duration {
    var inMilliseconds: String {
        formatted(.units(allowed: [.milliseconds], width: .abbreviated, fractionalPart: .show(length: 1)))
    }
}
