import AppKit
import Sparkle

extension SoftwareUpdaterClient {
    /// `scripts/package.sh` writes the feed into the bundle; a `scripts/run.sh` build has none and takes staged builds.
    @MainActor
    static func live() -> SoftwareUpdaterClient {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return staged() ?? .disabled }
        let (actions, continuation) = AsyncStream.makeStream(of: DelegateAction.self)
        let manager = SoftwareUpdateManager(continuation: continuation)
        return SoftwareUpdaterClient(
            isDisabled: { false }, delegate: { actions },
            setupScheduledUpdateCheck: { manager.setupScheduledUpdateCheck() },
            checkForUpdates: { manager.checkForUpdates() },
            installAndQuit: { manager.installAndQuit() },
            applicationWasAskedToQuit: { manager.applicationWasAskedToQuit() })
    }
}

/// Arc's `SoftwareUpdateManager`: the Sparkle updater and its delegate. As Arc's Info.plist, the bundle's tells
/// Sparkle to check on its own schedule and to download what it finds without asking.
@MainActor
private final class SoftwareUpdateManager: NSObject, SPUUpdaterDelegate {
    private let continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation
    private let customUserDriver = CustomUserDriver()
    private lazy var updater = SPUUpdater(
        hostBundle: .main, applicationBundle: .main, userDriver: customUserDriver, delegate: self)
    /// Installs the update behind the banner at once and relaunches. Without it a staged update installs when the
    /// app quits.
    private var installAndQuitHandler: (() -> Void)?
    private var quitFallback: Timer?
    private var canCheckForUpdates: NSKeyValueObservation?

    init(continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation) {
        self.continuation = continuation
        super.init()
        customUserDriver.manager = self
    }

    func setupScheduledUpdateCheck() {
        do { try updater.start() } catch { NSLog("Ody: the updater did not start: \(error)") }
        canCheckForUpdates = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [continuation] _, change in
            continuation.yield(.canCheckForUpdates(change.newValue ?? false))
        }
    }

    func checkForUpdates() { updater.checkForUpdates() }

    func installAndQuit() -> Bool {
        guard let installAndQuitHandler else { return false }
        installAndQuitHandler()
        return true
    }

    /// Ody's own timing for Arc's `didDownloadUpdate`: sent once the update can be installed, so the banner's
    /// button always has something to install.
    func didDownloadUpdate(_ item: SUAppcastItem, installAndQuit: @escaping () -> Void) {
        installAndQuitHandler = installAndQuit
        continuation.yield(.didDownloadUpdate(AppUpdate(item)))
    }

    /// Sparkle's helper now asks the app to quit, and in about one press in ten on Chromium it never did. Ody's
    /// own: an app that nothing has asked a second later asks itself, the way the helper would have.
    /// The timer keeps the ask out of the main queue, where a quit that waits on a page could not go on, and runs
    /// in every mode so that a quit already waiting turns it away.
    func willInstallAndRelaunch() {
        quitFallback?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: false) { _ in NSRunningApplication.current.terminate() }
        RunLoop.main.add(timer, forMode: .common)
        quitFallback = timer
    }

    func applicationWasAskedToQuit() {
        quitFallback?.invalidate()
        quitFallback = nil
    }

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        didDownloadUpdate(item) { [weak self] in
            immediateInstallHandler()
            self?.willInstallAndRelaunch()
        }
        return true
    }

    /// The update behind the banner is gone, its installer with it, and Sparkle's block would install nothing.
    /// The next check brings it back.
    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        installAndQuitHandler = nil
        continuation.yield(.didAbort)
    }
}

extension AppUpdate {
    fileprivate init(_ item: SUAppcastItem) {
        self.init(
            title: item.title ?? "", bundleVersion: item.versionString,
            displayVersionString: item.displayVersionString)
    }
}

