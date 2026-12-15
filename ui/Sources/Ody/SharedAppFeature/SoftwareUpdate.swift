import Foundation
import Observation

/// Arc's `SoftwareUpdate`: the update the updater has ready, and the restart that installs it.
@MainActor
@Observable
final class SoftwareUpdate {
    private(set) var availableUpdate: AppUpdate?
    /// Arc's `willSimulateRestart`: the update came from the Developer menu, and its restart only relaunches.
    private(set) var willSimulateRestart = false
    private(set) var canCheckForUpdates = true
    /// Ody's own key, as Arc's isn't traced. Nothing reads it until the unattended update is built.
    var autoUpdatesEnabled = UserDefaults.standard.bool(forKey: "autoUpdatesEnabled") {
        didSet { UserDefaults.standard.set(autoUpdatesEnabled, forKey: "autoUpdatesEnabled") }
    }
    @ObservationIgnored private let client: SoftwareUpdaterClient
    @ObservationIgnored private let relaunch: () -> Void

    init(client: SoftwareUpdaterClient, relaunch: @escaping () -> Void) {
        self.client = client
        self.relaunch = relaunch
    }

    func setUp() {
        guard !client.isDisabled() else { return }
        Task {
            for await action in client.delegate() {
                switch action {
                case .didDownloadUpdate(let update):
                    availableUpdate = update
                    willSimulateRestart = false
                case .didAbort:
                    if !willSimulateRestart { availableUpdate = nil }
                case .canCheckForUpdates(let canCheck):
                    canCheckForUpdates = canCheck
                }
            }
        }
        client.setupScheduledUpdateCheck()
    }

    func performUpdate() {
        if willSimulateRestart { relaunch() } else { Task { _ = await client.installAndQuit() } }
    }

    func checkForUpdates() { client.checkForUpdates() }

    /// Arc's `checkForUpdatesMenuTitle`.
    var checkForUpdatesMenuTitle: String {
        if availableUpdate != nil { return "Update Available…" }
        return canCheckForUpdates ? "Check for Updates…" : "Updating…"
    }

    /// Sparkle's rule for its menu item, which an update that is ready passes by. Ody's own: never in a build that
    /// has no updater.
    var checkForUpdatesMenuItemEnabled: Bool {
        availableUpdate != nil || canCheckForUpdates && !client.isDisabled()
    }

    func applicationWasAskedToQuit() { client.applicationWasAskedToQuit() }

    func simulateUpdateAvailable() {
        willSimulateRestart = true
        availableUpdate = AppUpdate(title: "Simulated update", bundleVersion: "0", displayVersionString: "0")
    }

    /// As Arc's `AppData+SidebarBanner` builds its newer update banner, with its words.
    var sidebarBanner: SidebarBanner.Content? {
        guard availableUpdate != nil else { return nil }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ody"
        return .updateAvailableV2(
            .init(
                title: "New \(name) Version Available", primaryButtonTitle: "Restart and Update",
                autoUpdateEnabled: autoUpdatesEnabled, autoUpdateFeatureEnabled: true))
    }
}
