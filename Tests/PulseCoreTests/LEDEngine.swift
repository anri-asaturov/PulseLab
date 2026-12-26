import Foundation
import JavaScriptCore
@testable import PulseCore

/// The LED engine from SidePulse's own firmware, which its authors only publish as WebAssembly.
///
/// The device doesn't report bad programs, it only blinks red. Running the same engine here tells whether it
/// would accept a program, and what it would show.
@MainActor
final class LEDEngine {
    /// The firmware rejects anything longer.
    static let maxBytes = 512

    private let ledCount: Int
    private let module: JSValue

    init(ledCount: Int) {
        self.ledCount = ledCount
        module = Self.instantiate()
        module.invokeMethod("reset", withArguments: [ledCount, 0])
    }

    /// Starts a program from the colors currently showing, like the device does. Times are in milliseconds.
    /// - Returns: Whether it's valid.
    @discardableResult
    func run(_ text: String, at time: Int) -> Bool {
        let result = module.invokeMethod("parse", withArguments: [ledCount, Array(text.utf8), time])
        // The lowest bit is for success, and the others tell what is wrong.
        return result.map { $0.toUInt32() & 1 == 1 } ?? false
    }

    @discardableResult
    func run(_ program: LEDProgram, at time: Int) -> Bool { run(program.text, at: time) }

    func pixels(at time: Int) -> [RGB] {
        let bytes = module.invokeMethod("step", withArguments: [ledCount, time])?.toArray() as? [NSNumber] ?? []
        return stride(from: 0, to: bytes.count - bytes.count % 3, by: 3).map {
            RGB(bytes[$0].uint8Value, bytes[$0 + 1].uint8Value, bytes[$0 + 2].uint8Value)
        }
    }

    private static func instantiate() -> JSValue {
        let context = JSContext()!
        let factory = context.evaluateScript("""
            (function (bytes) {
              const engine = new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(bytes)), {}).exports;
              return {
                reset(count, time) { engine.sdled_reset(count, time); },
                parse(count, text, time) {
                  const input = new Uint8Array(engine.memory.buffer, engine.sdled_input_ptr(), \(maxBytes));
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
        precondition(module?.isObject == true, "LED engine failed to load: \(context.exception?.toString() ?? "unknown")")
        return module!
    }
}
