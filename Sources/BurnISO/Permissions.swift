import AppKit

/// Writing raw disk images (Linux mode) requires Full Disk Access on current macOS.
/// macOS never prompts for it: the user has to switch it on once in System Settings.
/// Windows mode copies ordinary files and doesn't need it.
enum Permissions {
    /// Probes a file that only apps with Full Disk Access may open: the user's own TCC database.
    /// It's owned by the user, so a failed open can only mean TCC said no.
    static var hasFullDiskAccess: Bool {
        let probes = [
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
        ]
        for path in probes where FileManager.default.fileExists(atPath: path) {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            return errno != EPERM
        }
        return true   // can't tell, so don't nag; the write itself will report a real problem
    }

    /// Opens Privacy & Security → Full Disk Access and shows BurnISO in Finder,
    /// so it can be dragged into the list or picked with the + button.
    static func openFullDiskAccessSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy",
        ]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { break }
        }
        if Bundle.main.bundleIdentifier != nil {
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        }
    }
}
