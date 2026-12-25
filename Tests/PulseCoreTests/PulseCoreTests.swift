import Foundation
import Testing
@testable import PulseCore

@MainActor
struct LEDProgramTests {
    /// The longest text any control can produce has to stay within what the firmware accepts.
    @Test(arguments: Effect.allCases, [2, 8])
    func effectsAreValidAtEverySetting(effect: Effect, ledCount: Int) {
        let engine = LEDEngine(ledCount: ledCount)
        for period in [0.2, 0.5, 1.6, 9.999, 20] {
            for brightness in [0, 128, 255] {
                let program = effect.program(
                    color: RGB(255, 58, 0), period: period, ledCount: ledCount, brightness: brightness)
                #expect(program.utf8.count <= LEDProgram.maxBytes)
                #expect(engine.run(program, at: 0) == nil, "\(program)")
            }
        }
    }

    @Test func stillShowsEachColor() {
        let engine = LEDEngine(ledCount: 8)
        let colors = (0..<8).map { RGB(hue: Double($0) / 8) }
        #expect(engine.run(LEDProgram.still(colors), at: 0) == nil)
        #expect(engine.pixels(at: 100) == colors)
    }

    @Test func levelLightsTheLastLEDPartly() {
        #expect(LEDProgram.level(0.75, color: RGB(200, 0, 0), ledCount: 2) == "#C80000 #640000")
        #expect(LEDProgram.level(0, color: RGB(200, 0, 0), ledCount: 2) == "#000000 #000000")
        #expect(LEDProgram.level(1, color: RGB(200, 0, 0), ledCount: 2) == "#C80000 #C80000")
    }

    @Test func tellsStillProgramsFromMovingOnes() {
        #expect(LEDProgram.isStill("off"))
        #expect(LEDProgram.isStill(LEDProgram.still([RGB(255, 0, 0), .black], brightness: 9)))
        #expect(!LEDProgram.isStill("#ff0000 1s"))
        #expect(!Effect.allCases.contains { LEDProgram.isStill($0.program(color: .black, period: 1, ledCount: 8)) })
    }

    @Test func waveMovesFromFirstToLast() {
        let engine = LEDEngine(ledCount: 8)
        engine.run(Effect.wave.program(color: RGB(255, 0, 0), period: 1.6, ledCount: 8), at: 0)
        let early = engine.pixels(at: 400)
        let late = engine.pixels(at: 1300)
        #expect(early[0].red > early[7].red)
        #expect(late[7].red > late[0].red)
    }
}

@MainActor
struct LEDEngineTests {
    @Test func reportsWhereAProgramIsWrong() {
        let engine = LEDEngine(ledCount: 8)
        #expect(engine.run("off\n#zz0000", at: 0)?.line == 2)
        #expect(engine.run("#ff0000 banana", at: 0)?.column == 9)
        #expect(engine.run("brightness 999", at: 0)?.message.contains("255") == true)
    }

    @Test func enforcesFirmwareLimits() {
        let engine = LEDEngine(ledCount: 8)
        #expect(engine.run(String(repeating: "; comment\n", count: 60), at: 0) != nil)
        #expect(engine.run(Array(repeating: "off", count: 21).joined(separator: "\n"), at: 0) != nil)
        #expect(engine.run(Array(repeating: "off", count: 20).joined(separator: "\n"), at: 0) == nil)
    }

    @Test func fadesOverTime() {
        let engine = LEDEngine(ledCount: 2)
        engine.run("#ff0000 1s linear", at: 0)
        #expect(engine.pixels(at: 0).first == .black)
        #expect(abs(Int(engine.pixels(at: 500)[0].red) - 127) <= 2)
        #expect(engine.pixels(at: 1000).first == RGB(255, 0, 0))
    }
}

struct DeviceTests {
    private func makeVolume(leds: Bool = true, status: String? = nil) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "PulseLabTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if leds { try Data("off, but much longer than what replaces it".utf8).write(to: root.appending(path: "LEDS.LED")) }
        if let status { try Data(status.utf8).write(to: root.appending(path: "STATUS.TXT")) }
        return root
    }

    @Test func recognizesAPro() throws {
        let root = try makeVolume(status: "release_version 1.1.0\nserial SPP-000001\nuptime_ms 40002\ntemp_c 26.7\n\0\0\0")
        defer { try? FileManager.default.removeItem(at: root) }
        let device = try #require(DeviceIO.devices(in: [root]).first)
        #expect(device.model == "SidePulse Pro")
        #expect(device.ledCount == 8)
        #expect(device.status.firmware == "1.1.0")
        #expect(device.status.serial == "SPP-000001")
        #expect(device.status.celsius == 26.7)
        #expect(device.status.uptime == .milliseconds(40002))
    }

    @Test func recognizesADot() throws {
        let root = try makeVolume(status: "app_version 1.1.14\nserial SPD-000001\n")
        defer { try? FileManager.default.removeItem(at: root) }
        let device = try #require(DeviceIO.devices(in: [root]).first)
        #expect(device.model == "SidePulse Dot")
        #expect(device.ledCount == 2)
    }

    @Test func ignoresOtherVolumes() throws {
        let root = try makeVolume(leds: false)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(DeviceIO.devices(in: [root]).isEmpty)
    }

    @Test func writeReplacesTheWholeProgram() async throws {
        let root = try makeVolume()
        defer { try? FileManager.default.removeItem(at: root) }
        let device = try #require(DeviceIO.devices(in: [root]).first)
        try await DeviceIO().write("#ff0000", to: device)
        #expect(try String(contentsOf: device.ledsFile, encoding: .utf8) == "#ff0000")
    }

    @Test func writingToAnEjectedDeviceFailsWithoutCreatingFiles() async throws {
        let root = try makeVolume()
        let device = try #require(DeviceIO.devices(in: [root]).first)
        try FileManager.default.removeItem(at: root)
        await #expect(throws: POSIXError.self) { try await DeviceIO().write("off", to: device) }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
}

