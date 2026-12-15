import Foundation
import Observation

/// Arc's `SoftwareUpdate`: the update the updater has ready, and the restart that installs it.
@MainActor
@Observable
final class SoftwareUpdate {
    private(set) var availableUpdate: AppUpdate?
    /// Arc's `willSimulateRestart`: the update came from the Developer menu, and its restart only relaunches.
    private(set) var willSimulateRestart = false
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
                }
            }
        }
        client.setupScheduledUpdateCheck()
    }

    func performUpdate() {
        if willSimulateRestart { relaunch() } else { Task { _ = await client.installAndQuit() } }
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