/// Arc's `CustomUserDriver`, with Arc's windows and words for a check the user asked for. An update Sparkle stages in
/// the background never asks it.
@MainActor
private final class CustomUserDriver: NSObject, SPUUserDriver {
    weak var manager: SoftwareUpdateManager?
    private var checkingStatusController: UpdaterStatusController?
    private var newVersionController: UpdaterWindowController?
    private var downloadingStatusController: UpdaterStatusController?
    private var expectedContentLength: UInt64 = 0
    private var receivedContentLength: UInt64 = 0

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        checkingStatusController = statusController("Checking for updates...", onClose: cancellation)
    }

    func showUpdateInFocus() {
        for controller in [checkingStatusController, newVersionController, downloadingStatusController] {
            controller?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        closeCheckingStatus()
        guard state.userInitiated else {
            // A downloaded update comes here when the bundle is not the user's to replace, in `/Applications` on an
            // account that is no administrator's: Sparkle stages nothing until an answer lets it ask for a
            // password. Ody's own: the banner offers this update too, and its button is that answer, good once.
            guard state.stage == .downloaded, let manager else { return reply(.dismiss) }
            var reply = Optional(reply)
            return manager.didDownloadUpdate(appcastItem) {
                reply?(.install)
                reply = nil
            }
        }
        let primaryButtonTitle = state.stage == .notDownloaded ? "Download" : "Install and Relaunch"
        newVersionController = UpdaterWindowController(
            displayStyle: .hasUpdate(AppUpdate(appcastItem), primaryButtonTitle: primaryButtonTitle)
        ) { [weak self] accepted in
            guard let self else { return }
            newVersionController = nil
            // The update's later steps show in a window of their own, which the banner's update has none of.
            if accepted { downloadingStatusController = statusController("", onClose: nil, shown: false) }
            reply(accepted ? .install : .dismiss)
            if accepted, state.stage == .installing { manager?.willInstallAndRelaunch() }
        }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        closeCheckingStatus()
        newVersionController = UpdaterWindowController(displayStyle: .upToDate) { [weak self] _ in
            self?.newVersionController = nil
            acknowledgement()
        }
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        closeCheckingStatus()
        let alert = NSAlert()
        alert.messageText = "Update error!"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Download manually")
        if alert.runModal() == .alertSecondButtonReturn, let url = URL(string: "https://odybrowser.com") {
            NSWorkspace.shared.open(url)
        }
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        expectedContentLength = 0
        receivedContentLength = 0
        downloadingStatusController?.onClose = cancellation
        downloadingStatusController?.present()
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        self.expectedContentLength = expectedContentLength
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedContentLength += length
        let total = max(expectedContentLength, receivedContentLength)
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.zeroPadsFractionDigits = true
        downloadingStatusController?.progress = (Double(receivedContentLength), Double(total))
        downloadingStatusController?.statusTextFieldText =
            "\(formatter.string(fromByteCount: Int64(receivedContentLength))) of "
            + formatter.string(fromByteCount: Int64(total))
    }

    func showDownloadDidStartExtractingUpdate() {
        // As Arc: the download's cancellation ends with the download, as Sparkle asks.
        downloadingStatusController?.onClose = nil
        downloadingStatusController?.buttonEnabled = false
        downloadingStatusController?.statusTextFieldText = "Preparing…"
        downloadingStatusController?.progress = nil
        downloadingStatusController?.present()
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        downloadingStatusController?.progress = (progress, 1)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let install = { [weak self] in
            reply(.install)
            self?.manager?.willInstallAndRelaunch()
        }
        guard let controller = downloadingStatusController else { return install() }
        controller.statusTextFieldText = "Ready to Install"
        controller.progress = (1, 1)
        controller.buttonEnabled = true
        controller.onClose = { reply(.dismiss) }
        controller.setButton("Install and Relaunch") { [weak controller] in
            controller?.onClose = nil
            install()
        }
        controller.present()
        NSApp.requestUserAttention(.informationalRequest)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {
        downloadingStatusController?.onClose = nil
        downloadingStatusController?.statusTextFieldText = "Installing update... "
        downloadingStatusController?.progress = nil
        downloadingStatusController?.buttonEnabled = false
        downloadingStatusController?.present()
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        closeCheckingStatus()
        downloadingStatusController?.onClose = nil
        downloadingStatusController?.close()
        downloadingStatusController = nil
        newVersionController?.dismiss()
        newVersionController = nil
    }

    /// The check's window gives way to what the check found, without cancelling it.
    private func closeCheckingStatus() {
        checkingStatusController?.onClose = nil
        checkingStatusController?.close()
        checkingStatusController = nil
    }

    /// As in Arc's status window, the button closes it until a step gives it another job.
    private func statusController(_ text: String, onClose: (() -> Void)?, shown: Bool = true)
        -> UpdaterStatusController
    {
        let controller = UpdaterStatusController(statusTextFieldText: text)
        controller.setButton("Cancel") { [weak controller] in controller?.close() }
        controller.onClose = onClose
        if shown { controller.present() }
        return controller
    }
}
