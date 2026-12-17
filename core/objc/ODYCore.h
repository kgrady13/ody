#ifndef ODY_OBJC_ODYCORE_H_
#define ODY_OBJC_ODYCORE_H_

// OdyCore's Objective-C API: the only symbols the app uses. Every call happens
// on the main thread, which is Chromium's UI thread.

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class ODYPage;

typedef NS_ENUM(NSInteger, ODYPageOpenDisposition) {
  ODYPageOpenDispositionForegroundTab,
  ODYPageOpenDispositionBackgroundTab,
  ODYPageOpenDispositionNewWindow,
  ODYPageOpenDispositionPopup,
  ODYPageOpenDispositionSplitView,
};

typedef NS_ENUM(NSInteger, ODYPageSecurityLevel) {
  ODYPageSecurityLevelNeutral,
  ODYPageSecurityLevelSecure,
  ODYPageSecurityLevelWarning,
  ODYPageSecurityLevelDangerous,
};

typedef NS_ENUM(NSInteger, ODYPageNavigationResult) {
  ODYPageNavigationResultNone,
  ODYPageNavigationResultLoaded,
  ODYPageNavigationResultFailed,
};

// As ArcCore's ArcNavigationDirection.
typedef NS_ENUM(NSInteger, ODYPageNavigationDirection) {
  ODYPageNavigationDirectionBack,
  ODYPageNavigationDirectionForward,
};

typedef NS_ENUM(NSInteger, ODYPageNavigationPolicy) {
  ODYPageNavigationPolicyNavigate,
  ODYPageNavigationPolicyNewPage,
};

typedef NS_ENUM(NSInteger, ODYPageRendererExit) {
  ODYPageRendererExitNormal,
  ODYPageRendererExitAbnormal,
  ODYPageRendererExitKilled,
  ODYPageRendererExitCrashed,
  ODYPageRendererExitStillRunning,
  ODYPageRendererExitLaunchFailed,
  ODYPageRendererExitOutOfMemory,
  ODYPageRendererExitEvictedForMemory,
};

typedef NS_ENUM(NSInteger, ODYPageMediaSessionStatus) {
  ODYPageMediaSessionStatusNone,
  ODYPageMediaSessionStatusActive,
  ODYPageMediaSessionStatusDucking,
  ODYPageMediaSessionStatusSuspended,
  ODYPageMediaSessionStatusInactive,
};

typedef NS_ENUM(NSInteger, ODYPageMediaContentType) {
  ODYPageMediaContentTypeUnknown,
  ODYPageMediaContentTypeAudioOnly,
  ODYPageMediaContentTypeVideoOnly,
  ODYPageMediaContentTypeAudioVideo,
};

typedef NS_ENUM(NSInteger, ODYPagePictureInPictureEvent) {
  ODYPagePictureInPictureEventCreated,
  ODYPagePictureInPictureEventShow,
  ODYPagePictureInPictureEventHide,
  ODYPagePictureInPictureEventClose,
  ODYPagePictureInPictureEventResolutionChanged,
  ODYPagePictureInPictureEventDestroyed,
  ODYPagePictureInPictureEventPlaybackStateChanged,
  ODYPagePictureInPictureEventPlayPauseVisibilityChanged,
};

typedef NS_ENUM(NSInteger, ODYPageDialogKind) {
  ODYPageDialogKindAlert,
  ODYPageDialogKindConfirm,
  ODYPageDialogKindPrompt,
  ODYPageDialogKindBeforeUnload,
};

@interface ODYPageDialog : NSObject
@property(nonatomic, readonly) ODYPageDialogKind kind;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) NSString* message;
@property(nonatomic, readonly) NSString* defaultText;
@property(nonatomic, readonly, getter=isReload) BOOL reload;
@property(nonatomic, readonly) BOOL offersSuppression;
- (instancetype)init NS_UNAVAILABLE;
- (void)acceptWithText:(nullable NSString*)text suppress:(BOOL)suppress;
- (void)cancelWithSuppress:(BOOL)suppress;
@end

typedef NS_ENUM(NSInteger, ODYPagePermissionResponse) {
  ODYPagePermissionResponseAllow,
  ODYPagePermissionResponseAllowThisTime,
  ODYPagePermissionResponseDeny,
  ODYPagePermissionResponseDismiss,
};

@interface ODYPagePermissionRequest : NSObject
@property(nonatomic, readonly) NSString* nameOrOrigin;
@property(nonatomic, readonly) BOOL nameIsOrigin;
// `ody::PermissionKind` values, in Chromium's order for the merged request.
@property(nonatomic, readonly) NSArray<NSNumber*>* kinds;
- (instancetype)init NS_UNAVAILABLE;
- (void)respond:(ODYPagePermissionResponse)response;
@end

typedef NS_ENUM(NSInteger, ODYPageExtensionRequestKind) {
  ODYPageExtensionRequestKindInstall,
  ODYPageExtensionRequestKindUninstall,
};

