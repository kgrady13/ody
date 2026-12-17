import AppKit
import DevKit
import Foundation
import Observation

@MainActor
@Observable
final class ChromiumPage: Page, MediaSession {
    let id: UUID
    private(set) var url: URL?
    private(set) var committedURL: URL?
    fileprivate(set) var statusText: String?
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var loadProgress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var favicon: NSImage?
    private(set) var securityLevel = SecurityLevel.neutral
    private(set) var fullscreenOrigin: String?
    private(set) var rootBackgroundColor: NSColor?
    private(set) var isReadyToDisplay = false
    private(set) var navigationResult: NavigationResult?
    private(set) var isCameraOn = false
    private(set) var isMicrophoneOn = false
    private(set) var isRecording = false
    private(set) var isAudible = false
    private var muted = false
    private(set) var hasFocus = false
    private(set) var state: MediaSessionState?
    private(set) var zoomFactor: Float = 1
    private(set) var isPageScaled = false
    private(set) var crash: PageCrash?
    @ObservationIgnored var navigationPolicy: ((URL) -> NavigationPolicy)?
    @ObservationIgnored var canNavigateExternally: ((NavigationDirection) -> Bool)?
    let events: AsyncStream<PageEvent>

    @ObservationIgnored private var page: CorePage?
    @ObservationIgnored private let delegate: PageDelegate
    @ObservationIgnored private let continuation: AsyncStream<PageEvent>.Continuation
    @ObservationIgnored private let hostingView = PageHostingView()
    @ObservationIgnored private var dialogs: [ObjectIdentifier: PageDialog] = [:]
    @ObservationIgnored private var permissionRequests: [ObjectIdentifier: PagePermissionRequest] = [:]
    @ObservationIgnored private var extensionRequests: [ObjectIdentifier: PageExtensionRequest] = [:]
    @ObservationIgnored private var hasPictureInPictureController = false
    @ObservationIgnored private var webDialogs: [ObjectIdentifier: WebDialog] = [:]
    @ObservationIgnored private var isObservingThumbnails = false

    var view: NSView { hostingView }
    var tabSessionID: Int32 { page?.tabSessionID ?? -1 }
    var devToolsTargetID: String? { page.map(\.devToolsTargetID).flatMap { $0.isEmpty ? nil : $0 } }
    let profileID: UUID
    var mediaSession: any MediaSession { self }
    var selectedText: String { page?.selectedText ?? "" }
    let devTools: any PageDevTools

    var isMuted: Bool {
        get { muted }
        set {
            page?.muted = newValue
            muted = newValue
        }
    }

    func requestPictureInPicture() -> Bool { page?.requestPictureInPicture() ?? false }
    func requestPictureInPictureForMutedVideo() -> Bool { page?.requestPictureInPictureForMutedVideo() ?? false }
    func exitPictureInPicture(pausing: Bool) -> Bool { page?.exitPictureInPicture(pausing: pausing) ?? false }
    func play() { page?.playMediaSession() }
    func pause() { page?.pauseMediaSession() }
    func playNextTrack() { page?.playNextMediaSessionTrack() }
    func playPreviousTrack() { page?.playPreviousMediaSessionTrack() }
    func setVolume(_ volume: Double) { page?.mediaSessionVolume = volume }
    func seek(toSeconds seconds: Int) { page?.seekMediaSession(toSeconds: Int64(seconds)) }
    func toggleMicrophone() { page?.toggleMediaSessionMicrophone() }
    func toggleCamera() { page?.toggleMediaSessionCamera() }

    var position: MediaPosition? {
        page?.mediaSessionPosition.map {
            MediaPosition(
                currentTime: $0.currentTime, duration: $0.duration, playbackRate: $0.playbackRate,
                endOfMedia: $0.endOfMedia)
        }
    }

    init(id: UUID, page: CorePage, delegate: PageDelegate) {
        self.id = id
        self.page = page
        self.delegate = delegate
        profileID = UUID(uuidString: page.profileID) ?? BrowserProfile.initialID
        devTools = ChromiumPageDevTools(core: page.devTools)
        (events, continuation) = AsyncStream<PageEvent>.makeStream()
        delegate.content = self
        page.delegate = delegate
        stateChanged()
    }

