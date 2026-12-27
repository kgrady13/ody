import AppKit

extension SoftwareUpdaterClient {
    /// Arcy's own: `scripts/stage.sh` leaves a finished build beside the checkout, and the banner offers it. Bundles
    /// built by hand name that place in their Info.plist; one without it never looks.
    @MainActor
    static func staged() -> SoftwareUpdaterClient? {
        guard let path = Bundle.main.object(forInfoDictionaryKey: "ArcyStagedBundle") as? String else { return nil }
        let (actions, continuation) = AsyncStream.makeStream(of: DelegateAction.self)
        let updater = StagedUpdater(staged: URL(fileURLWithPath: path), continuation: continuation)
        return SoftwareUpdaterClient(
            isDisabled: { false }, delegate: { actions }, setupScheduledUpdateCheck: { updater.start() },
            checkForUpdates: { updater.checkForUpdates() }, installAndQuit: { updater.installAndQuit() },
            applicationWasAskedToQuit: {})
    }
}

@MainActor
private final class StagedUpdater {
    private let staged: URL
    private let continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation
    private var timer: Timer?
    private var offered: Int?
    private var installer: Process?

    init(staged: URL, continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation) {
        self.staged = staged
        self.continuation = continuation
    }

    func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    func checkForUpdates() {
        check()
        guard offered == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Arcy is up to date."
        alert.runModal()
    }

    /// Read from disk each time: `Bundle` caches the Info.plist of a path it has seen.
    private func check() {
        let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist"))
        let own = Bundle.main.object(forInfoDictionaryKey: "ArcyBuildDate") as? Int ?? 0
        let date = (info?["ArcyBuildDate"] as? Int).flatMap { $0 > own ? $0 : nil }
        guard date != offered else { return }
        offered = date
        guard let date else {
            continuation.yield(.didAbort)
            return
        }
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        continuation.yield(
            .didDownloadUpdate(AppUpdate(title: "Arcy", bundleVersion: String(date), displayVersionString: version)))
    }

    /// A shell outlives the app to swap the bundle, since a running one can't be replaced under itself. It copies and
    /// verifies first and opens whatever is in place at the end, so a failed copy brings the old build back. What a
    /// browser's child writes is quarantined as a download, and macOS would run the new build from a read-only copy.
    func installAndQuit() -> Bool {
        guard offered != nil else { return false }
        if installer?.isRunning != true {
            let shell = Process()
            shell.executableURL = URL(fileURLWithPath: "/bin/bash")
            var arguments = ["-c", Self.script, "arcy-update", String(ProcessInfo.processInfo.processIdentifier)]
            arguments += [staged.path, Bundle.main.bundlePath]
            for key in ["DATA_DIRECTORY", "ENGINE"] {
                if let value = AppEngine.environment(key) { arguments += ["--env", "ODY_\(key)=\(value)"] }
            }
            shell.arguments = arguments
            do { try shell.run() } catch { return false }
            installer = shell
        }
        // Out of the main queue, where a quit that waits on a page could not go on.
        let timer = Timer(timeInterval: 0, repeats: false) { _ in NSRunningApplication.current.terminate() }
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    private static let script = """
        pid=$1 staged=$2 app=$3; shift 3
        next="$app.next" old="$app.old"
        rm -rf "$next"
        ditto "$staged" "$next" && xattr -dr com.apple.quarantine "$next" && codesign --verify --deep --strict "$next" && ready=1
        while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
        if [[ -n "${ready:-}" ]]; then
          rm -rf "$old"
          mv "$app" "$old" && { mv "$next" "$app" && rm -rf "$old" || mv "$old" "$app"; }
        fi
        rm -rf "$next"
        exec open -n "$app" "$@"
        """
}
