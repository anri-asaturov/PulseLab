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

@MainActor
struct SessionMotionTests {
    @Test(arguments: SessionState.allCases)
    func repeatsSmoothly(state: SessionState) {
        let levels = SessionMotion(state).levels
        #expect(levels.allSatisfy { $0.count == 8 && $0.allSatisfy { (0...1.01).contains($0) } })
        // The end of a loop leads into its start, without a jump or a dark moment.
        #expect(zip(levels.first!, levels.last!).allSatisfy { abs($0 - $1) < 0.05 })
        #expect(levels.joined().min()! > 0.1)
    }

    @Test func movesLikeTheDevice() {
        #expect(SessionMotion(.done).levels == [Array(repeating: 1, count: 8)])
        #expect(SessionMotion(.error).levels.count == 1)

        // Work travels from the first light to the last. A question makes them all breathe together.
        let working = SessionMotion(.working).levels
        func brightest(_ light: Int) -> Int { working.indices.max { working[$0][light] < working[$1][light] }! }
        #expect(brightest(0) < brightest(4) && brightest(4) < brightest(7))
        #expect(SessionMotion(.waiting).levels.allSatisfy { Set($0).count == 1 })
    }
}