// Chrome asking before it installs or removes an extension, as ArcCore's two
// consent calls on the page.
@interface ODYPageExtensionRequest : NSObject
@property(nonatomic, readonly) ODYPageExtensionRequestKind kind;
@property(nonatomic, readonly) NSString* extensionIdentifier;
@property(nonatomic, readonly) NSString* name;
// Nil for an uninstall.
@property(nonatomic, readonly, nullable) NSImage* icon;
// Chrome's permission warnings, one line each.
@property(nonatomic, readonly) NSArray<NSString*>* permissions;
- (instancetype)init NS_UNAVAILABLE;
// Once; a request released unanswered is declined.
- (void)respond:(BOOL)accepted;
@end

// Chrome asking whether to keep the password of a sign-in, as ArcCore's login
// credentials save request. Only the first answer counts.
@interface ODYPagePasswordSaveRequest : NSObject
@property(nonatomic, readonly) BOOL isUpdate;
- (instancetype)init NS_UNAVAILABLE;
- (void)save;
- (void)cancel;
- (void)neverAskAgain;
@end

// Chrome asking whether to keep the card or the address a form was sent with,
// as ArcCore's ArcCreditCardInfoSaveRequest and ArcAddressEntrySaveRequest:
// neither says which. Only the first answer counts.
@interface ODYPageAutofillSaveRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (void)save;
- (void)cancel;
@end

// A WebUI dialog Chrome shows over the page, such as print preview, as
// ArcCore's ArcWebDialog. `view` is the engine's until the dialog closes.
// As ArcCore's ArcMediaPosition, in seconds, read when it was asked for.
@interface ODYPageMediaPosition : NSObject
@property(nonatomic, readonly) double currentTime;
// Infinite for a live stream.
@property(nonatomic, readonly) double duration;
@property(nonatomic, readonly) double playbackRate;
@property(nonatomic, readonly) BOOL endOfMedia;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface ODYPageWebDialog : NSObject
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) NSString* accessibleTitle;
@property(nonatomic, readonly) NSSize preferredSize;
@property(nonatomic, readonly) NSSize minimumSize;
@property(nonatomic, readonly) NSView* view;
- (instancetype)init NS_UNAVAILABLE;
@end

typedef NS_ENUM(NSInteger, ODYPageDevToolsDisplay) {
  ODYPageDevToolsDisplayUndocked,
  ODYPageDevToolsDisplayLeft,
  ODYPageDevToolsDisplayRight,
  ODYPageDevToolsDisplayBottom,
};

@class ODYPageDevTools;

@protocol ODYPageDevToolsDelegate <NSObject>
// As ArcCore's webContentsDevTools:displayAs:, as the frontend opens and
// whenever its dock side changes.
- (void)devTools:(ODYPageDevTools*)devTools
       displayAs:(ODYPageDevToolsDisplay)display;
- (void)devToolsDidClose:(ODYPageDevTools*)devTools;
// As ArcCore's webContentsDevToolsNeedsFocus:.
- (void)devToolsNeedsFocus:(ODYPageDevTools*)devTools;
@end

// A page's DevTools, as ArcCore's ArcWebContentsDevTools.
@interface ODYPageDevTools : NSObject
@property(nonatomic, weak, nullable) id<ODYPageDevToolsDelegate> delegate;
// The frontend's view, from the first display until closed.
@property(nonatomic, readonly, nullable) NSView* view;
- (instancetype)init NS_UNAVAILABLE;
- (void)open;
- (void)openInspectView;
- (void)openConsoleView;
- (void)openNetworkView;
- (void)close;
// Once its view is in a window.
- (void)focus;
// Empty while closed.
- (void)currentPanelWithCompletion:(void (^)(NSString* panel))completion;
@end

@protocol ODYPageDelegate <NSObject>
- (void)pageDidChangeState:(ODYPage*)page;
- (void)page:(ODYPage*)page didChangeStatusText:(NSString*)text;
// `openedPage` has no delegate yet; releasing it drops the page.
- (void)page:(ODYPage*)page
    didOpenPage:(ODYPage*)openedPage
      targetURL:(nullable NSURL*)targetURL
    disposition:(ODYPageOpenDisposition)disposition
         byPage:(BOOL)byPage;
- (void)pageWantsActivation:(ODYPage*)page;
// The page menu's Open Link in Incognito Window, as ArcCore's.
- (void)page:(ODYPage*)page openLinkInIncognitoWindow:(NSURL*)url;
// The page menu's Open Link in Little Ody, as ArcCore's.
- (void)page:(ODYPage*)page openLinkInLittleWindow:(NSURL*)url;
- (void)page:(ODYPage*)page rendererGone:(ODYPageRendererExit)exit;
- (void)pageRendererReady:(ODYPage*)page;
- (void)page:(ODYPage*)page didRequestDialog:(ODYPageDialog*)dialog;
- (void)page:(ODYPage*)page didDismissDialog:(ODYPageDialog*)dialog;
- (void)page:(ODYPage*)page
    didRequestPermission:(ODYPagePermissionRequest*)request;
- (void)page:(ODYPage*)page
    didClosePermissionRequest:(ODYPagePermissionRequest*)request;
- (void)page:(ODYPage*)page
    didRequestExtension:(ODYPageExtensionRequest*)request;
- (void)page:(ODYPage*)page
    didCloseExtensionRequest:(ODYPageExtensionRequest*)request;
- (void)page:(ODYPage*)page
    didSubmitCredentials:(ODYPagePasswordSaveRequest*)request;
