import AppKit

// Swift's view of OdyCore's Objective-C classes (`core/objc/ODYCore.h`). The framework is loaded at run time, so these
// protocols name the same selectors and instances are cast with `unsafeBitCast`. Keep both sides in step.

@MainActor @objc protocol CoreEngine: NSObjectProtocol {
    @objc(setBlockLists:completion:) func setBlockLists(_ lists: [String], completion: @escaping (Bool) -> Void)
    @objc(setAdBlockExcludedHosts:) func setAdBlockExcludedHosts(_ hosts: [String])
    @objc(profileWithIdentifier:incognito:) func profile(identifier: String, incognito: Bool) -> CoreProfile
    /// `ODYProfileAttributes`, which Swift can't check against `CoreProfileAttributes`.
    func availableProfileAttributes() -> [NSObject]
    /// `ODYImportSource`s, which Swift can't check against `CoreImportSource`.
    @objc(availableImportSources:) func availableImportSources(_ completion: @escaping ([NSObject]) -> Void)
    /// `ODYImportSourceProfile`s, which Swift can't check against `CoreImportSourceProfile`.
    @objc(loadImportSourceProfiles:completion:)
    func loadImportSourceProfiles(_ sourceID: Int, completion: @escaping ([NSObject]) -> Void)
    @objc(createProfileWithIdentifier:name:completion:) func createProfile(
        identifier: String, name: String, completion: @escaping (Bool) -> Void)
    @objc(deleteProfileWithIdentifier:) func deleteProfile(identifier: String) -> Bool
    @objc(attachWindow:withIdentifier:) func attach(_ window: NSWindow, identifier: String)
    @objc(closeWindowWithIdentifier:) func closeWindow(identifier: String)
    @objc(askToLeaveWindowWithIdentifier:completion:) func askToLeaveWindow(
        identifier: String, completion: @escaping (Bool) -> Void)
    @objc(setRestoresLastSession:) func setRestoresLastSession(_ restores: Bool)
    func finishedRestoringWindows()
    func saveSessionsForQuit()
    @objc(shutDownForQuit:) func shutDownForQuit(_ completion: @escaping () -> Void)
}

@MainActor @objc protocol CoreProfileAttributes: NSObjectProtocol {
    var identifier: String { get }
    var name: String { get }
}

@MainActor @objc protocol CoreSiteSetting: NSObjectProtocol {
    var type: Int { get }
    var value: Int { get }
}

@MainActor @objc protocol CoreImportSource: NSObjectProtocol {
    var sourceID: Int { get }
    var type: Int { get }
    var appPath: String { get }
}

@MainActor @objc protocol CoreImportSourceProfile: NSObjectProtocol {
    var name: String { get }
    var profileName: String { get }
    var type: Int { get }
    var sourcePath: String { get }
    var supportedCategories: Int { get }
}

@MainActor @objc protocol CoreBookmarkTreeNode: NSObjectProtocol {
    var title: String { get }
    var url: String? { get }
    var isFolder: Bool { get }
    /// `ODYBookmarkTreeNode`s, which Swift can't check against `CoreBookmarkTreeNode`.
    var children: [NSObject] { get }
}

@MainActor @objc protocol CoreHistoryEntry: NSObjectProtocol {
    var url: String { get }
    var title: String { get }
    @objc optional var visitTime: Date { get }
}

@MainActor @objc protocol CoreDownload: NSObjectProtocol {
    var identifier: String { get }
    var state: Int { get }
    var receivedBytes: Int64 { get }
    var totalBytes: Int64 { get }
    var bytesPerSecond: Int64 { get }
    var remainingSeconds: Int64 { get }
    var targetFileURL: URL? { get }
    var sourceURL: URL? { get }
    var sourceDomain: String? { get }
    var startTime: Date { get }
    var isPaused: Bool { get }
    var page: CorePage? { get }
}

