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
    /// Sparkle's block that installs the staged update at once and relaunches. Without it the update installs when
    /// the app quits.
    private var installAndQuitHandler: (() -> Void)?
    private var quitFallback: Timer?

    init(continuation: AsyncStream<SoftwareUpdaterClient.DelegateAction>.Continuation) {
        self.continuation = continuation
    }

    func setupScheduledUpdateCheck() {
        do { try updater.start() } catch { NSLog("Ody: the updater did not start: \(error)") }
    }

    /// Sparkle's helper then asks the app to quit, and in about one press in ten on Chromium it never did. Ody's
    /// own: an app that nothing has asked a second later asks itself, the way the helper would have.
    /// The timer keeps the ask out of the main queue, where a quit that waits on a page could not go on, and runs
    /// in every mode so that a quit already waiting turns it away.
    func installAndQuit() -> Bool {
        guard let installAndQuitHandler else { return false }
        installAndQuitHandler()
        quitFallback?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: false) { _ in NSRunningApplication.current.terminate() }
        RunLoop.main.add(timer, forMode: .common)
        quitFallback = timer
        return true
    }

    func applicationWasAskedToQuit() {
        quitFallback?.invalidate()
        quitFallback = nil
    }

    /// Ody's own timing for Arc's `didDownloadUpdate`: sent once the update is staged, so the banner's button
    /// always has something to install.
    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        installAndQuitHandler = immediateInstallHandler
        continuation.yield(
            .didDownloadUpdate(
                AppUpdate(
                    title: item.title ?? "", bundleVersion: item.versionString,
                    displayVersionString: item.displayVersionString)))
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
/// without showing anything; the background download the banner follows never asks it.
@MainActor
private final class CustomUserDriver: NSObject, SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) { reply(.dismiss) }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { reply(.dismiss) }
    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {}
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }
    func dismissUpdateInstallation() {}
}
