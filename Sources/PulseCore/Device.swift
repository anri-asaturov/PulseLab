import Foundation

/// The facts a device publishes in its STATUS.TXT file, one "name value" pair per line.
public struct DeviceStatus: Hashable, Sendable {
    public let fields: [String: String]

    public init(text: String) {
        var fields: [String: String] = [:]
        for line in text.replacingOccurrences(of: "\0", with: "").split(whereSeparator: \.isNewline) {
            let pair = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            if pair.count == 2 { fields[String(pair[0])] = String(pair[1]) }
        }
        self.fields = fields
    }

    /// Only the Dot has an app_version; the Pro calls it release_version.
    public var isDot: Bool { fields["app_version"] != nil }
    public var firmware: String? { fields["app_version"] ?? fields["release_version"] }
    public var serial: String? { fields["serial"] }
    public var celsius: Double? { fields["temp_c"].flatMap(Double.init) }
    /// Time since the device was powered, which restarts when the card reader cuts its power.
    public var uptime: Duration? { fields["uptime_ms"].flatMap(Int.init).map { .milliseconds($0) } }
}

/// A mounted SidePulse drive.
public struct Device: Identifiable, Hashable, Sendable {
    public let root: URL
    public var status: DeviceStatus

    public init(root: URL, status: DeviceStatus) {
        self.root = root
        self.status = status
    }

    public var id: URL { root }
    public var isDot: Bool { status.isDot || root.lastPathComponent.lowercased().contains("dot") }
    public var model: String { isDot ? "SidePulse Dot" : "SidePulse Pro" }
    public var ledCount: Int { isDot ? 2 : 8 }

    var ledsFile: URL { root.appending(path: Self.ledsFileName) }
    var statusFile: URL { root.appending(path: "STATUS.TXT") }
    static let ledsFileName = "LEDS.LED"
}

/// Talks to devices through their files, on one queue so that writes never overlap.
public struct DeviceIO: Sendable {
    private let queue = DispatchQueue(label: "PulseLab.DeviceIO", qos: .userInitiated)

    public init() {}

    public func connectedDevices() async -> [Device] {
        await perform { Self.devices(in: Self.smallVolumes()) }
    }

    /// Writes the program and returns once it has reached the device.
    @discardableResult
    public func write(_ program: String, to device: Device) async throws -> Duration {
        try await perform { Result { try Self.write(program, to: device.ledsFile) } }.get()
    }

    /// Reads from the hardware rather than the disk cache. This also counts as activity, which
    /// stops the Mac's card reader from powering the device down after three idle minutes.
    public func status(of device: Device) async throws -> DeviceStatus {
        try await perform { Result { DeviceStatus(text: try Self.readUncached(device.statusFile)) } }.get()
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - Files

    /// Both devices are drives of a few hundred kilobytes. Checking the size first means other
    /// disks are never opened.
    private static func smallVolumes() -> [URL] {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeTotalCapacityKey], options: [.skipHiddenVolumes]) ?? []
        return volumes.filter { volume in
            let capacity = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity
            return capacity.map { $0 > 0 && $0 < 2_000_000 } ?? false
        }
    }

    static func devices(in volumes: [URL]) -> [Device] {
        volumes.compactMap { root in
            var device = Device(root: root, status: DeviceStatus(text: ""))
            guard FileManager.default.fileExists(atPath: device.ledsFile.path) else { return nil }
            if let text = try? readUncached(device.statusFile) { device.status = DeviceStatus(text: text) }
            return device
        }
    }

    /// Overwrites the file in place. An atomic save would swap in a new file, which costs this tiny
    /// drive extra writes. Not creating a missing file avoids littering /Volumes after an eject.
    static func write(_ program: String, to file: URL) throws -> Duration {
        let clock = ContinuousClock()
        let start = clock.now
        let descriptor = open(file.path, O_WRONLY | O_TRUNC)
        guard descriptor >= 0 else { throw POSIXError.current }
        defer { close(descriptor) }

        var remaining = Array(program.utf8)[...]
        while !remaining.isEmpty {
            let count = remaining.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw POSIXError.current }
            remaining = remaining.dropFirst(count)
        }
        guard fsync(descriptor) == 0 else { throw POSIXError.current }
        return clock.now - start
    }

    static func readUncached(_ file: URL, maxBytes: Int = 4096) throws -> String {
        let descriptor = open(file.path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError.current }
        defer { close(descriptor) }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        _ = fcntl(descriptor, F_RDAHEAD, 0)

        // F_NOCACHE doesn't drop pages that are already cached, so invalidate those as well.
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw POSIXError.current }
        let size = Int(info.st_size)
        if size > 0, let map = mmap(nil, size, PROT_READ, MAP_SHARED, descriptor, 0), map != MAP_FAILED {
            msync(map, size, MS_INVALIDATE)
            munmap(map, size)
        }

        // Uncached reads need a page-aligned buffer.
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: maxBytes, alignment: Int(getpagesize()))
        defer { buffer.deallocate() }
        let count = pread(descriptor, buffer.baseAddress, maxBytes, 0)
        guard count >= 0 else { throw POSIXError.current }
        return String(decoding: buffer.prefix(count), as: UTF8.self)
    }
}

extension POSIXError {
    /// The error of the last system call.
    static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