@MainActor @objc protocol CoreDownloadsDelegate: NSObjectProtocol {
    /// `ODYDownload`s, which Swift can't check against `CoreDownload`.
    @objc(downloadsDidInitialize:) func downloadsDidInitialize(_ downloads: [NSObject])
    @objc(downloadWasCreated:) func downloadWasCreated(_ download: CoreDownload)
    @objc(downloadWasUpdated:) func downloadWasUpdated(_ download: CoreDownload)
    @objc(downloadWasRemovedWithIdentifier:) func downloadWasRemoved(identifier: String)
}

@MainActor @objc protocol CoreDownloads: NSObjectProtocol {
    var delegate: CoreDownloadsDelegate? { get set }
    @objc(pauseDownloadWithIdentifier:) func pauseDownload(identifier: String)
    @objc(resumeDownloadWithIdentifier:) func resumeDownload(identifier: String)
    @objc(cancelDownloadWithIdentifier:) func cancelDownload(identifier: String)
    @objc(removeDownloadWithIdentifier:) func removeDownload(identifier: String)
}

@MainActor @objc protocol CorePreferencesDelegate: NSObjectProtocol {
    @objc(preferencesDidChange:) func preferencesDidChange(_ preferences: CorePreferences)
}

@MainActor @objc protocol CoreSearchEngine: NSObjectProtocol {
    var name: String { get }
    var keyword: String { get }
    var url: String { get }
    var faviconURL: URL? { get }
    var isPrepopulated: Bool { get }
    var isActive: Bool { get }
}

@MainActor @objc protocol CorePreferences: NSObjectProtocol {
    var delegate: CorePreferencesDelegate? { get set }
    var downloadDirectory: URL? { get set }
    var asksWhereToSaveDownloads: Bool { get set }
    /// `ODYSearchEngine`s, which Swift can't check against `CoreSearchEngine`.
    var searchEngines: [NSObject]? { get }
    var defaultSearchEngine: CoreSearchEngine? { get }
    var searchSuggestEnabled: Bool { get set }
    @objc(setDefaultSearchEngineWithKeyword:) func setDefaultSearchEngine(keyword: String)
    @objc(addSearchEngineWithName:keyword:url:faviconURL:)
    func addSearchEngine(name: String, keyword: String, url: String, faviconURL: URL?)
}

@MainActor @objc protocol CoreAutocompleteMatch: NSObjectProtocol {
    var type: String { get }
    var contents: String { get }
    var matchDescription: String { get }
    var destinationURL: URL? { get }
    var fillIntoEdit: String { get }
    var inlineAutocompletion: String { get }
    var relevance: Int { get }
    var allowedToBeDefault: Bool { get }
    var isDeletable: Bool { get }
    var isFromPrevious: Bool { get }
    var additionalInfo: [String: String] { get }
}

@MainActor @objc protocol CoreAutocompleteResult: NSObjectProtocol {
    /// `ODYAutocompleteMatch`es, which Swift can't check against `CoreAutocompleteMatch`.
    var combinedMatches: [NSObject] { get }
    var perProviderMatches: [NSObject] { get }
}

@MainActor @objc protocol CoreAutocomplete: NSObjectProtocol {
    /// `completion` gets an `ODYAutocompleteResult`, which Swift can't check against `CoreAutocompleteResult`.
    @objc(startWithText:cursorPosition:preventInlineAutocomplete:startFresh:keyword:currentURL:completion:)
    func start(
        text: String, cursorPosition: UInt, preventInlineAutocomplete: Bool, startFresh: Bool, keyword: String?,
        currentURL: URL?, completion: @escaping (NSObject, Bool) -> Void)
    func stop()
    @objc(deleteMatch:) func delete(_ match: CoreAutocompleteMatch)
}

@MainActor @objc protocol CoreExtension: NSObjectProtocol {
    var identifier: String { get }
    var name: String { get }
    var extensionDescription: String { get }
    var version: String { get }
    var isEnabled: Bool { get }
    var hasAction: Bool { get }
    var isFromWebstore: Bool { get }
}