    func load(_ url: URL) { page?.load(url) }
    func goBack() { page?.goBack() }
    func goForward() { page?.goForward() }
    func reload() { page?.reload() }
    func reloadBypassingCache() { page?.reloadBypassingCache() }
    func setZoomFactor(_ factor: Float) { page?.zoomFactor = factor }
    func resetZoomAndScaleFactors() { page?.resetZoomAndScaleFactors() }
    func savePage() { page?.savePage() }
    func print() { page?.print() }
    func exitFullscreen() { page?.exitFullscreen() }
    func stopLoading() { page?.stopLoading() }
    func loadIfNecessary() { page?.loadIfNecessary() }
    func activate() { page?.activate() }
    func find(_ text: String, direction: FindDirection, findMatch: Bool) {
        page?.find(text, forward: direction != .backward, findMatch: findMatch)
    }
    func stopFinding() { page?.stopFinding() }
    func move(toWindow windowID: UUID) { page?.move(toWindowIdentifier: windowID.uuidString) }

    func duplicate() -> (any Page)? {
        page?.clonePage().map { ChromiumPage(id: UUID(), page: $0, delegate: PageDelegate()) }
    }

    var frameIDs: [PageFrameID] { page?.frameIDs.map(PageFrameID.init(token:)) ?? [] }

    func insertStyleSheet(_ css: String, in frame: PageFrameID) async -> StyleSheetResult {
        guard let page else { return .frameGone }
        return await withCheckedContinuation { reply in
            page.insertStyleSheet(css, inFrame: frame.token) { result in
                reply.resume(returning: StyleSheetResult(rawValue: result) ?? .disconnected)
            }
        }
    }

    /// Core answers on the main thread.
    func snapshot(_ completion: @escaping @MainActor (NSImage?) -> Void) {
        guard let page else { return completion(nil) }
        page.snapshot { image in MainActor.assumeIsolated { completion(image) } }
    }

    func startObservingThumbnails() {
        guard !isObservingThumbnails, let page else { return }
        isObservingThumbnails = true
        page.startObservingThumbnails()
    }

    func stopObservingThumbnails() {
        guard isObservingThumbnails else { return }
        isObservingThumbnails = false
        page?.stopObservingThumbnails()
    }

    func requestThumbnail() {
        startObservingThumbnails()
        page?.requestThumbnail()
    }

    func close() { page?.close() }

    func drop() {
        page?.drop()
        finish()
    }

    fileprivate func stateChanged() {
        guard let page else { return }
        if let url = page.url, url != self.url { self.url = url }
        if let url = page.committedURL, url != committedURL { committedURL = url }
        let title = page.title.isEmpty ? (url?.host() ?? "") : page.title
        if title != self.title { self.title = title }
        if page.isLoading != isLoading { isLoading = page.isLoading }
        let progress = page.isLoading ? page.loadProgress : 1
        if progress != loadProgress { loadProgress = progress }
        if page.canGoBack != canGoBack { canGoBack = page.canGoBack }
        if page.canGoForward != canGoForward { canGoForward = page.canGoForward }
        let favicon = page.favicon
        if favicon !== self.favicon { self.favicon = favicon }
        let level = SecurityLevel(core: page.securityLevel)
        if level != securityLevel { securityLevel = level }
        let origin = page.fullscreenOrigin
        if fullscreenOrigin != origin { fullscreenOrigin = origin }
        let background = page.rootBackgroundColor
        if background != rootBackgroundColor { rootBackgroundColor = background }
        if page.isReadyToDisplay != isReadyToDisplay { isReadyToDisplay = page.isReadyToDisplay }
        let result = NavigationResult(core: page.navigationResult)
        if result != navigationResult { navigationResult = result }
        if page.isCameraOn != isCameraOn { isCameraOn = page.isCameraOn }
        if page.isMicrophoneOn != isMicrophoneOn { isMicrophoneOn = page.isMicrophoneOn }
        if page.isRecording != isRecording { isRecording = page.isRecording }
        if page.isAudible != isAudible { isAudible = page.isAudible }
        if page.muted != muted { muted = page.muted }
        if page.hasFocus != hasFocus { hasFocus = page.hasFocus }
        let state = MediaSessionState.Status(core: page.mediaSessionStatus).map {
            MediaSessionState(
                status: $0, contentType: .init(core: page.mediaContentType),
                hasNextTrack: page.mediaSessionHasNextTrack, hasPreviousTrack: page.mediaSessionHasPreviousTrack,
                isMuted: page.isMediaSessionMuted, volume: page.mediaSessionVolume,
                canToggleMicrophone: page.mediaSessionCanToggleMicrophone,
                canToggleCamera: page.mediaSessionCanToggleCamera, isMicrophoneOn: page.isMediaSessionMicrophoneOn,
                isCameraOn: page.isMediaSessionCameraOn)
        }
        if state != self.state { self.state = state }
        if page.zoomFactor != zoomFactor { zoomFactor = page.zoomFactor }
        if page.isPageScaled != isPageScaled { isPageScaled = page.isPageScaled }
        updateHostedView()
    }