- (void)page:(ODYPage*)page
    didSubmitCreditCardInfo:(ODYPageAutofillSaveRequest*)request;
- (void)page:(ODYPage*)page
    didSubmitAddressEntry:(ODYPageAutofillSaveRequest*)request;
// `view` comes with Created and draws the page's picture-in-picture video,
// the engine's until Destroyed. `rect` is the video element's bounds in the
// page for Created and holds the video's natural size for ResolutionChanged.
// `value` is 0 playing, 1 paused, 2 end of video for PlaybackStateChanged, and
// 1 when Chromium would show its play button for PlayPauseVisibilityChanged.
- (void)page:(ODYPage*)page
    pictureInPicture:(ODYPagePictureInPictureEvent)event
                view:(nullable NSView*)view
                rect:(NSRect)rect
               value:(NSInteger)value;
// As ArcCore's webContents:showWebUIDialog: and
// webContents:didCloseWebUIDialog:.
- (void)page:(ODYPage*)page didShowWebDialog:(ODYPageWebDialog*)dialog;
- (void)page:(ODYPage*)page didCloseWebDialog:(ODYPageWebDialog*)dialog;
// Every thumbnail Chrome makes of the page, as ArcCore's
// webContents:thumbnailReady:, at one pixel a point.
- (void)page:(ODYPage*)page thumbnailReady:(NSImage*)thumbnail;
// A raw key down the page consumed, as ArcCore's
// webContents:didConsumeKey:withModifierFlags:underlyingEventType:.
- (void)page:(ODYPage*)page
        didConsumeKey:(unsigned short)keyCode
    withModifierFlags:(NSEventModifierFlags)modifierFlags;
// Each result of the page's find, as ArcCore's ArcFindResult: -1 for what
// Chrome doesn't know yet.
- (void)page:(ODYPage*)page
        didFindMatches:(int)numberOfMatches
    activeMatchOrdinal:(int)activeMatchOrdinal;
// As ArcCore's webContents:canExternallyNavigate: and
// webContents:willExternallyNavigate:.
- (BOOL)page:(ODYPage*)page
    canExternallyNavigate:(ODYPageNavigationDirection)direction;
- (void)page:(ODYPage*)page
    willExternallyNavigate:(ODYPageNavigationDirection)direction;
// As ArcCore's decidePolicyForNavigationAction: asked before a link the page
// made navigates it. A new page comes as the page's opened page.
- (ODYPageNavigationPolicy)page:(ODYPage*)page
    decidePolicyForNavigationToURL:(NSURL*)url;
- (void)pageDidCancelClose:(ODYPage*)page;
// `sessionID` is -1 when Chrome kept no record of the tab.
- (void)page:(ODYPage*)page didCloseWithSessionID:(int32_t)sessionID;
@end

typedef NS_ENUM(NSInteger, ODYStyleSheetResult) {
  ODYStyleSheetResultInserted,
  ODYStyleSheetResultFrameGone,
  ODYStyleSheetResultRendererCrashed,
  ODYStyleSheetResultDisconnected,
  ODYStyleSheetResultTimedOut,
};

@interface ODYPage : NSObject
@property(nonatomic, weak, nullable) id<ODYPageDelegate> delegate;
// Nil once the page is closed or dropped.
@property(nonatomic, readonly, nullable) NSView* view;
@property(nonatomic, readonly, nullable) NSURL* url;
@property(nonatomic, readonly, nullable) NSURL* committedURL;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) NSString* devToolsTargetID;
@property(nonatomic, readonly, getter=isLoading) BOOL loading;
@property(nonatomic, readonly) double loadProgress;
// Chrome's session ID of the page's tab, kept while the page lives.
@property(nonatomic, readonly) int32_t tabSessionID;
// The app profile whose context the page was made in.
@property(nonatomic, readonly) NSString* profileID;
@property(nonatomic, readonly) BOOL canGoBack;
@property(nonatomic, readonly) BOOL canGoForward;
// Nil until Chromium's favicon driver has an icon for the page.
@property(nonatomic, readonly, nullable) NSImage* favicon;
@property(nonatomic, readonly) ODYPageSecurityLevel securityLevel;
@property(nonatomic, readonly, nullable) NSString* fullscreenOrigin;
- (void)exitFullscreen;
// In sRGB; nil until the page's first frame.
@property(nonatomic, readonly, nullable) NSColor* rootBackgroundColor;
@property(nonatomic, readonly, getter=isReadyToDisplay) BOOL readyToDisplay;
@property(nonatomic, readonly) ODYPageNavigationResult navigationResult;
@property(nonatomic, readonly, getter=isCameraOn) BOOL cameraOn;
@property(nonatomic, readonly, getter=isMicrophoneOn) BOOL microphoneOn;
// The page captures the camera and the microphone, as Chrome's media recording
// alert.
@property(nonatomic, readonly, getter=isRecording) BOOL recording;
@property(nonatomic, readonly, getter=isAudible) BOOL audible;
// Kept until the page is set, as ADK's initiallyMuted.
@property(nonatomic, getter=isMuted) BOOL muted;
@property(nonatomic, readonly) BOOL hasFocus;
// As ArcCore's cached selectedText; empty when the user selected nothing.
@property(nonatomic, readonly) NSString* selectedText;
// As ADK's zoomLevel, a factor; kept for the page's host in its profile.
@property(nonatomic) float zoomFactor;
@property(nonatomic, readonly, getter=isPageScaled) BOOL pageScaled;
// None while the page has no media session.
@property(nonatomic, readonly) ODYPageMediaSessionStatus mediaSessionStatus;
@property(nonatomic, readonly) ODYPageMediaContentType mediaContentType;
@property(nonatomic, readonly) BOOL mediaSessionHasNextTrack;
@property(nonatomic, readonly) BOOL mediaSessionHasPreviousTrack;
// The page muted its player.
@property(nonatomic, readonly, getter=isMediaSessionMuted)
    BOOL mediaSessionMuted;
