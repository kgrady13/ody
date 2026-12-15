import AppKit
import Sparkle

extension SoftwareUpdaterClient {
    /// `scripts/package.sh` writes the feed into the bundle; a `scripts/run.sh` build has none and never updates.
    @MainActor
    static func live() -> SoftwareUpdaterClient {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return .disabled }
        let (actions, continuation) = AsyncStream.makeStream(of: DelegateAction.self)
        let manager = SoftwareUpdateManager(continuation: continuation)
        return SoftwareUpdaterClient(
            isDisabled: { false }, delegate: { actions },
            setupScheduledUpdateCheck: { manager.setupScheduledUpdateCheck() },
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

    init(continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation) {
        self.continuation = continuation
        super.init()
        customUserDriver.manager = self
    }

    func setupScheduledUpdateCheck() {
        do { try updater.start() } catch { NSLog("Ody: the updater did not start: \(error)") }
    }

    func installAndQuit() -> Bool {
        guard let installAndQuitHandler else { return false }
        installAndQuitHandler()
        return true
    }

    /// Ody's own timing for Arc's `didDownloadUpdate`: sent once the update can be installed, so the banner's
    /// button always has something to install.
    func didDownloadUpdate(_ item: SUAppcastItem, installAndQuit: @escaping () -> Void) {
        installAndQuitHandler = installAndQuit
        continuation.yield(
            .didDownloadUpdate(
                AppUpdate(
                    title: item.title ?? "", bundleVersion: item.versionString,
                    displayVersionString: item.displayVersionString)))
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

/// Arc's `CustomUserDriver` draws Arc's own update windows. Ody has none yet, so this one answers every request
/// without showing anything; an update Sparkle can stage in the background never asks it.
@MainActor
private final class CustomUserDriver: NSObject, SPUUserDriver {
    weak var manager: SoftwareUpdateManager?

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    /// A downloaded update comes here when the bundle is not the user's to replace, in `/Applications` on an
    /// account that is no administrator's: Sparkle stages nothing until an answer lets it ask for a password.
    /// Ody's own: the banner offers this update too, and its button is that answer, good once.
    func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        guard state.stage == .downloaded, let manager else { return reply(.dismiss) }
        var reply = Optional(reply)
        manager.didDownloadUpdate(appcastItem) {
            reply?(.install)
            reply = nil
        }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(.install)
        manager?.willInstallAndRelaunch()
    }
    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }
    func dismissUpdateInstallation() {}
}