@MainActor @objc protocol CoreExtensionsDelegate: NSObjectProtocol {
    /// `ODYExtension`s, which Swift can't check against `CoreExtension`.
    @objc(extensionsDidInitialize:) func extensionsDidInitialize(_ extensions: [NSObject])
    @objc(extensionWasInstalled:) func extensionWasInstalled(_ extension: CoreExtension)
    @objc(extensionWasUninstalledWithIdentifier:) func extensionWasUninstalled(identifier: String)
    @objc(extensionWasEnabled:) func extensionWasEnabled(_ extension: CoreExtension)
    @objc(extensionWasDisabled:) func extensionWasDisabled(_ extension: CoreExtension)
}

@MainActor @objc protocol CoreExtensions: NSObjectProtocol {
    var delegate: CoreExtensionsDelegate? { get set }
    func installJSONFormatter()
    @objc(setExtensionWithIdentifier:enabled:) func setExtension(identifier: String, enabled: Bool)
    @objc(uninstallExtensionWithIdentifier:) func uninstallExtension(identifier: String)
}

@MainActor @objc protocol CoreExtensionToolbarAction: NSObjectProtocol {
    var identifier: String { get }
    var accessibleName: String { get }
    var tooltip: String { get }
    var icon: NSImage? { get }
    var isEnabled: Bool { get }
    var pinnedPosition: Int { get }
}

@MainActor @objc protocol CoreBrowserDelegate: NSObjectProtocol {
    /// `ODYExtensionToolbarAction`s, which Swift can't check against `CoreExtensionToolbarAction`.
    @objc(browser:didUpdateExtensionToolbarActions:)
    func browser(_ browser: CoreBrowser, didUpdateExtensionToolbarActions actions: [NSObject])
    @objc(browser:didOpenExtensionPopup:view:size:)
    func browser(_ browser: CoreBrowser, didOpenExtensionPopup extensionIdentifier: String, view: NSView, size: NSSize)
    @objc(browser:didResizeExtensionPopup:) func browser(_ browser: CoreBrowser, didResizeExtensionPopup size: NSSize)
    @objc(browserDidCloseExtensionPopup:) func browserDidCloseExtensionPopup(_ browser: CoreBrowser)
    @objc(browser:didOpenPage:active:) func browser(_ browser: CoreBrowser, didOpen page: CorePage, active: Bool)
    /// `ODYPage`s, which Swift can't check against `CorePage`.
    @objc(browser:didRestorePages:lastSessionIDs:)
    func browser(_ browser: CoreBrowser, didRestore pages: [NSObject], lastSessionIDs: [NSNumber])
}

@MainActor @objc protocol CoreBrowser: NSObjectProtocol {
    @objc(executeExtensionAction:) func executeExtensionAction(_ identifier: String)
    @objc(setExtension:pinned:) func setExtension(_ identifier: String, pinned: Bool)
    @objc(showExtensionContextMenu:) func showExtensionContextMenu(_ identifier: String)
    func focusExtensionPopup()
    func closeExtensionPopup()
}

@MainActor @objc protocol CoreImportDelegate: NSObjectProtocol {
    @objc(didImportCategoryStart:) func didImportCategoryStart(_ category: Int)
    @objc(didImportCategoryEnd:error:) func didImportCategoryEnd(_ category: Int, error: String?)
    @objc(didImportEnd:) func didImportEnd(_ error: String?)
}