// The page's players' own volume, in [0, 1]; setting it changes it as the
// page's script would.
@property(nonatomic) double mediaSessionVolume;
// What the page declares through its session: it handles the toggle, and it
// reports the device active.
@property(nonatomic, readonly) BOOL mediaSessionCanToggleMicrophone;
@property(nonatomic, readonly) BOOL mediaSessionCanToggleCamera;
@property(nonatomic, readonly, getter=isMediaSessionMicrophoneOn)
    BOOL mediaSessionMicrophoneOn;
@property(nonatomic, readonly, getter=isMediaSessionCameraOn)
    BOOL mediaSessionCameraOn;
// Nil while the session's media has reported no position.
@property(nonatomic, readonly, nullable)
    ODYPageMediaPosition* mediaSessionPosition;
@property(nonatomic, readonly) ODYPageDevTools* devTools;
- (instancetype)init NS_UNAVAILABLE;
- (void)loadURL:(NSURL*)url;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)reloadBypassingCache;
- (void)resetZoomAndScaleFactors;
- (void)savePage;
- (void)print;
- (void)stopLoading;
- (void)loadIfNecessary;
- (void)activate;
// As ArcCore's find:forward:matchCase:findMatch:, never case-sensitive.
- (void)findText:(NSString*)text
         forward:(BOOL)forward
       findMatch:(BOOL)findMatch;
- (void)stopFinding;
- (void)moveToWindowWithIdentifier:(NSString*)identifier;
- (nullable ODYPage*)clonePage;
@property(nonatomic, readonly) NSArray<NSString*>* frameIDs;
- (void)insertStyleSheet:(NSString*)css
                 inFrame:(NSString*)frameID
              completion:(void (^)(ODYStyleSheetResult result))completion;
// Nil while the page has nothing drawn, for example when no window shows it.
- (void)snapshotWithCompletion:(void (^)(NSImage* _Nullable image))completion;
// As adding and removing an observer of ArcCore's thumbnails generator: while
// observed, the delegate gets every thumbnail Chrome makes of the page.
- (void)startObservingThumbnails;
- (void)stopObservingThumbnails;
// As ArcCore's requestThumbnail:, which does nothing unobserved.
- (void)requestThumbnail;
// NO when the engine refuses: the page has a picture-in-picture video already,
// or no media session that can enter picture-in-picture.
- (BOOL)requestPictureInPicture;
- (BOOL)requestPictureInPictureForMutedVideo;
// NO when the page has no picture-in-picture video.
- (BOOL)exitPictureInPictureAndPause:(BOOL)pause;
// The page's media session, as ADK's calls of these names.
- (void)playMediaSession;
- (void)pauseMediaSession;
- (void)playNextMediaSessionTrack;
- (void)playPreviousMediaSessionTrack;
// As ArcCore's seekTo:.
- (void)seekMediaSessionToSeconds:(int64_t)seconds;
// The page's own handlers run, as ADK's toggleMicrophone and toggleCamera.
- (void)toggleMediaSessionMicrophone;
- (void)toggleMediaSessionCamera;
- (void)close;
- (void)drop;
@end

typedef NS_ENUM(NSInteger, ODYDownloadState) {
  ODYDownloadStateInProgress,
  ODYDownloadStateComplete,
  ODYDownloadStateCancelled,
  ODYDownloadStateInterrupted,
};

// A download at the time of an event, as ArcCore's ArcDownloadItem reads it.
@interface ODYDownload : NSObject
@property(nonatomic, readonly) NSString* identifier;
@property(nonatomic, readonly) ODYDownloadState state;
@property(nonatomic, readonly) int64_t receivedBytes;
// 0 while the size is unknown.
@property(nonatomic, readonly) int64_t totalBytes;
@property(nonatomic, readonly) int64_t bytesPerSecond;
// -1 while Chromium has no estimate.
@property(nonatomic, readonly) int64_t remainingSeconds;
// Nil until Chromium has chosen where the file goes.
@property(nonatomic, readonly, nullable) NSURL* targetFileURL;
// The address the page that started it shows, while that page is open, else
// the file's.
@property(nonatomic, readonly, nullable) NSURL* sourceURL;
// The registrable domain of `sourceURL`; nil for an address without one, as an
// IP.
@property(nonatomic, readonly, nullable) NSString* sourceDomain;
@property(nonatomic, readonly) NSDate* startTime;
@property(nonatomic, readonly, getter=isPaused) BOOL paused;
@property(nonatomic, readonly, getter=isDone) BOOL done;
@property(nonatomic, readonly) BOOL canResume;
// The page that started it, while that page is open.
@property(nonatomic, readonly, weak, nullable) ODYPage* page;
- (instancetype)init NS_UNAVAILABLE;
@end