    fileprivate func opened(_ page: CorePage, url: URL?, disposition: Int, byPage: Bool) {
        let opened = ChromiumPage(id: UUID(), page: page, delegate: PageDelegate())
        continuation.yield(
            .opened(
                opened, url: url, disposition: .withModifiers(OpenDisposition(core: disposition)), byPage: byPage))
    }

    fileprivate func wantsActivation() {
        if page != nil { continuation.yield(.wantsActivation) }
    }

    fileprivate func openLinkInIncognitoWindow(_ url: URL) {
        if page != nil { continuation.yield(.openLinkInIncognitoWindow(url)) }
    }

    fileprivate func openLinkInLittleWindow(_ url: URL) {
        if page != nil { continuation.yield(.openLinkInLittleWindow(url)) }
    }

    fileprivate func rendererGone(_ exit: Int) {
        statusText = nil
        if let crash = PageCrash(rendererExit: exit), crash != self.crash { self.crash = crash }
    }

    fileprivate func rendererReady() {
        if crash != nil { crash = nil }
    }

    fileprivate func dialogRequested(_ core: CorePageDialog) {
        let dialog = PageDialog(
            kind: .init(core: core), title: core.title, message: core.message,
            offersSuppression: core.offersSuppression
        ) { [weak self] accepted, text, suppress in
            self?.dialogs.removeValue(forKey: ObjectIdentifier(core))
            accepted ? core.accept(text: text, suppress: suppress) : core.cancel(suppress: suppress)
        }
        dialogs[ObjectIdentifier(core)] = dialog
        continuation.yield(.dialog(dialog))
    }

    fileprivate func dialogDismissed(_ core: CorePageDialog) {
        if let dialog = dialogs.removeValue(forKey: ObjectIdentifier(core)) {
            continuation.yield(.dialogDismissed(dialog))
        }
    }

    fileprivate func permissionRequested(_ core: CorePagePermissionRequest) {
        let request = PagePermissionRequest(
            nameOrOrigin: core.nameOrOrigin, nameIsOrigin: core.nameIsOrigin,
            kinds: core.kinds.compactMap { PermissionKind(core: $0.intValue) }
        ) { core.respond($0.core) }
        permissionRequests[ObjectIdentifier(core)] = request
        continuation.yield(.permissionRequest(request))
    }

    fileprivate func permissionRequestClosed(_ core: CorePagePermissionRequest) {
        if let request = permissionRequests.removeValue(forKey: ObjectIdentifier(core)) {
            continuation.yield(.permissionRequestClosed(request))
        }
    }

    /// The engine declines a request released unanswered, so this page's go with it.
    fileprivate func extensionRequested(_ core: CorePageExtensionRequest) {
        let request = PageExtensionRequest(
            kind: core.kind == 1 ? .uninstall : .install, extensionID: core.extensionIdentifier, name: core.name,
            icon: core.icon, permissions: core.permissions
        ) { [weak self] accepted in
            self?.extensionRequests.removeValue(forKey: ObjectIdentifier(core))
            core.respond(accepted)
        }
        extensionRequests[ObjectIdentifier(core)] = request
        continuation.yield(.extensionRequest(request))
    }