@MainActor @objc protocol CoreProfile: NSObjectProtocol {
    var downloads: CoreDownloads { get }
    var preferences: CorePreferences { get }
    var extensions: CoreExtensions { get }
    @objc(browserInWindow:popup:delegate:)
    func browser(inWindow windowIdentifier: String, popup: Bool, delegate: CoreBrowserDelegate) -> CoreBrowser
    /// `ODYSiteSetting`s, which Swift can't check against `CoreSiteSetting`.
    @objc(changedSiteSettingsForURL:) func changedSiteSettings(for url: URL) -> [NSObject]?
    @objc(setSiteSetting:to:forURL:) func setSiteSetting(_ type: Int, to value: Int, for url: URL)
    @objc(loadDocumentAtURL:completion:)
    func loadDocument(at url: URL, completion: @escaping (String, Int, Data?) -> Void)
    @objc(importFromProfileAtPath:sourceType:categories:delegate:)
    func importFromProfile(atPath path: String, sourceType: Int, categories: Int, delegate: CoreImportDelegate)
    /// `ODYBookmarkTreeNode`s, which Swift can't check against `CoreBookmarkTreeNode`.
    @objc(getImportedBookmarksTree:) func importedBookmarksTree(_ completion: @escaping ([NSObject]) -> Void)
    func clearBookmarks()
    @objc(importPasswords:completion:) func importPasswords(_ path: String, completion: @escaping (Int) -> Void)
    /// `ODYHistoryEntry`s, which Swift can't check against `CoreHistoryEntry`.
    @objc(queryHistoryWithSearchText:maxResults:completion:)
    func queryHistory(searchText: String, maxResults: Int, completion: @escaping ([NSObject]) -> Void)
    @objc(faviconForPageURL:completion:)
    func favicon(forPageURL url: String, completion: @escaping (NSImage?) -> Void)
    func makeAutocomplete() -> CoreAutocomplete
    @objc(createPageInWindow:restoringSessionID:delegate:completion:)
    func createPage(
        inWindow windowIdentifier: String, restoringSessionID sessionID: Int32, delegate: CorePageDelegate?,
        completion: @escaping (CorePage?, Bool) -> Void)
    func setUserVisibleName(_ name: String)
}

@MainActor @objc protocol CorePage: NSObjectProtocol {
    var delegate: CorePageDelegate? { get set }
    var view: NSView? { get }
    var url: URL? { get }
    var committedURL: URL? { get }
    var title: String { get }
    var devToolsTargetID: String { get }
    var isLoading: Bool { get }
    var loadProgress: Double { get }
    var tabSessionID: Int32 { get }
    var profileID: String { get }
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    var favicon: NSImage? { get }
    var securityLevel: Int { get }
    var fullscreenOrigin: String? { get }
    func exitFullscreen()
    var rootBackgroundColor: NSColor? { get }
    var isReadyToDisplay: Bool { get }
    var navigationResult: Int { get }
    var isCameraOn: Bool { get }
    var isMicrophoneOn: Bool { get }
    var isRecording: Bool { get }
    var isAudible: Bool { get }
    var muted: Bool { @objc(isMuted) get set }
    var hasFocus: Bool { get }
    var selectedText: String { get }
    var zoomFactor: Float { get set }
    var isPageScaled: Bool { get }
    var mediaSessionStatus: Int { get }
    var mediaContentType: Int { get }
    var mediaSessionHasNextTrack: Bool { get }
    var mediaSessionHasPreviousTrack: Bool { get }
    var isMediaSessionMuted: Bool { get }
    var mediaSessionVolume: Double { get set }
    var mediaSessionCanToggleMicrophone: Bool { get }
    var mediaSessionCanToggleCamera: Bool { get }
    var isMediaSessionMicrophoneOn: Bool { get }
    var isMediaSessionCameraOn: Bool { get }
    var mediaSessionPosition: CorePageMediaPosition? { get }
    var devTools: CorePageDevTools { get }
    @objc(loadURL:) func load(_ url: URL)
    func goBack()
    func goForward()
    func reload()
    func reloadBypassingCache()
    func resetZoomAndScaleFactors()
    func savePage()
    func print()
    func stopLoading()
    func loadIfNecessary()
    func activate()
    @objc(findText:forward:findMatch:) func find(_ text: String, forward: Bool, findMatch: Bool)
    func stopFinding()
    @objc(moveToWindowWithIdentifier:) func move(toWindowIdentifier identifier: String)
    func clonePage() -> CorePage?
    var frameIDs: [String] { get }
    @objc(insertStyleSheet:inFrame:completion:)
    func insertStyleSheet(_ css: String, inFrame frame: String, completion: @escaping (Int) -> Void)
    @objc(snapshotWithCompletion:) func snapshot(completion: @escaping (NSImage?) -> Void)
    func startObservingThumbnails()
    func stopObservingThumbnails()
    func requestThumbnail()
    func requestPictureInPicture() -> Bool
    func requestPictureInPictureForMutedVideo() -> Bool
    @objc(exitPictureInPictureAndPause:) func exitPictureInPicture(pausing: Bool) -> Bool
    func playMediaSession()
    func pauseMediaSession()
    func playNextMediaSessionTrack()
    func playPreviousMediaSessionTrack()
    @objc(seekMediaSessionToSeconds:) func seekMediaSession(toSeconds seconds: Int64)
    func toggleMediaSessionMicrophone()
    func toggleMediaSessionCamera()
    func close()
    func drop()
}

