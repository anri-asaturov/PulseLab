import AppKit
import PulseCore

/// What the process that runs a session tells about it.
enum SessionProcess {
    /// The app that a process belongs to: the closest of its parents that has a Dock icon.
    static func app(of pid: Int32) -> NSRunningApplication? {
        var pid = pid
        while pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            pid = parent(of: pid)
        }
        return nil
    }

    /// The project it works on. Apps that run all sessions in one process don't tell.
    static func project(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let folder = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return projectName(of: folder)
    }

    /// Unlike other ways to ask, this also works for processes of other users. Terminal starts its shells
    /// with one of those.
    private static func parent(of pid: Int32) -> Int32 {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return 0 }
        return info.kp_eproc.e_ppid
    }
}
