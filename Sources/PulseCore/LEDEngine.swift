import Foundation
import JavaScriptCore

/// Why the firmware would refuse a program.
public struct ProgramIssue: Error, Hashable, Sendable {
    public let message: String
    /// 1-based, or nil when the problem isn't tied to a line.
    public let line: Int?
    public let column: Int?

    public var description: String {
        guard let line else { return message }
        return "Line \(line): \(message)"
    }
}

/// Runs the LED engine from SidePulse's own firmware, compiled to WebAssembly by its authors.
///
/// The hardware doesn't report bad programs, it only blinks red. Running the same engine here
/// gives real error messages and a preview that matches the device. The module has no imports,
/// so it can't reach anything outside its own memory.
@MainActor
public final class LEDEngine {
    public let ledCount: Int
    private let module: JSValue
    private let start = ContinuousClock.now

    public init(ledCount: Int) {
        self.ledCount = ledCount
        module = Self.instantiate()
        module.invokeMethod("reset", withArguments: [ledCount, 0])
    }

    /// Starts `program` from the colors currently showing, like the device does.
    @discardableResult
    public func run(_ program: String) -> ProgramIssue? {
        run(program, at: now)
    }

    /// The color of each LED at this moment.
    public func pixels() -> [RGB] {
        pixels(at: now)
    }

    // Explicit times, in milliseconds since the engine was created, keep tests deterministic.

    @discardableResult
    func run(_ program: String, at time: Int) -> ProgramIssue? {
        let bytes = Array(program.utf8)
        let packed = module.invokeMethod("parse", withArguments: [ledCount, bytes, time])?.toUInt32() ?? 0
        return Self.issue(packed)
    }

    func pixels(at time: Int) -> [RGB] {
        let bytes = module.invokeMethod("step", withArguments: [ledCount, time])?.toArray() as? [NSNumber] ?? []
        return stride(from: 0, to: bytes.count - bytes.count % 3, by: 3).map {
            RGB(bytes[$0].uint8Value, bytes[$0 + 1].uint8Value, bytes[$0 + 2].uint8Value)
        }
    }

    private var now: Int {
        let elapsed = (ContinuousClock.now - start).components
        return Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)
    }

    /// The result packs success, error code, line and column into one byte each.
    private static func issue(_ packed: UInt32) -> ProgramIssue? {
        guard packed & 1 == 0 else { return nil }
        let line = Int(packed >> 16 & 0xFF)
        let column = Int(packed >> 24 & 0xFF)
        let message = switch packed >> 8 & 0xFF {
        case 2: "The program is longer than \(LEDProgram.maxBytes) bytes."
        case 3, 4: "The program has more than \(LEDProgram.maxLines) lines."
        case 6: "Colors look like #FF8800."
        case 7: "This isn't a valid LED number."
        case 8: "Expected a time like 500ms or 1.5s, or an easing like pulse."
        case 9: "Brightness goes from 0 to 255."
        case 10: "Repeat takes a whole number, or nothing to loop forever."
        case 11: "There is something extra at the end."
        default: "This isn't a valid instruction."
        }
        return ProgramIssue(message: message, line: line > 0 ? line : nil, column: line > 0 ? column : nil)
    }

    private static func instantiate() -> JSValue {
        let context = JSContext()!
        let factory = context.evaluateScript("""
            (function (bytes) {
              const engine = new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(bytes)), {}).exports;
              return {
                reset(count, time) { engine.sdled_reset(count, time); },
                parse(count, text, time) {
                  const input = new Uint8Array(engine.memory.buffer, engine.sdled_input_ptr(), \(LEDProgram.maxBytes));
                  input.fill(0);
                  input.set(text.slice(0, input.length));
                  return engine.sdled_parse(count, Math.min(text.length, input.length + 1), time) >>> 0;
                },
                step(count, time) {
                  engine.sdled_step(count, time);
                  return Array.from(new Uint8Array(engine.memory.buffer, engine.sdled_output_ptr(), count * 3));
                }
              };
            })
            """)
        let module = factory?.call(withArguments: [PackageResources.sdled_wasm])
        // The module ships inside the app, so failing to load it is a build mistake.
        precondition(module?.isObject == true, "LED engine failed to load: \(context.exception?.toString() ?? "unknown")")
        return module!
    }
}
