import Foundation

/// Receives hook events over a socket file, which only this user can reach.
public enum HookListener {
    public static let defaultSocket = URL.applicationSupportDirectory.appending(path: "PulseLab/hooks.sock")

    /// Events arrive for as long as the stream is being read.
    public static func events(at socket: URL = defaultSocket) throws -> AsyncStream<HookEvent> {
        let listener = try listen(at: socket)
        let (events, continuation) = AsyncStream.makeStream(of: HookEvent.self)
        let source = DispatchSource.makeReadSource(
            fileDescriptor: listener, queue: DispatchQueue(label: "PulseLab.HookListener"))
        source.setEventHandler {
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { return }
            defer { close(connection) }
            if let event = try? JSONDecoder().decode(HookEvent.self, from: readLine(from: connection)) {
                continuation.yield(event)
            }
        }
        source.setCancelHandler {
            close(listener)
            unlink(socket.path)
        }
        continuation.onTermination = { _ in source.cancel() }
        source.activate()
        return events
    }

    private static func listen(at socket: URL) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socket.path.utf8)
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }

        try FileManager.default.createDirectory(
            at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A crash leaves the file behind, and binding to an existing one fails.
        unlink(socket.path)

        let listener = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { throw POSIXError.current }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, chmod(socket.path, 0o600) == 0, Darwin.listen(listener, 32) == 0 else {
            let error = POSIXError.current
            close(listener)
            throw error
        }
        return listener
    }

    /// Reads up to the first line break. The limits keep a stuck sender from blocking the others.
    private static func readLine(from connection: Int32) -> Data {
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while line.count < 64 * 1024, line.last != UInt8(ascii: "\n") {
            let count = read(connection, &buffer, buffer.count)
            guard count > 0 else { break }
            line.append(contentsOf: buffer.prefix(count))
        }
        return line
    }
}
