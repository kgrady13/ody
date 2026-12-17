import AppKit
import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class StubPage: Page, MediaSession {
    let id: UUID
    private(set) var url: URL?
    private(set) var committedURL: URL?
    @ObservationIgnored private var redirect: URL?
    fileprivate(set) var statusText: String?
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var loadProgress = 1.0
    var canGoBack: Bool { historyIndex > 0 }
    var canGoForward: Bool { historyIndex < history.count - 1 }
    let tabSessionID = StubPage.nextTabSessionID()
    let devToolsTargetID: String? = nil
    var profileID: UUID { context.id }
    private(set) var favicon: NSImage?
    let fullscreenOrigin: String? = nil
    func exitFullscreen() {}
    private(set) var rootBackgroundColor: NSColor?
    let isReadyToDisplay = true
    private(set) var navigationResult: NavigationResult?
    var securityLevel: SecurityLevel {
        switch url?.scheme {
        case "https": .secure
        case "http": .warning
        default: .neutral
        }
    }
    private(set) var crash: PageCrash?
    private(set) var isCameraOn = false
    private(set) var isMicrophoneOn = false
    var isRecording: Bool { isCameraOn && isMicrophoneOn }
    /// What the page says of its devices, as a call's page that handles the toggles.
    private var saysMicrophoneOff = false
    private var saysCameraOff = false
    private(set) var hasFocus = false
    private(set) var selectedText = ""
    private(set) var zoomFactor: Float = 1
    private(set) var isPageScaled = false
    var navigationPolicy: ((URL) -> NavigationPolicy)?
    var canNavigateExternally: ((NavigationDirection) -> Bool)?
    /// A video with sound, playing: what the engine's media session reports as active audio and video.
    var isPlayingVideo = false {
        didSet {
            guard isPlayingVideo != oldValue else { return }
            if oldValue { videoTime += Date.now.timeIntervalSince(videoMoved) }
            videoMoved = .now
            if isInPictureInPicture {
                continuation?.yield(.pictureInPicture(.playbackStateChanged(isPlayingVideo ? .playing : .paused)))
            }
        }
    }
    var isAudible: Bool { isPlayingVideo }
    var isMuted = false
    private var volume = 1.0
    var mediaSession: any MediaSession { self }
    var devTools: any PageDevTools { stubDevTools }
    @ObservationIgnored private let stubDevTools = StubPageDevTools()
    /// The windows whose browser is a popup, as the engine knows a browser's type.
    static var popupWindowIDs: Set<UUID> = []
    var state: MediaSessionState? {
        guard hasPlayedVideo || isRecording else { return nil }
        return MediaSessionState(
            status: isPlayingVideo ? .active : hasPlayedVideo ? .suspended : .inactive,
            contentType: hasPlayedVideo ? .audioVideo : nil, volume: volume, canToggleMicrophone: isRecording,
            canToggleCamera: isRecording, isMicrophoneOn: isRecording && !saysMicrophoneOff,
            isCameraOn: isRecording && !saysCameraOff)
    }
    /// A `beforeunload` handler that wants to stay, as a page with unsaved changes.
    var asksBeforeClosing = false
    /// Stands for a page whose key handler cancels every key: it takes a shortcut the menu would get after it.
    var consumesShortcuts = false
    let events: AsyncStream<PageEvent>

    private var history: [URL] = []
    private var historyIndex = -1
    @ObservationIgnored private var load: Task<Void, Never>?
    @ObservationIgnored private var continuation: AsyncStream<PageEvent>.Continuation?
    @ObservationIgnored private var dialogsShown = 0
    @ObservationIgnored private var suppressesDialogs = false
    @ObservationIgnored private var pendingDialog: PageDialog?
    @ObservationIgnored private var permissionQueue: [[PermissionKind]] = []
    @ObservationIgnored private var shownPermissionRequest: PagePermissionRequest?
    @ObservationIgnored private var hasPlayedVideo = false
    private static let videoDuration: TimeInterval = 60
    /// Where the looping video was at `videoMoved`: its last start, pause or seek.
    @ObservationIgnored private var videoTime: TimeInterval = 0
    @ObservationIgnored private var videoMoved = Date.now
    @ObservationIgnored private var pictureInPictureController: PictureInPictureController?
    @ObservationIgnored private var isInPictureInPicture = false
    @ObservationIgnored private var isObservingThumbnails = false
    @ObservationIgnored private var webDialog: WebDialog?
    @ObservationIgnored private var thumbnail: NSImage?
    @ObservationIgnored private var findQuery = ""
    @ObservationIgnored private var activeMatch = 0
    @ObservationIgnored private lazy var hostingView: NSView = {
        let view = StubHostingView(rootView: StubPageView(page: self))
        view.sizingOptions = []
        view.movedToWindow = { [weak self] in self?.showPendingDialog() }
        view.leavingWindow = { [weak self] in
            self?.statusText = nil
            self?.makeThumbnail()
        }
        view.contextMenu = { [weak self] in self?.contextMenu() }
        view.focusChanged = { [weak self] in self?.hasFocus = $0 }
        view.consumesKey = { [weak self] event in
            guard let self, consumesShortcuts else { return false }
            continuation?.yield(.consumedKey(keyCode: event.keyCode, modifierFlags: event.modifierFlags))
            return true
        }
        return view
    }()

    var view: NSView { hostingView }

    @ObservationIgnored private let context: StubBrowserContext
    private var extensions: StubExtensions { context.stubExtensions }

    init(id: UUID, windowID: UUID, context: StubBrowserContext) {
        self.id = id
        self.windowID = windowID
        self.context = context
        (events, continuation) = AsyncStream<PageEvent>.makeStream()
        stubDevTools.canDock = { [weak self] in self.map { !Self.popupWindowIDs.contains($0.windowID) } ?? true }
        Self.arrive(self)
    }

    // The engine's tab strips: a page goes to the end of its window's on creation and on each move.
    private final class Arrival {
        weak var page: StubPage?
        init(_ page: StubPage) { self.page = page }
    }
    private static var arrivals: [Arrival] = []
    private var windowID: UUID

    private static func arrive(_ page: StubPage) {
        arrivals.removeAll { $0.page == nil || $0.page === page }
        arrivals.append(Arrival(page))
    }

    static func askToLeave(windowID: UUID) async -> Bool {
        for page in arrivals.compactMap(\.page) where page.windowID == windowID {
            guard await page.askToLeave() else { return false }
        }
        return true
    }

    func load(_ url: URL) {
        if historyIndex + 1 <= history.count { history.removeSubrange((historyIndex + 1)...) }
        history.append(url)
        historyIndex = history.count - 1
        show(url)
    }

    func goBack() {
        guard canGoBack else { return }
        historyIndex -= 1
        show(history[historyIndex])
    }

    func goForward() {
        guard canGoForward else { return }
        historyIndex += 1
        show(history[historyIndex])
    }

    func reload() {
        guard url != nil else { return }
        guard asksBeforeClosing else { return startLoading() }
        ask(.beforeUnload(isReload: true), title: "Reload site?") { [weak self] accepted in
            if accepted { self?.startLoading() }
        }
    }

    func reloadBypassingCache() { reload() }

    /// As the engine's find, over what the stub page shows of itself: a new query activates its first match, the
    /// same one steps through them.
    func find(_ text: String, direction: FindDirection, findMatch: Bool) {
        let query = text.lowercased()
        guard !query.isEmpty else {
            findQuery = ""
            continuation?.yield(.findResult(FindResult(numberOfMatches: 0, activeMatchOrdinal: -1)))
            return
        }
        let shown = [title, url?.absoluteString ?? "", "Stub engine"].joined(separator: "\n").lowercased()
        let count = shown.components(separatedBy: query).count - 1
        let step = direction == .backward ? -1 : 1
        if count == 0 || !findMatch {
            activeMatch = 0
        } else if query != findQuery || activeMatch == 0 {
            activeMatch = step > 0 ? 1 : count
        } else {
            activeMatch = (activeMatch - 1 + step + count) % count + 1
        }
        findQuery = query
        continuation?.yield(.findResult(FindResult(numberOfMatches: count, activeMatchOrdinal: activeMatch)))
    }

    func stopFinding() { findQuery = "" }

    /// Stands for the user selecting the page's title.
    func selectTitle() { selectedText = title }

    // As Chromium's host zoom map: a level per host, which every page of the host follows; 100 % is no entry.
    private static var zoomFactors: [String: Float] = [:]
    private var zoomHost: String? { url.map { $0.host() ?? $0.absoluteString } }

    func setZoomFactor(_ factor: Float) {
        guard let host = zoomHost else { return }
        Self.zoomFactors[host] = factor == 1 ? nil : factor
        for page in Self.arrivals.compactMap(\.page) where page.zoomHost == host { page.zoomFactor = factor }
    }

    func resetZoomAndScaleFactors() {
        setZoomFactor(1)
        isPageScaled = false
    }

    func pinch() { isPageScaled = true }

    func savePage() {}

    /// A placeholder for the engine's print preview: a sheet-sized view whose Cancel closes it, as the preview's does.
    func print() {
        guard webDialog == nil, crash == nil else { return }
        let view = NSHostingView(
            rootView: StubWebDialogView(title: title) { [weak self] in
                guard let self, let shown = webDialog else { return }
                webDialog = nil
                continuation?.yield(.webDialogClosed(shown))
            })
        view.sizingOptions = []
        let dialog = WebDialog(
            title: "", accessibleTitle: "Print", preferredSize: CGSize(width: 983, height: 660),
            minimumSize: CGSize(width: 1, height: 1), view: view)
        webDialog = dialog
        continuation?.yield(.webDialog(dialog))
    }

    func stopLoading() { finishLoading() }
    func loadIfNecessary() {}

    /// As Chromium's tab strip: one active page per window, and only it shows its permission request.
    func activate() {
        if let previous = Self.activePages[windowID]?.page, previous !== self { previous.closePermissionRequest() }
        Self.activePages[windowID] = Arrival(self)
        showPermissionRequest()
        if let window = hostingView.window, window.isKeyWindow { window.makeFirstResponder(hostingView) }
    }

    func move(toWindow windowID: UUID) {
        guard windowID != self.windowID else { return }
        if Self.activePages[self.windowID]?.page === self { Self.activePages[self.windowID] = nil }
        closePermissionRequest()
        self.windowID = windowID
        Self.arrive(self)
    }

    var frameIDs: [PageFrameID] { [] }
    func insertStyleSheet(_ css: String, in frame: PageFrameID) async -> StyleSheetResult { .unsupported }

    func snapshot(_ completion: @escaping @MainActor (NSImage?) -> Void) {
        let view = hostingView
        guard view.bounds.width > 0, view.bounds.height > 0,
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { return completion(nil) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        completion(image)
    }

    func startObservingThumbnails() {
        guard !isObservingThumbnails else { return }
        isObservingThumbnails = true
        if let thumbnail { continuation?.yield(.thumbnail(thumbnail)) }
    }

    func stopObservingThumbnails() { isObservingThumbnails = false }

    func requestThumbnail() {
        startObservingThumbnails()
        DispatchQueue.main.async { [weak self] in self?.makeThumbnail() }
    }

    /// The page's view as it is drawn, in its display's colours at a pixel a point, as the engine's is; nothing
    /// while it loads or unobserved. The engine's moments: after a load, as the page leaves its window, on request.
    private func makeThumbnail() {
        guard isObservingThumbnails, navigationResult != nil else { return }
        snapshot { [weak self] image in
            guard let self, let image, let bitmap = image.representations.first as? NSBitmapImageRep else { return }
            let thumbnail = NSImage(size: NSSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
            thumbnail.addRepresentation(bitmap)
            self.thumbnail = thumbnail
            continuation?.yield(.thumbnail(thumbnail))
        }
    }

    private func askToLeave() async -> Bool {
        guard asksBeforeClosing else { return true }
        return await withCheckedContinuation { continuation in
            ask(.beforeUnload(isReload: false), title: "Leave site?") {
                continuation.resume(returning: $0)
            }
        }
    }

    func close() {
        guard asksBeforeClosing else { return closeItself() }
        ask(.beforeUnload(isReload: false), title: "Leave site?") { [weak self] accepted in
            if accepted { self?.closeItself() } else { self?.continuation?.yield(.closeCancelled) }
        }
    }

    func toggleVideo() {
        isPlayingVideo.toggle()
        hasPlayedVideo = true
    }

    func play() { if hasPlayedVideo { isPlayingVideo = true } }
    func pause() { isPlayingVideo = false }
    func playNextTrack() {}
    func playPreviousTrack() {}
    func setVolume(_ volume: Double) { self.volume = volume }
    func toggleMicrophone() { saysMicrophoneOff.toggle() }
    func toggleCamera() { saysCameraOff.toggle() }

    var position: MediaPosition? {
        guard hasPlayedVideo else { return nil }
        let time = videoTime + (isPlayingVideo ? Date.now.timeIntervalSince(videoMoved) : 0)
        return MediaPosition(
            currentTime: time.truncatingRemainder(dividingBy: Self.videoDuration), duration: Self.videoDuration,
            playbackRate: isPlayingVideo ? 1 : 0)
    }

    func seek(toSeconds seconds: Int) {
        videoTime = TimeInterval(seconds)
        videoMoved = .now
    }

    /// As the engine: one controller for the page's life, shown and hidden as picture-in-picture starts and ends,
    /// and a paused video may enter too.
    func requestPictureInPicture() -> Bool {
        guard hasPlayedVideo, !isInPictureInPicture else { return false }
        if pictureInPictureController == nil {
            let view = NSHostingView(rootView: StubVideoView())
            view.sizingOptions = []
            let controller = PictureInPictureController(
                view: view, sourceBounds: CGRect(x: 0, y: 0, width: 640, height: 360))
            pictureInPictureController = controller
            continuation?.yield(.pictureInPicture(.created(controller)))
        }
        isInPictureInPicture = true
        continuation?.yield(.pictureInPicture(.resolutionChanged(CGSize(width: 1280, height: 720))))
        continuation?.yield(.pictureInPicture(.playPauseVisibilityChanged(true)))
        continuation?.yield(.pictureInPicture(.playbackStateChanged(isPlayingVideo ? .playing : .paused)))
        continuation?.yield(.pictureInPicture(.show))
        return true
    }

    func requestPictureInPictureForMutedVideo() -> Bool { false }

    func exitPictureInPicture(pausing: Bool) -> Bool {
        guard isInPictureInPicture else { return false }
        isInPictureInPicture = false
        if pausing { isPlayingVideo = false }
        continuation?.yield(.pictureInPicture(.hide))
        return true
    }

    func drop() {
        load?.cancel()
        if pictureInPictureController != nil {
            pictureInPictureController = nil
            continuation?.yield(.pictureInPicture(.destroyed))
        }
        if let webDialog {
            self.webDialog = nil
            continuation?.yield(.webDialogClosed(webDialog))
        }
        if Self.activePages[windowID]?.page === self { Self.activePages[windowID] = nil }
        continuation?.finish()
        continuation = nil
        Self.arrivals.removeAll { $0.page == nil || $0.page === self }
    }

    func open(_ disposition: OpenDisposition, byPage: Bool = true) {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        StubPage.openedCount += 1
        components.path = "/opened-\(StubPage.openedCount)"
        components.query = nil
        guard let target = components.url else { return }
        let opened = StubPage(id: UUID(), windowID: windowID, context: context)
        opened.load(target)
        continuation?.yield(.opened(opened, url: target, disposition: .withModifiers(disposition), byPage: byPage))
    }

    fileprivate func linkTarget(crossOrigin: Bool, long: Bool = false) -> URL? {
        guard let url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if crossOrigin {
            components.host = "other." + (components.host ?? "stub")
            components.path = "/linked"
        } else {
            components.path = "/followed" + String(repeating: "/a-long-address", count: long ? 12 : 0)
            components.query = nil
        }
        return components.url
    }

    fileprivate static let signInLink = URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!

    fileprivate func loadThroughSignInPage() {
        guard let target = linkTarget(crossOrigin: true) else { return }
        load(StubPage.signInLink)
        redirect = target
    }

    fileprivate func follow(_ target: URL) {
        let held = NSEvent.modifierFlags.intersection([.shift, .command, .control, .option])
        guard held == .shift || held == [.command, .shift] || navigationPolicy?(target) == .newPage else {
            return load(target)
        }
        let opened = StubPage(id: UUID(), windowID: windowID, context: context)
        opened.load(target)
        let disposition = OpenDisposition.withModifiers(held == .shift ? .newWindow : .foregroundTab)
        continuation?.yield(.opened(opened, url: target, disposition: disposition, byPage: true))
    }

    func followLater() {
        guard let target = linkTarget(crossOrigin: true) else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.follow(target)
        }
    }

    /// A short stand-in for the engine's page menu: the items the app's own parts answer.
    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(StubMenuItem("Back", enabled: canGoBack) { [weak self] in self?.goBack() })
        menu.addItem(StubMenuItem("Forward", enabled: canGoForward) { [weak self] in self?.goForward() })
        menu.addItem(StubMenuItem("Reload") { [weak self] in self?.reload() })
        menu.addItem(.separator())
        menu.addItem(StubMenuItem("Open Link in New Tab") { [weak self] in self?.open(.backgroundTab, byPage: false) })
        menu.addItem(
            StubMenuItem("Open Link in New Window") { [weak self] in self?.open(.newWindow, byPage: false) })
        menu.addItem(
            StubMenuItem("Open Link in Split View") { [weak self] in self?.open(.splitView, byPage: false) })
        if !context.isIncognito, let url {
            menu.addItem(
                StubMenuItem("Open Link in Little Ody") { [weak self] in
                    self?.continuation?.yield(.openLinkInLittleWindow(url.appending(path: "little")))
                })
            menu.addItem(
                StubMenuItem("Open Link in Incognito Window") { [weak self] in
                    self?.continuation?.yield(.openLinkInIncognitoWindow(url.appending(path: "incognito")))
                })
        }
        return menu
    }

    func download(failing: Bool = false) {
        context.stubDownloads.start(from: self, failing: failing)
    }

    /// As the Chrome Web Store's Add button: the engine asks through the page before it installs.
    func addExtension() {
        guard let entry = extensions.nextToInstall else { return }
        let request = PageExtensionRequest(
            kind: .install, extensionID: entry.item.id, name: entry.item.name,
            icon: StubExtensions.icon(for: entry.item.id), permissions: entry.permissions
        ) { [extensions] accepted in
            if accepted { extensions.install(entry.item) }
        }
        continuation?.yield(.extensionRequest(request))
    }

    func askToRemove(_ item: BrowserExtension) {
        let request = PageExtensionRequest(kind: .uninstall, extensionID: item.id, name: item.name) {
            [extensions] accepted in
            if accepted { extensions.uninstall(item.id) }
        }
        continuation?.yield(.extensionRequest(request))
    }

    func signIn(changingPassword: Bool = false) {
        continuation?.yield(.passwordSaveRequest(PagePasswordSaveRequest(isUpdate: changingPassword) { _ in }))
    }

    func payByCard() {
        continuation?.yield(.creditCardInfoSaveRequest(PageAutofillSaveRequest { _ in }))
    }

    func sendAddress() {
        continuation?.yield(.addressEntrySaveRequest(PageAutofillSaveRequest { _ in }))
    }

    static func active(in windowID: UUID) -> StubPage? { activePages[windowID]?.page }

    func crashRenderer() {
        load?.cancel()
        isLoading = false
        crash = .crashed
    }

    private static var lastTabSessionID: Int32 = 0
    private static func nextTabSessionID() -> Int32 {
        lastTabSessionID += 1
        return lastTabSessionID
    }

    private static var records: [PageSessionID: (history: [URL], position: Int)] = [:]
    private static var lastSessionID: Int32 = 0

    func closeItself() {
        Self.lastSessionID += 1
        let sessionID = PageSessionID(rawValue: Self.lastSessionID)
        Self.records[sessionID] = (history, historyIndex)
        continuation?.yield(.closed(sessionID))
        drop()
    }

    func duplicate() -> (any Page)? {
        guard history.indices.contains(historyIndex) else { return nil }
        let page = StubPage(id: UUID(), windowID: windowID, context: context)
        page.history = history
        page.historyIndex = historyIndex
        page.show(history[historyIndex])
        return page
    }

    static func restore(
        _ sessionID: PageSessionID, id: UUID, windowID: UUID, context: StubBrowserContext
    ) -> StubPage? {
        guard let record = records.removeValue(forKey: sessionID), record.history.indices.contains(record.position)
        else { return nil }
        let page = StubPage(id: id, windowID: windowID, context: context)
        page.history = record.history
        page.historyIndex = record.position
        page.show(record.history[record.position])
        return page
    }

    func alert() { ask(.alert, message: "Hello from the stub page") { _ in } }

    func confirm() { ask(.confirm, message: "Leave the stub page?") { _ in } }

    func prompt() { ask(.prompt(defaultText: "default text"), message: "What is your name?") { _ in } }

    /// As Chrome and Arc: an alert from a hidden page returns at once and its panel waits for the page to be shown.
    func alertLater() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.ask(.alert, message: "Delayed alert") { _ in }
        }
    }

    private func ask(
        _ kind: PageDialog.Kind, title: String? = nil, message: String = "Changes you made may not be saved.",
        reply: @escaping (Bool) -> Void
    ) {
        if suppressesDialogs {
            return reply(
                kind == .alert || kind == .beforeUnload(isReload: true) || kind == .beforeUnload(isReload: false))
        }
        dialogsShown += 1
        let host = url?.host().map { "\($0) says" } ?? ""
        let dialog = PageDialog(
            kind: kind, title: title ?? host, message: message,
            offersSuppression: kind != .beforeUnload(isReload: false) && kind != .beforeUnload(isReload: true)
                && dialogsShown >= 7
        ) { [weak self] accepted, _, suppress in
            if suppress { self?.suppressesDialogs = true }
            reply(accepted)
            if case .beforeUnload = kind { Self.showNextLeaveDialog(after: true) }
        }
        if case .beforeUnload = kind {
            Self.leaveDialogs.append { [weak self] in
                guard let self else { return Self.showNextLeaveDialog(after: true) }
                pendingDialog = dialog
                if hostingView.window == nil { continuation?.yield(.wantsActivation) } else { showPendingDialog() }
            }
            return Self.showNextLeaveDialog(after: false)
        }
        guard hostingView.window != nil else {
            guard kind == .alert else { return reply(false) }
            pendingDialog = dialog
            return
        }
        continuation?.yield(.dialog(dialog))
    }

    // Chromium shows `beforeunload` dialogs app-modally: one at a time across pages, each bringing its tab forward.
    private static var leaveDialogs: [() -> Void] = []
    private static var showingLeaveDialog = false

    private static func showNextLeaveDialog(after answered: Bool) {
        if answered { showingLeaveDialog = false }
        guard !showingLeaveDialog, !leaveDialogs.isEmpty else { return }
        showingLeaveDialog = true
        leaveDialogs.removeFirst()()
    }

    private func showPendingDialog() {
        guard hostingView.window != nil, let dialog = pendingDialog else { return }
        pendingDialog = nil
        continuation?.yield(.dialog(dialog))
    }

    // As Chromium's request manager: one request shown per page at a time, the rest queued; a site's answer is kept
    // in its settings, by host and across profiles.
    private static var activePages: [UUID: Arrival] = [:]
    static var siteSettings: [String: SiteSettingValue] = [:]

    private static func setting(_ kind: PermissionKind, host: String) -> SiteSettingValue? {
        kind.siteSettingType.flatMap { siteSettings["\(host) \($0)"] }
    }

    func askPermission(_ kinds: [PermissionKind]) {
        guard let host = url?.host() else { return }
        let open = kinds.filter { Self.setting($0, host: host) == nil }
        guard !open.isEmpty else { return }
        permissionQueue.append(open)
        showPermissionRequest()
    }

    func askPermissionLater(_ kinds: [PermissionKind]) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.askPermission(kinds)
        }
    }

    private func showPermissionRequest() {
        guard shownPermissionRequest == nil, Self.activePages[windowID]?.page === self,
            let kinds = permissionQueue.first, let host = url?.host()
        else { return }
        let request = PagePermissionRequest(nameOrOrigin: host, kinds: kinds) { [weak self] response in
            self?.permissionAnswered(response, host: host, kinds: kinds)
        }
        shownPermissionRequest = request
        continuation?.yield(.permissionRequest(request))
    }

    /// As a page's `getUserMedia`: capture starts once the host may use both.
    func toggleCapture() {
        if isCameraOn || isMicrophoneOn {
            isCameraOn = false
            isMicrophoneOn = false
            return
        }
        guard let host = url?.host() else { return }
        let allowed = { (kind: PermissionKind) in Self.setting(kind, host: host) == .allow }
        guard allowed(.camera), allowed(.microphone) else {
            return askPermission([.camera, .microphone])
        }
        isCameraOn = true
        isMicrophoneOn = true
    }

    private func permissionAnswered(_ response: PermissionResponse, host: String, kinds: [PermissionKind]) {
        if response == .allow || response == .deny {
            for type in kinds.compactMap(\.siteSettingType) {
                Self.siteSettings["\(host) \(type)"] = response == .allow ? .allow : .block
            }
        }
        permissionQueue.removeFirst()
        closePermissionRequest()
        Task { [weak self] in self?.showPermissionRequest() }
    }

    /// The request stays queued and is asked again when the page is active.
    private func closePermissionRequest() {
        guard let request = shownPermissionRequest else { return }
        shownPermissionRequest = nil
        continuation?.yield(.permissionRequestClosed(request))
    }

    func askForFocus() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.continuation?.yield(.wantsActivation)
        }
    }

    private func show(_ url: URL) {
        self.url = url
        redirect = nil
        zoomFactor = zoomHost.flatMap { Self.zoomFactors[$0] } ?? 1
        isPageScaled = false
        startLoading()
    }

    private func startLoading() {
        statusText = nil
        load?.cancel()
        isCameraOn = false
        isMicrophoneOn = false
        permissionQueue = []
        closePermissionRequest()
        crash = nil
        navigationResult = nil
        thumbnail = nil
        isLoading = true
        loadProgress = 0.1
        load = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.finishLoading()
        }
    }

    /// A host ending in `.invalid` fails to load, as a site that can't be reached does; one starting with `orange.`
    /// paints an orange page.
    private func finishLoading() {
        load?.cancel()
        load = nil
        if let redirect {
            url = redirect
            history[historyIndex] = redirect
            self.redirect = nil
        }
        committedURL = url
        if let url {
            let failed = url.host()?.hasSuffix(".invalid") == true
            title = StubPage.title(for: url)
            if !failed { context.didVisit(HistoryEntry(url: url, title: title, visitTime: .now)) }
            favicon = failed ? nil : StubPage.icon(for: url)
            navigationResult = failed ? .failed : .loaded
            rootBackgroundColor = url.host()?.hasPrefix("orange.") == true ? .orange : .white
        }
        isLoading = false
        loadProgress = 1
        DispatchQueue.main.async { [weak self] in self?.makeThumbnail() }
    }

    private static var openedCount = 0

    private static func title(for url: URL) -> String {
        guard let host = url.host()?.replacingOccurrences(of: "www.", with: "") else { return url.absoluteString }
        return url.path().count > 1 ? host + url.path() : host
    }

    /// None for an address without a host, as a page with no icon has in Chromium.
    static func icon(for url: URL) -> NSImage? {
        guard let host = url.host()?.replacingOccurrences(of: "www.", with: "") else { return nil }
        let hue = Double(host.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360
        let letter = String(host.prefix(1)).uppercased()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: NSColor.white,
        ]
        return NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor(hue: hue, saturation: 0.5, brightness: 0.7, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            let size = letter.size(withAttributes: attributes)
            letter.draw(
                at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2),
                withAttributes: attributes)
            return true
        }
    }
}