struct CameraActivityTests {
    private let camera = CGRect(x: 997.5, y: 1300, width: 69, height: 37.5)

    private func activity(claimed: [CGRect]) -> CameraActivity {
        CameraActivity(camera: camera, top: 1347) { point in claimed.contains { $0.contains(point) } }
    }

    private func area(_ left: CGFloat, _ right: CGFloat, height: CGFloat = 47) -> CGRect {
        CGRect(x: left, y: 1347 - height, width: right - left, height: height)
    }

    @Test func theCameraAloneIsNone() {
        #expect(activity(claimed: [area(997, 1067.75)]) == .none)
        #expect(activity(claimed: []) == .none)
        // Some other window that covers the menu bar or the whole screen.
        #expect(activity(claimed: [area(0, 2064)]) == .none)
        #expect(activity(claimed: [area(0, 2064, height: 1347)]) == .none)
    }

    /// The largest that macOS 27.3 claimed while a real pointer was on the camera.
    @Test func thePillGrowsUnderThePointerWithoutAnActivity() {
        #expect(activity(claimed: [area(1032 - 42.5, 1032 + 43, height: 51.75)]) == .none)
    }

    /// What macOS 27.3 claimed for a notice without a pointer, and with one at its left and right end.
    @Test func thePointerDoesNotChangeAnActivity() {
        let resting = activity(claimed: [area(1032 - 67.5, 1032 + 61)])
        let hovered = [
            activity(claimed: [area(1032 - 71.5, 1032 + 63, height: 49.75)]),
            activity(claimed: [area(1032 - 69.5, 1032 + 66, height: 49.75)]),
        ]
        for hovered in hovered { #expect(hovered != resting && hovered.isSame(as: resting)) }
        // Something else in it, nothing, and open.
        #expect(!activity(claimed: [area(1032 - 67.5, 1032 + 76)]).isSame(as: resting))
        #expect(!CameraActivity.none.isSame(as: resting))
        #expect(!CameraActivity.expanded.isSame(as: resting))
    }

    @Test func aQuickLookNoticesChanges() {
        let shapes: [[CGRect]] = [
            [area(997, 1067.5)], [area(1032 - 67.5, 1032 + 61)], [area(958, 1103)], [area(1032 - 140, 1032 + 140, height: 164)],
        ]
        for (index, shown) in shapes.enumerated() {
            let last = activity(claimed: shown)
            for (other, claimed) in shapes.enumerated() {
                let isCurrent = last.isCurrent(camera: camera) { point in claimed.contains { $0.contains(point) } }
                // The second and third are similar, but not the same.
                #expect(isCurrent == (index == other), "\(index) \(other)")
            }
        }
        // Not the pointer.
        let hovered = area(1032 - 42.5, 1032 + 43, height: 51.75)
        #expect(CameraActivity.none.isCurrent(camera: camera) { hovered.contains($0) })
        let swollen = area(1032 - 71.5, 1032 + 66, height: 49.75)
        #expect(activity(claimed: shapes[1]).isCurrent(camera: camera) { swollen.contains($0) })
    }

    /// The sizes are from macOS 27.3 while music played.
    @Test func findsTheVisiblePill() throws {
        guard case .compact(let pill) = activity(claimed: [area(958, 1103)]) else { throw CancellationError() }
        #expect(abs(pill.minX - 955.5) <= 0.5 && abs(pill.maxX - 1104.5) <= 1)
        #expect(pill.minY == 1297.5 && pill.maxY == 1342)
    }

    @Test func includesASecondOneNextToIt() throws {
        guard case .compact(let pill) = activity(claimed: [area(958, 1103), area(1112, 1150)]) else { throw CancellationError() }
        #expect(abs(pill.maxX - 1152.5) <= 1)
    }

    @Test func noticesWhenItOpens() {
        #expect(activity(claimed: [area(860, 1204, height: 160)]) == .expanded)
    }
}

@MainActor
struct SessionMotionTests {
    @Test(arguments: SessionState.allCases)
    func repeatsSmoothly(state: SessionState) {
        let levels = SessionMotion(state).levels
        #expect(levels.allSatisfy { (0...1.01).contains($0) })
        // The end of a loop leads into its start, without a jump or a dark moment.
        #expect(abs(levels.first! - levels.last!) < 0.05)
        #expect(levels.min()! > 0.1)
    }

    @Test func movesLikeTheDevice() {
        #expect(SessionMotion(.done).levels == [1])
        #expect(SessionMotion(.error).levels == [1])

        // The next session on the device is half a loop ahead, which is how the notch shows it.
        for state in [SessionState.working, .waiting] {
            let levels = SessionMotion(state).levels
            #expect(levels[20] > 0.95 && levels[0] < 0.3)
            let engine = LEDEngine(ledCount: 8)
            engine.run(SessionLights.program(for: [SessionStatus(state), SessionStatus(state)], ledCount: 8), at: 0)
            for step in 0..<40 {
                let level = engine.pixels(at: 2000 + step * 50)[7].peak / state.color.peak
                #expect(abs(level - levels[(step + 20) % 40]) < 0.05)
            }
        }
    }
}