@protocol ODYDownloadsDelegate <NSObject>
// With the downloads Chromium's history brought back; for an incognito
// context, each time Chromium makes it, with none.
- (void)downloadsDidInitialize:(NSArray<ODYDownload*>*)downloads;
- (void)downloadWasCreated:(ODYDownload*)download;
- (void)downloadWasUpdated:(ODYDownload*)download;
- (void)downloadWasRemovedWithIdentifier:(NSString*)identifier;
@end

// A browser context's downloads, as ArcCore's ArcBrowserContextDownloads.
@interface ODYDownloads : NSObject
// Setting it the first time loads the profile and starts the events.
@property(nonatomic, weak, nullable) id<ODYDownloadsDelegate> delegate;
- (instancetype)init NS_UNAVAILABLE;
- (void)pauseDownloadWithIdentifier:(NSString*)identifier;
- (void)resumeDownloadWithIdentifier:(NSString*)identifier;
// Deletes the partial file.
- (void)cancelDownloadWithIdentifier:(NSString*)identifier;
// From Chromium's history too, cancelling it first if it runs; a finished
// file stays.
- (void)removeDownloadWithIdentifier:(NSString*)identifier;
@end

// `type` is an `ody::SiteSettingType`, `value` an `ody::SiteSettingValue`.
@interface ODYSiteSetting : NSObject
@property(nonatomic, readonly) NSInteger type;
@property(nonatomic, readonly) NSInteger value;
- (instancetype)init NS_UNAVAILABLE;
@end

// ArcCore's import items, by the bits its importer takes. Chromium keeps 90
// days of history, so the older item ends there.
typedef NS_OPTIONS(NSInteger, ODYImportCategory) {
  ODYImportCategoryBookmarks = 1 << 1,  // With favicons, except Safari's.
  // What Firefox remembers of form fields, as autocomplete suggestions.
  ODYImportCategoryAutofillFormData = 1 << 6,
  ODYImportCategoryRecentHistory = 1 << 9,      // The last 30 days.
  ODYImportCategoryNotRecentHistory = 1 << 10,  // What is older.
};

// How a passwords file's import ended, by what Chromium's importer reports.
typedef NS_ENUM(NSInteger, ODYPasswordsImportResult) {
  ODYPasswordsImportResultImported,
  // No row brought a login: none is valid, or each has a saved login with
  // another password.
  ODYPasswordsImportResultNothingImported,
  ODYPasswordsImportResultUnreadable,
  // Not a CSV with site, username and password columns.
  ODYPasswordsImportResultNotPasswords,
  ODYPasswordsImportResultTooLarge,  // Over Chromium's 1000 KB.
  ODYPasswordsImportResultTooMany,   // Over Chromium's 3000 rows.
  ODYPasswordsImportResultProfileUnavailable,
};

// A browser installed on this Mac, as ArcCore's ArcImportSource.
@interface ODYImportSource : NSObject
@property(nonatomic, readonly) NSInteger sourceID;
@property(nonatomic, readonly) NSInteger type;
@property(nonatomic, readonly) NSString* appPath;
- (instancetype)init NS_UNAVAILABLE;
@end

// One profile of a source, as ArcCore's ArcImportSourceProfile.
@interface ODYImportSourceProfile : NSObject
@property(nonatomic, readonly) NSString* name;
// The account signed in to it, empty when none is.
@property(nonatomic, readonly) NSString* profileName;
@property(nonatomic, readonly) NSInteger type;
@property(nonatomic, readonly) NSString* sourcePath;
@property(nonatomic, readonly) ODYImportCategory supportedCategories;
- (instancetype)init NS_UNAVAILABLE;
@end

// As ArcCore's ArcBookmarkTreeNode. A folder has no `url`.
@interface ODYBookmarkTreeNode : NSObject
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly, nullable) NSString* url;
@property(nonatomic, readonly) BOOL isFolder;
@property(nonatomic, readonly) NSArray<ODYBookmarkTreeNode*>* children;
- (instancetype)init NS_UNAVAILABLE;
@end

// As ArcCore's import delegate, held until the import ends. A category that
// ended with no error is in the profile, and history is on disk.
@protocol ODYImportDelegate <NSObject>
- (void)didImportCategoryStart:(ODYImportCategory)category;
- (void)didImportCategoryEnd:(ODYImportCategory)category
                       error:(nullable NSString*)error;
- (void)didImportEnd:(nullable NSString*)error;
@end

@interface ODYHistoryEntry : NSObject
@property(nonatomic, readonly) NSString* url;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) NSDate* visitTime;
- (instancetype)init NS_UNAVAILABLE;
@end

// One of Chromium's search engines, as ArcCore's ArcSearchEngine.
@interface ODYSearchEngine : NSObject
@property(nonatomic, readonly) NSString* name;
@property(nonatomic, readonly) NSString* keyword;
// Chromium's URL template, with {searchTerms}.
@property(nonatomic, readonly) NSString* url;
@property(nonatomic, readonly, nullable) NSURL* faviconURL;
@property(nonatomic, readonly, getter=isPrepopulated) BOOL prepopulated;
@property(nonatomic, readonly, getter=isActive) BOOL active;
- (instancetype)init NS_UNAVAILABLE;
@end