@MainActor @objc protocol CorePageDevTools: NSObjectProtocol {
    var delegate: CorePageDevToolsDelegate? { get set }
    var view: NSView? { get }
    func open()
    func openInspectView()
    func openConsoleView()
    func openNetworkView()
    func close()
    func focus()
    @objc(currentPanelWithCompletion:) func currentPanel(completion: @escaping (String) -> Void)
}

@MainActor @objc protocol CorePageDevToolsDelegate: NSObjectProtocol {
    /// `ODYPageDevToolsDisplay` in `core/objc/ODYCore.h`.
    @objc(devTools:displayAs:) func devTools(_ devTools: CorePageDevTools, displayAs display: Int)
    @objc(devToolsDidClose:) func devToolsDidClose(_ devTools: CorePageDevTools)
    @objc(devToolsNeedsFocus:) func devToolsNeedsFocus(_ devTools: CorePageDevTools)
}

@MainActor @objc protocol CorePageDialog: NSObjectProtocol {
    var kind: Int { get }
    var title: String { get }
    var message: String { get }
    var defaultText: String { get }
    var isReload: Bool { get }
    var offersSuppression: Bool { get }
    @objc(acceptWithText:suppress:) func accept(text: String?, suppress: Bool)
    @objc(cancelWithSuppress:) func cancel(suppress: Bool)
}

@MainActor @objc protocol CorePageMediaPosition: NSObjectProtocol {
    var currentTime: Double { get }
    var duration: Double { get }
    var playbackRate: Double { get }
    var endOfMedia: Bool { get }
}

@MainActor @objc protocol CorePageWebDialog: NSObjectProtocol {
    var title: String { get }
    var accessibleTitle: String { get }
    var preferredSize: NSSize { get }
    var minimumSize: NSSize { get }
    var view: NSView { get }
}

@MainActor @objc protocol CorePagePermissionRequest: NSObjectProtocol {
    var nameOrOrigin: String { get }
    var nameIsOrigin: Bool { get }
    var kinds: [NSNumber] { get }
    @objc(respond:) func respond(_ response: Int)
}

@MainActor @objc protocol CorePageExtensionRequest: NSObjectProtocol {
    var kind: Int { get }
    var extensionIdentifier: String { get }
    var name: String { get }
    var icon: NSImage? { get }
    var permissions: [String] { get }
    @objc(respond:) func respond(_ accepted: Bool)
}

@MainActor @objc protocol CorePagePasswordSaveRequest: NSObjectProtocol {
    var isUpdate: Bool { get }
    func save()
    func cancel()
    func neverAskAgain()
}

@MainActor @objc protocol CorePageAutofillSaveRequest: NSObjectProtocol {
    func save()
    func cancel()
}

@MainActor @objc protocol CorePageDelegate: NSObjectProtocol {
    @objc(pageDidChangeState:) func pageDidChangeState(_ page: CorePage)
    @objc(page:didChangeStatusText:)
    func page(_ page: CorePage, didChangeStatusText text: String)

