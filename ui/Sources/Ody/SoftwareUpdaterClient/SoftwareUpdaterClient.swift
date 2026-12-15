import Foundation

/// Arc's `AppUpdate`.
struct AppUpdate: Equatable {
    var title: String
    var bundleVersion: String
    var displayVersionString: String
}

/// Arc's `SoftwareUpdaterClient`, cut to what the update banner and Check for Updates… need. Arc's wraps Sparkle, as
/// the live one does. A bundle that names no feed runs with the disabled one, which reports nothing.
struct SoftwareUpdaterClient: Sendable {
    enum DelegateAction: Sendable {
        case didDownloadUpdate(AppUpdate)
        case didAbort
        case canCheckForUpdates(Bool)
    }

    var isDisabled: @Sendable () -> Bool
    var delegate: @Sendable () -> AsyncStream<DelegateAction>
    var setupScheduledUpdateCheck: @MainActor @Sendable () -> Void
    var checkForUpdates: @MainActor @Sendable () -> Void
    var installAndQuit: @MainActor @Sendable () async -> Bool
    var applicationWasAskedToQuit: @MainActor @Sendable () -> Void

    static let disabled = SoftwareUpdaterClient(
        isDisabled: { true }, delegate: { AsyncStream { $0.finish() } }, setupScheduledUpdateCheck: {},
        checkForUpdates: {}, installAndQuit: { false }, applicationWasAskedToQuit: {})
}