    fileprivate func extensionRequestClosed(_ core: CorePageExtensionRequest) {
        if let request = extensionRequests.removeValue(forKey: ObjectIdentifier(core)) {
            continuation.yield(.extensionRequestClosed(request))
        }
    }

    fileprivate func credentialsSubmitted(_ core: CorePagePasswordSaveRequest) {
        let request = PagePasswordSaveRequest(isUpdate: core.isUpdate) { response in
            switch response {
            case .save: core.save()
            case .cancel: core.cancel()
            case .neverAskAgain: core.neverAskAgain()
            }
        }
        continuation.yield(.passwordSaveRequest(request))
    }

    fileprivate func autofillSaveRequest(_ core: CorePageAutofillSaveRequest) -> PageAutofillSaveRequest {
        PageAutofillSaveRequest { save in save ? core.save() : core.cancel() }
    }

    fileprivate func creditCardInfoSubmitted(_ core: CorePageAutofillSaveRequest) {
        continuation.yield(.creditCardInfoSaveRequest(autofillSaveRequest(core)))
    }

    fileprivate func addressEntrySubmitted(_ core: CorePageAutofillSaveRequest) {
        continuation.yield(.addressEntrySaveRequest(autofillSaveRequest(core)))
    }

    fileprivate func pictureInPicture(_ event: Int, view: NSView?, rect: NSRect, value: Int) {
        guard page != nil, let event = PictureInPictureEvent(core: event, view: view, rect: rect, value: value)
        else { return }
        if case .created = event { hasPictureInPictureController = true }
        if case .destroyed = event { hasPictureInPictureController = false }
        continuation.yield(.pictureInPicture(event))
    }

    fileprivate func webDialogShown(_ core: CorePageWebDialog) {
        guard page != nil else { return }
        let dialog = WebDialog(
            title: core.title, accessibleTitle: core.accessibleTitle, preferredSize: core.preferredSize,
            minimumSize: core.minimumSize, view: core.view)
        webDialogs[ObjectIdentifier(core)] = dialog
        continuation.yield(.webDialog(dialog))
    }

    fileprivate func webDialogClosed(_ core: CorePageWebDialog) {
        if let dialog = webDialogs.removeValue(forKey: ObjectIdentifier(core)) {
            continuation.yield(.webDialogClosed(dialog))
        }
    }

    fileprivate func thumbnailReady(_ thumbnail: NSImage) {
        if page != nil { continuation.yield(.thumbnail(thumbnail)) }
    }

    fileprivate func consumedKey(_ keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        if page != nil { continuation.yield(.consumedKey(keyCode: keyCode, modifierFlags: modifierFlags)) }
    }

    fileprivate func found(_ result: FindResult) {
        if page != nil { continuation.yield(.findResult(result)) }
    }

    fileprivate func navigateExternally(_ direction: NavigationDirection) {
        if page != nil { continuation.yield(.navigateExternally(direction)) }
    }

    fileprivate func closeCancelled() {
        if page != nil { continuation.yield(.closeCancelled) }
    }

    fileprivate func closed(_ sessionID: PageSessionID?) {
        guard page != nil else { return }
        continuation.yield(.closed(sessionID))
        finish()
    }

    private func updateHostedView() {
        hostingView.show(page?.view)
    }

    /// The engine destroys a closing page's picture-in-picture after the page reports closed, so that event is sent
    /// for it here.
    private func finish() {
        page = nil
        state = nil
        extensionRequests = [:]
        // The engine closes a page's dialogs after the page reports closed.
        for dialog in webDialogs.values { continuation.yield(.webDialogClosed(dialog)) }
        webDialogs = [:]
        if hasPictureInPictureController {
            hasPictureInPictureController = false
            continuation.yield(.pictureInPicture(.destroyed))
        }
        continuation.finish()
        hostingView.show(nil)
    }
}

/// Holds the engine's view, which changes once the page's profile has loaded.
@MainActor
private final class PageHostingView: NSView {
    private var pageView: NSView?

    func show(_ view: NSView?) {
        guard pageView !== view else { return }
        if pageView?.superview === self { pageView?.removeFromSuperview() }
        pageView = view
        guard let view else { return }
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }
}