@class ODYPreferences;

@protocol ODYPreferencesDelegate <NSObject>
// Once the profile has loaded, then after each change from anywhere.
- (void)preferencesDidChange:(ODYPreferences*)preferences;
@end

// A profile's preferences, as ArcCore's ArcBrowserContextPreferences.
@interface ODYPreferences : NSObject
// Setting it the first time loads the profile and starts the events.
@property(nonatomic, weak, nullable) id<ODYPreferencesDelegate> delegate;
// Where downloads go and a Save panel starts, read from the profile. Nil
// until it has loaded.
@property(nonatomic, copy, nullable) NSURL* downloadDirectory;
// Chromium asks where to save each download.
@property(nonatomic) BOOL asksWhereToSaveDownloads;
// Every engine but Chromium's starter packs, as ArcCore's getSearchEngines;
// nil until loaded.
@property(nonatomic, readonly, nullable)
    NSArray<ODYSearchEngine*>* searchEngines;
@property(nonatomic, readonly, nullable) ODYSearchEngine* defaultSearchEngine;
// Chrome's search.suggest_enabled.
@property(nonatomic) BOOL searchSuggestEnabled;
- (instancetype)init NS_UNAVAILABLE;
// As the user's choice, as Chrome's settings page sets it.
- (void)setDefaultSearchEngineWithKeyword:(NSString*)keyword;
// As ArcCore's addSearchEngine:, once the profile's engines have loaded; an
// engine with the same keyword stays as it is.
- (void)addSearchEngineWithName:(NSString*)name
                        keyword:(NSString*)keyword
                            url:(NSString*)url
                     faviconURL:(nullable NSURL*)faviconURL;
@end

// A Chromium omnibox match, as ArcCore's ArcAutocompleteMatch.
@interface ODYAutocompleteMatch : NSObject
// Chromium's match type string, such as "history-url".
@property(nonatomic, readonly) NSString* type;
// Chromium's provider name, such as "HistoryURL".
@property(nonatomic, readonly) NSString* provider;
@property(nonatomic, readonly) NSString* contents;
@property(nonatomic, readonly) NSString* matchDescription;
@property(nonatomic, readonly, nullable) NSURL* destinationURL;
@property(nonatomic, readonly) NSString* fillIntoEdit;
@property(nonatomic, readonly) NSString* inlineAutocompletion;
@property(nonatomic, readonly) NSString* keyword;
@property(nonatomic, readonly) NSInteger relevance;
@property(nonatomic, readonly) BOOL allowedToBeDefault;
@property(nonatomic, readonly, getter=isDeletable) BOOL deletable;
@property(nonatomic, readonly) BOOL swapsContentsAndDescription;
@property(nonatomic, readonly, getter=isFromKeyword) BOOL fromKeyword;
@property(nonatomic, readonly, getter=isFromPrevious) BOOL fromPrevious;
// Chromium's additional info, such as "typed count" and "visit count".
@property(nonatomic, readonly)
    NSDictionary<NSString*, NSString*>* additionalInfo;
- (instancetype)init NS_UNAVAILABLE;
@end

// As ArcCore's ArcAutocompleteResult.
@interface ODYAutocompleteResult : NSObject
// Chromium's combined result, in its order; it holds at most 8 matches.
@property(nonatomic, readonly) NSArray<ODYAutocompleteMatch*>* combinedMatches;
// Every provider's own matches, provider by provider.
@property(nonatomic, readonly)
    NSArray<ODYAutocompleteMatch*>* perProviderMatches;
- (instancetype)init NS_UNAVAILABLE;
@end

// Chromium's omnibox in one profile, as ArcCore's ArcBrowser runs it.
@interface ODYAutocomplete : NSObject
- (instancetype)init NS_UNAVAILABLE;
// Replaces a running query; before the profile has loaded, the last start
// waits for it. `cursorPosition` is in UTF-16 code units. `completion` runs at
// least once and again as providers answer, until the next start.
- (void)startWithText:(NSString*)text
               cursorPosition:(NSUInteger)cursorPosition
    preventInlineAutocomplete:(BOOL)preventInlineAutocomplete
                   startFresh:(BOOL)startFresh
                      keyword:(nullable NSString*)keyword
                   currentURL:(nullable NSURL*)currentURL
                   completion:(void (^)(ODYAutocompleteResult* result,
                                        BOOL done))completion;
- (void)stop;
- (void)deleteMatch:(ODYAutocompleteMatch*)match;
@end

