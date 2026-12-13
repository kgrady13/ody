import AppKit

/// Arc's `FullDiskAccessAuthorizer`.
enum FullDiskAccessAuthorizer {
    /// Arc's probe, since macOS has no call for it: the first of these files that exists is read, and its bytes
    /// coming back mean access. None to read counts as no access.
    static var isAuthorized: Bool {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let files =
            ["Safari/CloudTabs.db", "Safari/Bookmarks.plist", "Application Support/com.apple.TCC/TCC.db"]
            .map { library.appendingPathComponent($0).path } + ["/Library/Preferences/com.apple.TimeMachine.plist"]
        guard let file = files.first(where: FileManager.default.fileExists(atPath:)) else { return false }
        return NSData(contentsOfFile: file) != nil
    }

    /// macOS has no request for Full Disk Access either: the user turns the app on in this pane.
    static func openSystemSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