@MainActor
final class PageDelegate: NSObject, CorePageDelegate {
    weak var content: ChromiumPage?

    func pageDidChangeState(_ page: CorePage) { content?.stateChanged() }

    func page(_ page: CorePage, didChangeStatusText text: String) {
        content?.statusText = text.isEmpty ? nil : text
    }

    func page(_ page: CorePage, didOpen openedPage: CorePage, targetURL: URL?, disposition: Int, byPage: Bool) {
        content?.opened(openedPage, url: targetURL, disposition: disposition, byPage: byPage)
    }

    func pageWantsActivation(_ page: CorePage) { content?.wantsActivation() }

    func page(_ page: CorePage, openLinkInIncognitoWindow url: URL) { content?.openLinkInIncognitoWindow(url) }

    func page(_ page: CorePage, openLinkInLittleWindow url: URL) { content?.openLinkInLittleWindow(url) }

    func page(_ page: CorePage, rendererGone exit: Int) { content?.rendererGone(exit) }

    func pageRendererReady(_ page: CorePage) { content?.rendererReady() }

    func page(_ page: CorePage, didRequestDialog dialog: CorePageDialog) { content?.dialogRequested(dialog) }

    func page(_ page: CorePage, didDismissDialog dialog: CorePageDialog) { content?.dialogDismissed(dialog) }

    func page(_ page: CorePage, didRequestPermission request: CorePagePermissionRequest) {
        content?.permissionRequested(request)
    }

    func page(_ page: CorePage, didClosePermissionRequest request: CorePagePermissionRequest) {
        content?.permissionRequestClosed(request)
    }

    func page(_ page: CorePage, didRequestExtension request: CorePageExtensionRequest) {
        content?.extensionRequested(request)
    }

    func page(_ page: CorePage, didCloseExtensionRequest request: CorePageExtensionRequest) {
        content?.extensionRequestClosed(request)
    }

    func page(_ page: CorePage, didSubmitCredentials request: CorePagePasswordSaveRequest) {
        content?.credentialsSubmitted(request)
    }

    func page(_ page: CorePage, didSubmitCreditCardInfo request: CorePageAutofillSaveRequest) {
        content?.creditCardInfoSubmitted(request)
    }

    func page(_ page: CorePage, didSubmitAddressEntry request: CorePageAutofillSaveRequest) {
        content?.addressEntrySubmitted(request)
    }

    func page(_ page: CorePage, pictureInPicture event: Int, view: NSView?, rect: NSRect, value: Int) {
        content?.pictureInPicture(event, view: view, rect: rect, value: value)
    }

    func page(_ page: CorePage, didShowWebDialog dialog: CorePageWebDialog) { content?.webDialogShown(dialog) }

    func page(_ page: CorePage, didCloseWebDialog dialog: CorePageWebDialog) { content?.webDialogClosed(dialog) }

    func page(_ page: CorePage, thumbnailReady thumbnail: NSImage) { content?.thumbnailReady(thumbnail) }

    func page(_ page: CorePage, didConsumeKey keyCode: UInt16, withModifierFlags modifierFlags: NSEvent.ModifierFlags) {
        content?.consumedKey(keyCode, modifierFlags: modifierFlags)
    }

    func page(_ page: CorePage, didFindMatches numberOfMatches: Int32, activeMatchOrdinal: Int32) {
        content?.found(FindResult(numberOfMatches: Int(numberOfMatches), activeMatchOrdinal: Int(activeMatchOrdinal)))
    }

    func page(_ page: CorePage, canExternallyNavigate direction: Int) -> Bool {
        content?.canNavigateExternally?(direction == 1 ? .forward : .back) ?? false
    }

    func page(_ page: CorePage, decidePolicyForNavigationTo url: URL) -> Int {
        content?.navigationPolicy?(url) == .newPage ? 1 : 0
    }

    func page(_ page: CorePage, willExternallyNavigate direction: Int) {
        content?.navigateExternally(direction == 1 ? .forward : .back)
    }

    func pageDidCancelClose(_ page: CorePage) { content?.closeCancelled() }

    func page(_ page: CorePage, didCloseWithSessionID sessionID: Int32) {
        content?.closed(sessionID < 0 ? nil : PageSessionID(rawValue: sessionID))
    }
}

