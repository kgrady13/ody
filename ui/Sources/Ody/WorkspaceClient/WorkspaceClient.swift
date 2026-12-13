import AppKit

/// Arc's `WorkspaceClient`, cut to what the import needs.
enum WorkspaceClient {
    /// Arc's `isApplicationRunningPublisher`: whether an app with this bundle identifier runs, now and each time
    /// the answer may have changed.
    @MainActor
    static func isApplicationRunning(_ bundleID: String) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let observation = NSWorkspace.shared.observe(\.runningApplications, options: .initial) { workspace, _ in
                continuation.yield(workspace.runningApplications.contains { $0.bundleIdentifier == bundleID })
            }
            continuation.onTermination = { _ in observation.invalidate() }
        }
    }
}