final class StubMenuItem: NSMenuItem {
    private var run: () -> Void = {}

    convenience init(_ title: String, enabled: Bool = true, run: @escaping () -> Void) {
        self.init(title: title, action: #selector(choose), keyEquivalent: "")
        self.run = run
        target = self
        isEnabled = enabled
    }

    @objc private func choose() { run() }
}

private final class StubHostingView: NSHostingView<StubPageView> {
    var movedToWindow: () -> Void = {}
    var leavingWindow: () -> Void = {}
    var contextMenu: () -> NSMenu? = { nil }
    var consumesKey: (NSEvent) -> Bool = { _ in false }
    var focusChanged: (Bool) -> Void = { _ in }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu() }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        focusChanged(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged(false)
        return true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window != nil, !isHiddenOrHasHiddenAncestor, consumesKey(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if window != nil, newWindow == nil { leavingWindow() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        movedToWindow()
    }
}

private struct StubPageView: View {
    weak var page: StubPage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 12) {
            if let page {
                Text(page.title)
                    .font(.system(size: 24, weight: .medium, design: .rounded))
                Text(page.url?.absoluteString ?? "")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("Stub engine")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                if page.url != nil {
                    VStack(spacing: 8) {
                        HStack(spacing: 16) {
                            Button("Open a page") { page.open(.foregroundTab) }
                            Button("Open in background") { page.open(.backgroundTab) }
                            Button("Shift-click a link") { page.open(.newWindow) }
                            Button("Select the title") { page.selectTitle() }
                        }
                        HStack(spacing: 16) {
                            linkButton("Follow a link on this host", page: page, crossOrigin: false)
                            linkButton("Click a link to another host", page: page, crossOrigin: true)
                            linkButton("A long link", page: page, crossOrigin: false, long: true)
                            linkButton("A link to a sign-in page", page: page, to: StubPage.signInLink)
                            Button("Load a sign-in page that redirects") { page.loadThroughSignInPage() }
                            Button("A link to another host in 3 s") { page.followLater() }
                            Button("Ask for focus in 3 s") { page.askForFocus() }
                            Button("Crash the renderer") { page.crashRenderer() }
                            Button("Close itself") { page.closeItself() }
                        }
                        HStack(spacing: 16) {
                            Button("Alert") { page.alert() }
                            Button("Confirm") { page.confirm() }
                            Button("Prompt") { page.prompt() }
                            Button("Alert in 3 s") { page.alertLater() }
                            Toggle("Ask before closing", isOn: Bindable(page).asksBeforeClosing)
                                .toggleStyle(.checkbox)
                            Toggle("Consume shortcuts", isOn: Bindable(page).consumesShortcuts)
                                .toggleStyle(.checkbox)
                        }
                        HStack(spacing: 16) {
                            Button("Ask for location") { page.askPermission([.geolocation]) }
                            Button("Ask for notifications") { page.askPermission([.notifications]) }
                            Button("Ask for camera and microphone") { page.askPermission([.camera, .microphone]) }
                            Button("Ask for location and notifications") {
                                page.askPermission([.geolocation])
                                page.askPermission([.notifications])
                            }
                            Button("Ask for location in 3 s") { page.askPermissionLater([.geolocation]) }
                            Button(page.isCameraOn ? "Stop capturing" : "Capture camera and microphone") {
                                page.toggleCapture()
                            }
                        }
                        HStack(spacing: 16) {
                            Button("Download a file") { page.download() }
                            Button("Download a file that fails") { page.download(failing: true) }
                            Button("Add an extension") { page.addExtension() }
                            Button("Sign in") { page.signIn() }
                            Button("Sign in with a new password") { page.signIn(changingPassword: true) }
                            Button("Pay by card") { page.payByCard() }
                            Button("Send an address") { page.sendAddress() }
                            Button(page.isPlayingVideo ? "Pause the video" : "Play a video") { page.toggleVideo() }
                            Button("Ask for picture-in-picture") { _ = page.requestPictureInPicture() }
                            Button("Pinch to zoom") { page.pinch() }
                        }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                    .padding(.top, 8)
                }
            }
        }
        .scaleEffect(CGFloat(page.map { $0.zoomFactor * ($0.isPageScaled ? 1.5 : 1) } ?? 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(Color(nsColor: page?.rootBackgroundColor ?? .textBackgroundColor))
        .environment(\.colorScheme, page?.rootBackgroundColor == nil ? colorScheme : .light)
    }

    @ViewBuilder
    private func linkButton(_ title: String, page: StubPage, crossOrigin: Bool, long: Bool = false) -> some View {
        if let url = page.linkTarget(crossOrigin: crossOrigin, long: long) { linkButton(title, page: page, to: url) }
    }

    private func linkButton(_ title: String, page: StubPage, to url: URL) -> some View {
        let text = url.absoluteString
        return Button(title) { page.follow(url) }
            .onHover { inside in
                if inside { page.statusText = text } else if page.statusText == text { page.statusText = nil }
            }
    }
}

private struct StubVideoView: View {
    var body: some View {
        ZStack {
            Color.black
            Text("Stub video")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

private struct StubWebDialogView: View {
    let title: String
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text("Stub print preview")
                .font(.system(size: 15, weight: .semibold))
            Text(title)
                .foregroundStyle(.secondary)
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PermissionKind {
    fileprivate var siteSettingType: SiteSettingType? {
        switch self {
        case .geolocation: .geolocation
        case .notifications: .notifications
        case .camera: .camera
        case .microphone: .microphone
        case .clipboard: .clipboardReadWrite
        default: nil
        }
    }
}