// An installed extension, as ArcCore's ArcExtensionInfo.
@interface ODYExtension : NSObject
@property(nonatomic, readonly) NSString* identifier;
@property(nonatomic, readonly) NSString* name;
@property(nonatomic, readonly) NSString* extensionDescription;
@property(nonatomic, readonly) NSString* version;
@property(nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property(nonatomic, readonly) BOOL hasAction;
@property(nonatomic, readonly, getter=isFromWebstore) BOOL fromWebstore;
- (instancetype)init NS_UNAVAILABLE;
@end

@protocol ODYExtensionsDelegate <NSObject>
// Once, when the profile's extension system is ready.
- (void)extensionsDidInitialize:(NSArray<ODYExtension*>*)extensions;
// Also for an update, which replaces the one with its identifier.
- (void)extensionWasInstalled:(ODYExtension*)extension;
- (void)extensionWasUninstalledWithIdentifier:(NSString*)identifier;
- (void)extensionWasEnabled:(ODYExtension*)extension;
- (void)extensionWasDisabled:(ODYExtension*)extension;
@end

// A profile's extensions, as ArcCore's ArcBrowserContextExtensions.
@interface ODYExtensions : NSObject
// Setting it the first time loads the profile and starts the events.
@property(nonatomic, weak, nullable) id<ODYExtensionsDelegate> delegate;
- (instancetype)init NS_UNAVAILABLE;
- (void)installJSONFormatter;
- (void)setExtensionWithIdentifier:(NSString*)identifier enabled:(BOOL)enabled;
// Without asking; Chromium's own removal paths ask through the page.
- (void)uninstallExtensionWithIdentifier:(NSString*)identifier;
@end

// An extension's toolbar action for a window's active page, as ArcCore's
// ArcExtensionToolbarAction.
@interface ODYExtensionToolbarAction : NSObject
@property(nonatomic, readonly) NSString* identifier;
@property(nonatomic, readonly) NSString* accessibleName;
@property(nonatomic, readonly) NSString* tooltip;
// With the badge drawn in.
@property(nonatomic, readonly, nullable) NSImage* icon;
@property(nonatomic, readonly, getter=isEnabled) BOOL enabled;
// Among Chrome's pinned extensions; -1 when it isn't pinned.
@property(nonatomic, readonly) NSInteger pinnedPosition;
- (instancetype)init NS_UNAVAILABLE;
@end

@class ODYBrowser;

@protocol ODYBrowserDelegate <NSObject>
// The whole list, after any of it changed and when the active page did.
- (void)browser:(ODYBrowser*)browser
    didUpdateExtensionToolbarActions:
        (NSArray<ODYExtensionToolbarAction*>*)actions;
// An action's popup page has loaded. The engine keeps `view` until the popup
// closes; one popup shows at a time.
- (void)browser:(ODYBrowser*)browser
    didOpenExtensionPopup:(NSString*)extensionIdentifier
                     view:(NSView*)view
                     size:(NSSize)size;
- (void)browser:(ODYBrowser*)browser didResizeExtensionPopup:(NSSize)size;
- (void)browserDidCloseExtensionPopup:(ODYBrowser*)browser;
// Chromium put `page` in the window itself, as an extension's
// chrome.tabs.create does. It has no delegate yet; releasing it drops it.
- (void)browser:(ODYBrowser*)browser
    didOpenPage:(ODYPage*)page
         active:(BOOL)active;
// As ADK's onReceivedRestoredWebContents: once the session restore the window
// waited for is over, the pages Chrome restored into its Browser, each beside
// its tab's session ID in the last session. None is a batch too. They have no
// delegate yet; releasing one drops it.
- (void)browser:(ODYBrowser*)browser
    didRestorePages:(NSArray<ODYPage*>*)pages
     lastSessionIDs:(NSArray<NSNumber*>*)lastSessionIDs;
@end

// One window's side in one profile, as ArcCore's ArcBrowser.
@interface ODYBrowser : NSObject
- (instancetype)init NS_UNAVAILABLE;
// As a click on its toolbar button, for the window's active page.
- (void)executeExtensionAction:(NSString*)identifier;
- (void)setExtension:(NSString*)identifier pinned:(BOOL)pinned;
// Chrome's menu for the action, at the mouse.
- (void)showExtensionContextMenu:(NSString*)identifier;
- (void)focusExtensionPopup;
- (void)closeExtensionPopup;
@end

// A profile as Chromium lists it, loaded or not, as ArcCore's browser context
// attributes. Chromium keeps the name; the app stores none.
@interface ODYProfileAttributes : NSObject
@property(nonatomic, readonly) NSString* identifier;
@property(nonatomic, readonly) NSString* name;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface ODYProfile : NSObject
@property(nonatomic, readonly) ODYDownloads* downloads;
@property(nonatomic, readonly) ODYPreferences* preferences;
@property(nonatomic, readonly) ODYExtensions* extensions;
- (instancetype)init NS_UNAVAILABLE;
// Nil until the profile has loaded.
- (nullable NSArray<ODYSiteSetting*>*)changedSiteSettingsForURL:(NSURL*)url;
- (void)setSiteSetting:(NSInteger)type to:(NSInteger)value forURL:(NSURL*)url;
- (void)loadDocumentAtURL:(NSURL*)url
               completion:(void (^)(NSString* finalURL,
                                    NSInteger status,
                                    NSData* _Nullable body))completion;
// Imports from a source profile, as ArcCore's import call: Chromium's importer
// host reads the source in a utility process and writes it to this profile,
// bookmarks to its bookmark model. Loads the profile if needed.
- (void)importFromProfileAtPath:(NSString*)sourcePath
                     sourceType:(NSInteger)sourceType
                     categories:(ODYImportCategory)categories
                       delegate:(id<ODYImportDelegate>)delegate;
// The bookmark model's bookmarks, where an import leaves them for the app to
// pick from, as ArcCore's call of the same name.
- (void)getImportedBookmarksTree:
    (void (^)(NSArray<ODYBookmarkTreeNode*>* nodes))completion;
// Empties the bookmark model, as ArcCore's clearBookmarks.
- (void)clearBookmarks;
// Imports a passwords CSV into this profile's password store through
// Chromium's importer, as ArcCore's importPasswords:. Ody's own: the
// completion, and a saved password stays when the file has another for it.
- (void)importPasswords:(NSString*)path
             completion:(void (^)(ODYPasswordsImportResult result))completion;
// Chromium's history text search, newest first, as ArcCore's history query
// options ask it. Loads the profile if needed.
- (void)queryHistoryWithSearchText:(NSString*)searchText
                        maxResults:(NSInteger)maxResults
                        completion:
                            (void (^)(NSArray<ODYHistoryEntry*>* entries))
                                completion;
// The 16 pt icon the favicon service keeps for a page, nil when it has none.
- (void)faviconForPageURL:(NSString*)url
               completion:(void (^)(NSImage* _Nullable image))completion;
// Loads the profile if needed. ArcCore keeps one per window.
- (ODYAutocomplete*)makeAutocomplete;
// Loads the profile if needed and reports to `delegate`, held weakly, until
// the result is released. The app keeps one per window and profile. A little
// window's is a `popup`, as ADK's.
- (ODYBrowser*)browserInWindow:(NSString*)windowIdentifier
                         popup:(BOOL)popup
                      delegate:(id<ODYBrowserDelegate>)delegate;
// Creates a page in the window's Browser for this profile, loading the profile
// first if needed. The page starts in the background with nothing loaded, or
// with the history of a closed page's `sessionID` (not -1) and `restored`;
// `completion` gets nil if it can't be created.
- (void)createPageInWindow:(NSString*)windowIdentifier
        restoringSessionID:(int32_t)sessionID
                  delegate:(nullable id<ODYPageDelegate>)delegate
                completion:(void (^)(ODYPage* _Nullable page,
                                     BOOL restored))completion;
// Chrome's local profile name, as ArcCore's setUserVisibleName:.
- (void)setUserVisibleName:(NSString*)name;
@end

@interface ODYEngine : NSObject
- (void)setBlockLists:(NSArray<NSString*>*)lists
           completion:(void (^)(BOOL success))completion;
- (void)setAdBlockExcludedHosts:(NSArray<NSString*>*)hosts;
- (instancetype)init NS_UNAVAILABLE;
// The profile's own context, or its incognito one, as ArcCore's
// getBrowserContext:type:. An incognito one shares its profile's preferences
// and extensions, and has downloads of its own, as ArcCore's
// ArcBrowserContext.downloads.
- (ODYProfile*)profileWithIdentifier:(NSString*)identifier
                           incognito:(BOOL)incognito;
// In Chromium's order, as ArcCore's availableBrowserContextAttributes.
- (NSArray<ODYProfileAttributes*>*)availableProfileAttributes;
// The browsers to import from whose app is installed, as ArcCore's call of the
// same name.
- (void)availableImportSources:
    (void (^)(NSArray<ODYImportSource*>* sources))completion;
// A source's profiles, as ArcCore's call of the same name.
- (void)loadImportSourceProfiles:(NSInteger)sourceID
                      completion:
                          (void (^)(NSArray<ODYImportSourceProfile*>* profiles))
                              completion;
- (void)createProfileWithIdentifier:(NSString*)identifier
                               name:(NSString*)name
                         completion:(void (^)(BOOL loaded))completion;
// Lets go of the profile, then has Chrome delete it and its directory. YES if
// the deletion is scheduled. The app drops what it holds of the profile first.
- (BOOL)deleteProfileWithIdentifier:(NSString*)identifier;
// Binds the window once; a later call for the same identifier is ignored.
- (void)attachWindow:(NSWindow*)window withIdentifier:(NSString*)identifier;
// Drops the window's pages; its Browsers then close.
- (void)closeWindowWithIdentifier:(NSString*)identifier;
// Asks each page's beforeunload handler in tab strip order; every page stays.
- (void)askToLeaveWindowWithIdentifier:(NSString*)identifier
                            completion:(void (^)(BOOL leave))completion;
// Whether a profile's first Browser restores its last session, as ArcCore's
// feature for Arc's restore switch. Off until set.
- (void)setRestoresLastSession:(BOOL)restores;
// The app's windows of the last launch are back: a Browser restored for a
// window that isn't is closed.
- (void)finishedRestoringWindows;
// Saves and closes each profile's session on quit, as Chrome's quit does.
- (void)saveSessionsForQuit;
// As ArcCore's shutdown: unload handlers run, what quitting must keep is
// written, then `completion` runs.
- (void)shutDownForQuit:(void (^)(void))completion;
@end

NS_ASSUME_NONNULL_END

typedef void (*ODYCoreReadyCallback)(void* _Nullable context,
                                     void* _Nonnull engine);

extern "C" __attribute__((visibility("default"))) int ODYCoreMain(
    int argc,
    const char* _Nullable* _Nonnull argv,
    ODYCoreReadyCallback _Nonnull ready,
    void* _Nullable context);

#endif  // ODY_OBJC_ODYCORE_H_