extension SecurityLevel {
    /// `ODYPageSecurityLevel` in `core/objc/ODYCore.h`.
    init(core: Int) {
        switch core {
        case 1: self = .secure
        case 2: self = .warning
        case 3: self = .dangerous
        default: self = .neutral
        }
    }
}

extension NavigationResult {
    /// `ODYPageNavigationResult` in `core/objc/ODYCore.h`.
    init?(core: Int) {
        switch core {
        case 1: self = .loaded
        case 2: self = .failed
        default: return nil
        }
    }
}

extension MediaSessionState.Status {
    /// `ODYPageMediaSessionStatus` in `core/objc/ODYCore.h`; nil for no media session.
    init?(core: Int) {
        switch core {
        case 1: self = .active
        case 2: self = .ducking
        case 3: self = .suspended
        case 4: self = .inactive
        default: return nil
        }
    }
}

extension MediaSessionState.ContentType {
    /// `ODYPageMediaContentType` in `core/objc/ODYCore.h`.
    init?(core: Int) {
        switch core {
        case 1: self = .audioOnly
        case 2: self = .videoOnly
        case 3: self = .audioVideo
        default: return nil
        }
    }
}

extension PictureInPictureEvent {
    /// `ODYPagePictureInPictureEvent` in `core/objc/ODYCore.h`.
    @MainActor init?(core: Int, view: NSView?, rect: NSRect, value: Int) {
        switch core {
        case 0:
            guard let view else { return nil }
            self = .created(PictureInPictureController(view: view, sourceBounds: rect))
        case 1: self = .show
        case 2: self = .hide
        case 3: self = .close
        case 4: self = .resolutionChanged(rect.size)
        case 5: self = .destroyed
        case 6: self = .playbackStateChanged([.playing, .paused, .endOfVideo][min(max(value, 0), 2)])
        case 7: self = .playPauseVisibilityChanged(value != 0)
        default: return nil
        }
    }
}

extension PageCrash {
    /// `ODYPageRendererExit` in `core/objc/ODYCore.h`. Nil for the exits Arc shows no crashed page for: normal, still
    /// running, launch failed. Evicted for memory reads as out of memory, Ody's own choice.
    init?(rendererExit: Int) {
        switch rendererExit {
        case 1, 3: self = .crashed
        case 2: self = .killed
        case 6, 7: self = .outOfMemory
        default: return nil
        }
    }
}

extension PageDialog.Kind {
    /// `ODYPageDialogKind` in `core/objc/ODYCore.h`.
    @MainActor init(core: CorePageDialog) {
        switch core.kind {
        case 1: self = .confirm
        case 2: self = .prompt(defaultText: core.defaultText)
        case 3: self = .beforeUnload(isReload: core.isReload)
        default: self = .alert
        }
    }
}

extension PermissionKind {
    /// `ody::PermissionKind` in `core/public/page.h`.
    init?(core: Int) {
        let kinds: [PermissionKind] = [
            .ambientLogin, .ar, .cameraPanTiltZoom, .camera, .capturedSurfaceControl, .clipboard,
            .quota, .fileSystemAccess, .geolocation, .handTracking, .identityProvider,
            .idleDetection, .localFonts, .localNetwork, .loopbackNetwork, .microphone, .midiSysex, .multipleDownloads,
            .notifications, .keyboardLock, .pointerLock, .protocolHandler, .sensors, .storageAccess, .vr,
            .webAppInstallation, .windowManagement,
        ]
        guard kinds.indices.contains(core) else { return nil }
        self = kinds[core]
    }
}

extension PermissionResponse {
    /// `ODYPagePermissionResponse` in `core/objc/ODYCore.h`.
    var core: Int {
        switch self {
        case .allow: 0
        case .allowThisTime: 1
        case .deny: 2
        case .dismiss: 3
        }
    }
}

extension OpenDisposition {
    /// `ODYPageOpenDisposition` in `core/objc/ODYCore.h`.
    init(core: Int) {
        switch core {
        case 1: self = .backgroundTab
        case 2: self = .newWindow
        case 3: self = .popup
        case 4: self = .splitView
        default: self = .foregroundTab
        }
    }
}
