import Foundation

/// The name of the project that a session's folder belongs to, or nil if the folder isn't a project.
public func projectName(of folder: String, home: String = NSHomeDirectory()) -> String? {
    // Some apps run all sessions from / or the home folder, and Claude has folders for those without a
    // project in the Library.
    guard folder != "/", folder != home, !folder.hasPrefix(home + "/Library/") else { return nil }
    // Claude Code's copies of a project are inside of it.
    let project = folder.firstRange(of: "/.claude/worktrees/").map { folder[..<$0.lowerBound] } ?? folder[...]
    return project.split(separator: "/").last.map(String.init)
}