    @objc(page:didOpenPage:targetURL:disposition:byPage:)
    func page(_ page: CorePage, didOpen openedPage: CorePage, targetURL: URL?, disposition: Int, byPage: Bool)
    @objc(pageWantsActivation:) func pageWantsActivation(_ page: CorePage)
    @objc(page:openLinkInIncognitoWindow:) func page(_ page: CorePage, openLinkInIncognitoWindow url: URL)
    @objc(page:openLinkInLittleWindow:) func page(_ page: CorePage, openLinkInLittleWindow url: URL)
    @objc(page:rendererGone:) func page(_ page: CorePage, rendererGone exit: Int)
    @objc(pageRendererReady:) func pageRendererReady(_ page: CorePage)
    @objc(page:didRequestDialog:) func page(_ page: CorePage, didRequestDialog dialog: CorePageDialog)
    @objc(page:didDismissDialog:) func page(_ page: CorePage, didDismissDialog dialog: CorePageDialog)
    @objc(page:didRequestPermission:)
    func page(_ page: CorePage, didRequestPermission request: CorePagePermissionRequest)
    @objc(page:didClosePermissionRequest:)
    func page(_ page: CorePage, didClosePermissionRequest request: CorePagePermissionRequest)
    @objc(page:didRequestExtension:)
    func page(_ page: CorePage, didRequestExtension request: CorePageExtensionRequest)
    @objc(page:didCloseExtensionRequest:)
    func page(_ page: CorePage, didCloseExtensionRequest request: CorePageExtensionRequest)
    @objc(page:didSubmitCredentials:)
    func page(_ page: CorePage, didSubmitCredentials request: CorePagePasswordSaveRequest)
    @objc(page:didSubmitCreditCardInfo:)
    func page(_ page: CorePage, didSubmitCreditCardInfo request: CorePageAutofillSaveRequest)
    @objc(page:didSubmitAddressEntry:)
    func page(_ page: CorePage, didSubmitAddressEntry request: CorePageAutofillSaveRequest)
    @objc(page:pictureInPicture:view:rect:value:)
    func page(_ page: CorePage, pictureInPicture event: Int, view: NSView?, rect: NSRect, value: Int)
    @objc(page:didShowWebDialog:) func page(_ page: CorePage, didShowWebDialog dialog: CorePageWebDialog)
    @objc(page:didCloseWebDialog:) func page(_ page: CorePage, didCloseWebDialog dialog: CorePageWebDialog)
    @objc(page:thumbnailReady:) func page(_ page: CorePage, thumbnailReady thumbnail: NSImage)
    @objc(page:didConsumeKey:withModifierFlags:)
    func page(_ page: CorePage, didConsumeKey keyCode: UInt16, withModifierFlags modifierFlags: NSEvent.ModifierFlags)
    @objc(page:didFindMatches:activeMatchOrdinal:)
    func page(_ page: CorePage, didFindMatches numberOfMatches: Int32, activeMatchOrdinal: Int32)
    @objc(page:canExternallyNavigate:) func page(_ page: CorePage, canExternallyNavigate direction: Int) -> Bool
    @objc(page:willExternallyNavigate:) func page(_ page: CorePage, willExternallyNavigate direction: Int)
    @objc(page:decidePolicyForNavigationToURL:)
    func page(_ page: CorePage, decidePolicyForNavigationTo url: URL) -> Int
    @objc(pageDidCancelClose:) func pageDidCancelClose(_ page: CorePage)
    @objc(page:didCloseWithSessionID:) func page(_ page: CorePage, didCloseWithSessionID sessionID: Int32)
}

typealias CoreReadyCallback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer) -> Void
typealias CoreMain =
    @convention(c) (
        Int32, UnsafeMutablePointer<UnsafePointer<CChar>?>, CoreReadyCallback, UnsafeMutableRawPointer?
    ) -> Int32
