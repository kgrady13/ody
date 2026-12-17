#import "ody/objc/ODYCore.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "base/memory/raw_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "ody/public/ad_blocker.h"
#include "ody/public/autocomplete.h"
#include "ody/public/browser.h"
#include "ody/public/devtools.h"
#include "ody/public/downloads.h"
#include "ody/public/engine.h"
#include "ody/public/extensions.h"
#include "ody/public/history.h"
#include "ody/public/importer.h"
#include "ody/public/page.h"
#include "ody/public/preferences.h"
#include "ody/public/profile_document.h"
#include "ody/public/profiles.h"
#include "ody/public/site_settings.h"

@interface ODYPage ()
- (instancetype)initWithDelegate:(nullable id<ODYPageDelegate>)delegate;
- (ody::Page::Observer*)observer;
- (void)pageDialog:(const ody::Dialog&)dialog
             reply:(ody::Page::DialogReply)reply;
- (void)pageDialogDismissed:(const ody::Dialog&)dialog;
- (void)pagePermissionRequest:(const ody::PermissionRequest&)request
                        reply:(ody::Page::PermissionReply)reply;
- (void)pagePermissionRequestClosed:(const ody::PermissionRequest&)request;
- (void)pageExtensionRequest:(const ody::ExtensionRequest&)request
                       reply:(ody::Page::ExtensionReply)reply;
- (void)pageExtensionRequestClosed:(const ody::ExtensionRequest&)request;
- (void)pagePasswordSaveRequest:(const ody::PasswordSaveRequest&)request
                          reply:(ody::Page::PasswordSaveReply)reply;
- (void)pageCreditCardInfoSaveRequest:(ody::Page::AutofillSaveReply)reply;
- (void)pageAddressEntrySaveRequest:(ody::Page::AutofillSaveReply)reply;
- (void)pagePictureInPicture:(const ody::PictureInPictureEvent&)event
                        view:(nullable NSView*)view;
- (void)pageWebDialog:(const ody::WebDialog&)dialog view:(NSView*)view;
- (void)pageWebDialogClosed:(const ody::WebDialog&)dialog;
- (void)pageThumbnail:(NSImage*)thumbnail;
- (void)pageConsumedKey:(unsigned short)keyCode
          modifierFlags:(NSEventModifierFlags)modifierFlags;
- (void)pageFindMatches:(int)numberOfMatches
     activeMatchOrdinal:(int)activeMatchOrdinal;
- (BOOL)pageCanNavigateExternally:(ody::NavigationDirection)direction;
- (ody::NavigationPolicy)pageDecideNavigationPolicy:(const std::string&)url;
- (void)pageWillNavigateExternally:(ody::NavigationDirection)direction;
- (void)pageCloseCancelled;
- (void)setPage:(std::unique_ptr<ody::Page>)page;
- (void)pageStateChanged;
- (void)pageOpenedPage:(std::unique_ptr<ody::Page>)page
             targetURL:(const std::string&)url
           disposition:(ody::OpenDisposition)disposition
                byPage:(BOOL)byPage;
- (void)pageWantsActivation;
- (void)pageOpenLinkInIncognitoWindow:(const std::string&)url;
- (void)pageOpenLinkInLittleWindow:(const std::string&)url;
- (void)pageRendererGone:(ody::RendererExit)exit;
- (void)pageRendererReady;
- (void)pageClosedWithSessionID:(int32_t)sessionID;
- (nullable ody::DevTools*)coreDevTools;
@end

@interface ODYPageDevTools ()
- (instancetype)initWithPage:(ODYPage*)page;
- (void)attach;
- (void)displayAs:(ody::DevTools::Display)display;
- (void)didClose;
- (void)needsFocus;
@end

@interface ODYProfileAttributes ()
- (instancetype)initWithAttributes:(const ody::ProfileAttributes&)attributes;
@end

@interface ODYSiteSetting ()
- (instancetype)initWithSetting:(const ody::SiteSetting&)setting;
@end

@interface ODYImportSource ()
- (instancetype)initWithSource:(const ody::ImportSource&)source;
@end

@interface ODYImportSourceProfile ()
- (instancetype)initWithProfile:(const ody::ImportSourceProfile&)profile;
@end

@interface ODYBookmarkTreeNode ()
- (instancetype)initWithNode:(const ody::BookmarkTreeNode&)node;
@end

@interface ODYHistoryEntry ()
- (instancetype)initWithEntry:(const ody::HistoryEntry&)entry;
@end

@interface ODYDownload ()
- (instancetype)initWithDownload:(const ody::Download&)download
                            page:(nullable ODYPage*)page;
@end

@interface ODYSearchEngine ()
- (instancetype)initWithEngine:(const ody::SearchEngine&)engine;
@end

@interface ODYPreferences ()
- (instancetype)initWithProfileIdentifier:(NSString*)identifier;
- (void)preferencesChanged;
@end

@interface ODYDownloads ()
- (instancetype)initWithProfileIdentifier:(NSString*)identifier
                                     type:(ody::BrowserContextType)type;
- (void)downloadsInitialized:(const std::vector<ody::Download>&)downloads;
- (void)downloadCreated:(const ody::Download&)download page:(ody::Page*)page;
- (void)downloadUpdated:(const ody::Download&)download page:(ody::Page*)page;
- (void)downloadRemoved:(const std::string&)identifier;
@end

@interface ODYExtension ()
- (instancetype)initWithExtension:(const ody::Extension&)extension;
@end

@interface ODYExtensions ()
- (instancetype)initWithProfileIdentifier:(NSString*)identifier;
- (id<ODYExtensionsDelegate>)target;
@end

@interface ODYExtensionToolbarAction ()
- (instancetype)initWithAction:(const ody::ExtensionToolbarAction&)action;
@end

@interface ODYBrowser ()
- (instancetype)initWithWindowIdentifier:(NSString*)windowIdentifier
                       profileIdentifier:(NSString*)profileIdentifier
                                    type:(ody::BrowserContextType)type
                                   popup:(BOOL)popup
                                delegate:(id<ODYBrowserDelegate>)delegate;
- (id<ODYBrowserDelegate>)target;
@end

@interface ODYAutocompleteMatch ()
- (instancetype)initWithMatch:(const ody::AutocompleteMatch&)match;
- (const ody::AutocompleteMatch&)match;
@end

@interface ODYAutocompleteResult ()
- (instancetype)initWithResult:(const ody::AutocompleteResult&)result;
@end

@interface ODYAutocomplete ()
- (instancetype)initWithProfileIdentifier:(NSString*)identifier
                                     type:(ody::BrowserContextType)type;
@end

@interface ODYProfile ()
- (instancetype)initWithIdentifier:(NSString*)identifier
                              type:(ody::BrowserContextType)type
                            parent:(nullable ODYProfile*)parent;
@end

@interface ODYEngine ()
+ (ODYEngine*)sharedEngine;
@end

namespace {

NSString* ToNSString(const std::string& string) {
  return [[NSString alloc] initWithBytes:string.data()
                                  length:string.size()
                                encoding:NSUTF8StringEncoding]
             ?: @"";
}

// A download names its page by the engine's object.
std::map<ody::Page*, __weak ODYPage*>& PagesByCore() {
  static auto* pages = new std::map<ody::Page*, __weak ODYPage*>();
  return *pages;
}

ODYPageOpenDisposition ToDisposition(ody::OpenDisposition disposition) {
  switch (disposition) {
    case ody::OpenDisposition::kForegroundTab:
      return ODYPageOpenDispositionForegroundTab;
    case ody::OpenDisposition::kBackgroundTab:
      return ODYPageOpenDispositionBackgroundTab;
    case ody::OpenDisposition::kNewWindow:
      return ODYPageOpenDispositionNewWindow;
    case ody::OpenDisposition::kPopup:
      return ODYPageOpenDispositionPopup;
    case ody::OpenDisposition::kSplitView:
      return ODYPageOpenDispositionSplitView;
  }
}

ODYPageSecurityLevel ToSecurityLevel(ody::SecurityLevel level) {
  switch (level) {
    case ody::SecurityLevel::kNeutral:
      return ODYPageSecurityLevelNeutral;
    case ody::SecurityLevel::kSecure:
      return ODYPageSecurityLevelSecure;
    case ody::SecurityLevel::kWarning:
      return ODYPageSecurityLevelWarning;
    case ody::SecurityLevel::kDangerous:
      return ODYPageSecurityLevelDangerous;
  }
}

ODYPageNavigationResult ToNavigationResult(ody::NavigationResult result) {
  switch (result) {
    case ody::NavigationResult::kNone:
      return ODYPageNavigationResultNone;
    case ody::NavigationResult::kLoaded:
      return ODYPageNavigationResultLoaded;
    case ody::NavigationResult::kFailed:
      return ODYPageNavigationResultFailed;
  }
}

ODYPageNavigationDirection ToNavigationDirection(
    ody::NavigationDirection direction) {
  return direction == ody::NavigationDirection::kForward
             ? ODYPageNavigationDirectionForward
             : ODYPageNavigationDirectionBack;
}

ODYPageRendererExit ToRendererExit(ody::RendererExit exit) {
  switch (exit) {
    case ody::RendererExit::kNormal:
      return ODYPageRendererExitNormal;
    case ody::RendererExit::kAbnormal:
      return ODYPageRendererExitAbnormal;
    case ody::RendererExit::kKilled:
      return ODYPageRendererExitKilled;
    case ody::RendererExit::kCrashed:
      return ODYPageRendererExitCrashed;
    case ody::RendererExit::kStillRunning:
      return ODYPageRendererExitStillRunning;
    case ody::RendererExit::kLaunchFailed:
      return ODYPageRendererExitLaunchFailed;
    case ody::RendererExit::kOutOfMemory:
      return ODYPageRendererExitOutOfMemory;
    case ody::RendererExit::kEvictedForMemory:
      return ODYPageRendererExitEvictedForMemory;
  }
}

class PageObserverBridge : public ody::Page::Observer {
 public:
  explicit PageObserverBridge(ODYPage* page) : page_(page) {}
  void OnPageStateChanged() override { [page_ pageStateChanged]; }
  void OnPageStatusTextChanged(const std::string& text) override {
    ODYPage* page = page_;
    [page.delegate page:page didChangeStatusText:ToNSString(text)];
  }
  void OnPageOpenedPage(std::unique_ptr<ody::Page> page,
                        const std::string& target_url,
                        ody::OpenDisposition disposition,
                        bool by_page) override {
    [page_ pageOpenedPage:std::move(page)
                targetURL:target_url
              disposition:disposition
                   byPage:by_page];
  }
  void OnPageWantsActivation() override { [page_ pageWantsActivation]; }
  void OnPageOpenLinkInIncognitoWindow(const std::string& url) override {
    [page_ pageOpenLinkInIncognitoWindow:url];
  }
  void OnPageOpenLinkInLittleWindow(const std::string& url) override {
    [page_ pageOpenLinkInLittleWindow:url];
  }
  void OnPageRendererGone(ody::RendererExit exit) override {
    [page_ pageRendererGone:exit];
  }
  void OnPageRendererReady() override { [page_ pageRendererReady]; }
  void OnPageDialog(const ody::Dialog& dialog,
                    ody::Page::DialogReply reply) override {
    [page_ pageDialog:dialog reply:std::move(reply)];
  }
  void OnPageDialogDismissed(const ody::Dialog& dialog) override {
    [page_ pageDialogDismissed:dialog];
  }
  void OnPagePermissionRequest(const ody::PermissionRequest& request,
                               ody::Page::PermissionReply reply) override {
    [page_ pagePermissionRequest:request reply:std::move(reply)];
  }
  void OnPagePermissionRequestClosed(
      const ody::PermissionRequest& request) override {
    [page_ pagePermissionRequestClosed:request];
  }
  void OnPageExtensionRequest(const ody::ExtensionRequest& request,
                              ody::Page::ExtensionReply reply) override {
    [page_ pageExtensionRequest:request reply:std::move(reply)];
  }
  void OnPageExtensionRequestClosed(
      const ody::ExtensionRequest& request) override {
    [page_ pageExtensionRequestClosed:request];
  }
  void OnPagePasswordSaveRequest(const ody::PasswordSaveRequest& request,
                                 ody::Page::PasswordSaveReply reply) override {
    [page_ pagePasswordSaveRequest:request reply:std::move(reply)];
  }
  void OnPageCreditCardInfoSaveRequest(
      ody::Page::AutofillSaveReply reply) override {
    [page_ pageCreditCardInfoSaveRequest:std::move(reply)];
  }
  void OnPageAddressEntrySaveRequest(
      ody::Page::AutofillSaveReply reply) override {
    [page_ pageAddressEntrySaveRequest:std::move(reply)];
  }
  void OnPagePictureInPicture(const ody::PictureInPictureEvent& event,
                              void* ns_view) override {
    [page_ pagePictureInPicture:event view:(__bridge NSView*)ns_view];
  }
  void OnPageWebDialog(const ody::WebDialog& dialog, void* ns_view) override {
    [page_ pageWebDialog:dialog view:(__bridge NSView*)ns_view];
  }
  void OnPageWebDialogClosed(const ody::WebDialog& dialog) override {
    [page_ pageWebDialogClosed:dialog];
  }
  void OnPageThumbnail(void* ns_image) override {
    [page_ pageThumbnail:(__bridge NSImage*)ns_image];
  }
  void OnPageConsumedKey(int key_code, unsigned long modifier_flags) override {
    [page_ pageConsumedKey:key_code modifierFlags:modifier_flags];
  }
  void OnPageFindResult(int number_of_matches,
                        int active_match_ordinal) override {
    [page_ pageFindMatches:number_of_matches
        activeMatchOrdinal:active_match_ordinal];
  }
  bool OnPageCanNavigateExternally(
      ody::NavigationDirection direction) override {
    return [page_ pageCanNavigateExternally:direction];
  }
  ody::NavigationPolicy OnPageDecideNavigationPolicy(
      const std::string& url) override {
    return [page_ pageDecideNavigationPolicy:url];
  }
  void OnPageWillNavigateExternally(
      ody::NavigationDirection direction) override {
    [page_ pageWillNavigateExternally:direction];
  }
  void OnPageCloseCancelled() override { [page_ pageCloseCancelled]; }
  void OnPageClosed(std::optional<int32_t> session_id) override {
    [page_ pageClosedWithSessionID:session_id.value_or(-1)];
  }

 private:
  __weak ODYPage* page_;
};

class DevToolsObserverBridge : public ody::DevTools::Observer {
 public:
  explicit DevToolsObserverBridge(ODYPageDevTools* devtools)
      : devtools_(devtools) {}
  void OnDevToolsDisplay(ody::DevTools::Display display) override {
    [devtools_ displayAs:display];
  }
  void OnDevToolsClosed() override { [devtools_ didClose]; }
  void OnDevToolsNeedsFocus() override { [devtools_ needsFocus]; }

 private:
  __weak ODYPageDevTools* devtools_;
};

ODYPageDialogKind ToDialogKind(ody::Dialog::Kind kind) {
  switch (kind) {
    case ody::Dialog::Kind::kAlert:
      return ODYPageDialogKindAlert;
    case ody::Dialog::Kind::kConfirm:
      return ODYPageDialogKindConfirm;
    case ody::Dialog::Kind::kPrompt:
      return ODYPageDialogKindPrompt;
    case ody::Dialog::Kind::kBeforeUnload:
      return ODYPageDialogKindBeforeUnload;
  }
}

}  // namespace

@interface ODYPageDialog ()
- (instancetype)initWithDialog:(const ody::Dialog&)dialog
                         reply:(ody::Page::DialogReply)reply;
@end

@implementation ODYPageDialog {
  ody::Page::DialogReply _reply;
}

@synthesize kind = _kind;
@synthesize title = _title;
@synthesize message = _message;
@synthesize defaultText = _defaultText;
@synthesize reload = _reload;
@synthesize offersSuppression = _offersSuppression;

- (instancetype)initWithDialog:(const ody::Dialog&)dialog
                         reply:(ody::Page::DialogReply)reply {
  if ((self = [super init])) {
    _kind = ToDialogKind(dialog.kind);
    _title = ToNSString(dialog.title);
    _message = ToNSString(dialog.message);
    _defaultText = ToNSString(dialog.default_text);
    _reload = dialog.is_reload;
    _offersSuppression = dialog.offers_suppression;
    _reply = std::move(reply);
  }
  return self;
}

- (void)acceptWithText:(nullable NSString*)text suppress:(BOOL)suppress {
  if (ody::Page::DialogReply reply = std::exchange(_reply, nullptr)) {
    reply(true, text.UTF8String ?: "", suppress);
  }
}

- (void)cancelWithSuppress:(BOOL)suppress {
  if (ody::Page::DialogReply reply = std::exchange(_reply, nullptr)) {
    reply(false, std::string(), suppress);
  }
}

@end

@interface ODYPageMediaPosition ()
- (instancetype)initWithPosition:(const ody::MediaPosition&)position;
@end

@implementation ODYPageMediaPosition

@synthesize currentTime = _currentTime;
@synthesize duration = _duration;
@synthesize playbackRate = _playbackRate;
@synthesize endOfMedia = _endOfMedia;

- (instancetype)initWithPosition:(const ody::MediaPosition&)position {
  if ((self = [super init])) {
    _currentTime = position.current_time;
    _duration = position.duration;
    _playbackRate = position.playback_rate;
    _endOfMedia = position.end_of_media;
  }
  return self;
}

@end

@interface ODYPageWebDialog ()
- (instancetype)initWithDialog:(const ody::WebDialog&)dialog view:(NSView*)view;
@end

@implementation ODYPageWebDialog

@synthesize title = _title;
@synthesize accessibleTitle = _accessibleTitle;
@synthesize preferredSize = _preferredSize;
@synthesize minimumSize = _minimumSize;
@synthesize view = _view;

- (instancetype)initWithDialog:(const ody::WebDialog&)dialog
                          view:(NSView*)view {
  if ((self = [super init])) {
    _title = ToNSString(dialog.title);
    _accessibleTitle = ToNSString(dialog.accessible_title);
    _preferredSize =
        NSMakeSize(dialog.preferred_width, dialog.preferred_height);
    _minimumSize = NSMakeSize(dialog.minimum_width, dialog.minimum_height);
    _view = view;
  }
  return self;
}

@end

@interface ODYPagePermissionRequest ()
- (instancetype)initWithRequest:(const ody::PermissionRequest&)request
                          reply:(ody::Page::PermissionReply)reply;
@end

@implementation ODYPagePermissionRequest {
  ody::Page::PermissionReply _reply;
}

@synthesize nameOrOrigin = _nameOrOrigin;
@synthesize nameIsOrigin = _nameIsOrigin;
@synthesize kinds = _kinds;

- (instancetype)initWithRequest:(const ody::PermissionRequest&)request
                          reply:(ody::Page::PermissionReply)reply {
  if ((self = [super init])) {
    _nameOrOrigin = ToNSString(request.name_or_origin);
    _nameIsOrigin = request.is_origin;
    NSMutableArray<NSNumber*>* kinds = [NSMutableArray array];
    for (ody::PermissionKind kind : request.kinds) {
      [kinds addObject:@(static_cast<NSInteger>(kind))];
    }
    _kinds = kinds;
    _reply = std::move(reply);
  }
  return self;
}

- (void)respond:(ODYPagePermissionResponse)response {
  ody::Page::PermissionReply reply = std::exchange(_reply, nullptr);
  if (!reply) {
    return;
  }
  switch (response) {
    case ODYPagePermissionResponseAllow:
      return reply(ody::PermissionResponse::kAllow);
    case ODYPagePermissionResponseAllowThisTime:
      return reply(ody::PermissionResponse::kAllowThisTime);
    case ODYPagePermissionResponseDeny:
      return reply(ody::PermissionResponse::kDeny);
    case ODYPagePermissionResponseDismiss:
      return reply(ody::PermissionResponse::kDismiss);
  }
}

@end

@interface ODYPageExtensionRequest ()
- (instancetype)initWithRequest:(const ody::ExtensionRequest&)request
                          reply:(ody::Page::ExtensionReply)reply;
@end

@implementation ODYPageExtensionRequest {
  ody::Page::ExtensionReply _reply;
}

@synthesize kind = _kind;
@synthesize extensionIdentifier = _extensionIdentifier;
@synthesize name = _name;
@synthesize icon = _icon;
@synthesize permissions = _permissions;

- (instancetype)initWithRequest:(const ody::ExtensionRequest&)request
                          reply:(ody::Page::ExtensionReply)reply {
  if ((self = [super init])) {
    _kind = request.kind == ody::ExtensionRequest::Kind::kInstall
                ? ODYPageExtensionRequestKindInstall
                : ODYPageExtensionRequestKindUninstall;
    _extensionIdentifier = ToNSString(request.extension_id);
    _name = ToNSString(request.name);
    _icon = (__bridge NSImage*)request.icon.get();
    NSMutableArray<NSString*>* permissions = [NSMutableArray array];
    for (const std::string& permission : request.permissions) {
      [permissions addObject:ToNSString(permission)];
    }
    _permissions = permissions;
    _reply = std::move(reply);
  }
  return self;
}

- (void)respond:(BOOL)accepted {
  if (ody::Page::ExtensionReply reply = std::exchange(_reply, nullptr)) {
    reply(accepted);
  }
}

@end

@interface ODYPagePasswordSaveRequest ()
- (instancetype)initWithRequest:(const ody::PasswordSaveRequest&)request
                          reply:(ody::Page::PasswordSaveReply)reply;
@end

@implementation ODYPagePasswordSaveRequest {
  ody::Page::PasswordSaveReply _reply;
}

@synthesize isUpdate = _isUpdate;

- (instancetype)initWithRequest:(const ody::PasswordSaveRequest&)request
                          reply:(ody::Page::PasswordSaveReply)reply {
  if ((self = [super init])) {
    _isUpdate = request.is_update;
    _reply = std::move(reply);
  }
  return self;
}

- (void)respond:(ody::PasswordSaveResponse)response {
  if (ody::Page::PasswordSaveReply reply = std::exchange(_reply, nullptr)) {
    reply(response);
  }
}

- (void)save {
  [self respond:ody::PasswordSaveResponse::kSave];
}

- (void)cancel {
  [self respond:ody::PasswordSaveResponse::kCancel];
}

- (void)neverAskAgain {
  [self respond:ody::PasswordSaveResponse::kNeverAskAgain];
}

@end

@interface ODYPageAutofillSaveRequest ()
- (instancetype)initWithReply:(ody::Page::AutofillSaveReply)reply;
@end

@implementation ODYPageAutofillSaveRequest {
  ody::Page::AutofillSaveReply _reply;
}

- (instancetype)initWithReply:(ody::Page::AutofillSaveReply)reply {
  if ((self = [super init])) {
    _reply = std::move(reply);
  }
  return self;
}

- (void)respond:(BOOL)save {
  if (ody::Page::AutofillSaveReply reply = std::exchange(_reply, nullptr)) {
    reply(save);
  }
}

- (void)save {
  [self respond:YES];
}

- (void)cancel {
  [self respond:NO];
}

@end

@implementation ODYPageDevTools {
  __weak ODYPage* _page;
  std::unique_ptr<DevToolsObserverBridge> _observer;
}

@synthesize delegate = _delegate;

- (instancetype)initWithPage:(ODYPage*)page {
  if ((self = [super init])) {
    _page = page;
    _observer = std::make_unique<DevToolsObserverBridge>(self);
  }
  return self;
}

- (void)attach {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->SetObserver(_observer.get());
  }
}

- (void)displayAs:(ody::DevTools::Display)display {
  ODYPageDevToolsDisplay value = ODYPageDevToolsDisplayRight;
  switch (display) {
    case ody::DevTools::Display::kUndocked:
      value = ODYPageDevToolsDisplayUndocked;
      break;
    case ody::DevTools::Display::kLeft:
      value = ODYPageDevToolsDisplayLeft;
      break;
    case ody::DevTools::Display::kRight:
      value = ODYPageDevToolsDisplayRight;
      break;
    case ody::DevTools::Display::kBottom:
      value = ODYPageDevToolsDisplayBottom;
      break;
  }
  [_delegate devTools:self displayAs:value];
}

- (void)didClose {
  [_delegate devToolsDidClose:self];
}

- (void)needsFocus {
  [_delegate devToolsNeedsFocus:self];
}

- (nullable NSView*)view {
  ody::DevTools* devtools = [_page coreDevTools];
  void* view = devtools ? devtools->NativeView() : nullptr;
  return view ? (__bridge NSView*)view : nil;
}

- (void)open {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->Open();
  }
}

- (void)openInspectView {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->OpenInspectView();
  }
}

- (void)openConsoleView {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->OpenConsoleView();
  }
}

- (void)openNetworkView {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->OpenNetworkView();
  }
}

- (void)close {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->Close();
  }
}

- (void)focus {
  if (ody::DevTools* devtools = [_page coreDevTools]) {
    devtools->Focus();
  }
}

- (void)currentPanelWithCompletion:(void (^)(NSString* panel))completion {
  ody::DevTools* devtools = [_page coreDevTools];
  if (!devtools) {
    completion(@"");
    return;
  }
  devtools->CurrentPanel([completion](const std::string& panel) {
    completion(ToNSString(panel));
  });
}

@end

@implementation ODYPage {
  std::unique_ptr<PageObserverBridge> _observer;
  std::unique_ptr<ody::Page> _page;
  NSMutableDictionary<NSNumber*, ODYPageDialog*>* _dialogs;
  NSMutableDictionary<NSNumber*, ODYPagePermissionRequest*>*
      _permissionRequests;
  NSMapTable<NSNumber*, ODYPageExtensionRequest*>* _extensionRequests;
  NSMutableDictionary<NSNumber*, ODYPageWebDialog*>* _webDialogs;
  BOOL _muted;
}

@synthesize delegate = _delegate;
@synthesize devTools = _devTools;

- (instancetype)initWithDelegate:(nullable id<ODYPageDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _observer = std::make_unique<PageObserverBridge>(self);
    _devTools = [[ODYPageDevTools alloc] initWithPage:self];
    _dialogs = [[NSMutableDictionary alloc] init];
    _permissionRequests = [[NSMutableDictionary alloc] init];
    // Weakly: a request the app let go of is declined.
    _extensionRequests = [NSMapTable strongToWeakObjectsMapTable];
    _webDialogs = [[NSMutableDictionary alloc] init];
  }
  return self;
}

- (void)dealloc {
  PagesByCore().erase(_page.get());
  _page.reset();
}

- (ody::Page::Observer*)observer {
  return _observer.get();
}

- (nullable ody::DevTools*)coreDevTools {
  return _page ? _page->GetDevTools() : nullptr;
}

- (void)setPage:(std::unique_ptr<ody::Page>)page {
  _page = std::move(page);
  PagesByCore()[_page.get()] = self;
  _page->SetObserver(_observer.get());
  [_devTools attach];
  if (_muted) {
    _page->SetMuted(true);
  }
}

- (nullable NSView*)view {
  void* view = _page ? _page->NativeView() : nullptr;
  return view ? (__bridge NSView*)view : nil;
}

- (nullable NSURL*)url {
  if (!_page) {
    return nil;
  }
  std::string url = _page->VisibleURL();
  return url.empty() ? nil : [NSURL URLWithString:ToNSString(url)];
}

- (nullable NSURL*)committedURL {
  if (!_page) {
    return nil;
  }
  std::string url = _page->CommittedURL();
  return url.empty() ? nil : [NSURL URLWithString:ToNSString(url)];
}

- (NSString*)title {
  return _page ? ToNSString(_page->Title()) : @"";
}

- (NSString*)devToolsTargetID {
  return _page ? ToNSString(_page->DevToolsTargetID()) : @"";
}

- (BOOL)isLoading {
  return _page && _page->IsLoading();
}

- (double)loadProgress {
  return _page ? _page->LoadProgress() : 0;
}

- (int32_t)tabSessionID {
  return _page ? _page->GetTabSessionID() : -1;
}

- (NSString*)profileID {
  return _page ? ToNSString(_page->GetProfileID()) : @"";
}

- (BOOL)canGoBack {
  return _page && _page->CanGoBack();
}

- (BOOL)canGoForward {
  return _page && _page->CanGoForward();
}

- (nullable NSImage*)favicon {
  void* image = _page ? _page->Favicon() : nullptr;
  return image ? (__bridge NSImage*)image : nil;
}

- (ODYPageSecurityLevel)securityLevel {
  return _page ? ToSecurityLevel(_page->GetSecurityLevel())
               : ODYPageSecurityLevelNeutral;
}

- (ODYPageNavigationResult)navigationResult {
  return _page ? ToNavigationResult(_page->GetNavigationResult())
               : ODYPageNavigationResultNone;
}

- (void)exitFullscreen {
  if (_page) {
    _page->ExitFullscreen();
  }
}

- (nullable NSString*)fullscreenOrigin {
  auto origin = _page ? _page->GetFullscreenOrigin() : std::nullopt;
  return origin ? ToNSString(*origin) : nil;
}

- (nullable NSColor*)rootBackgroundColor {
  std::optional<ody::Color> color =
      _page ? _page->GetRootBackgroundColor() : std::nullopt;
  if (!color) {
    return nil;
  }
  return [NSColor colorWithSRGBRed:color->red
                             green:color->green
                              blue:color->blue
                             alpha:color->alpha];
}

- (BOOL)isReadyToDisplay {
  return _page && _page->IsReadyToDisplay();
}

- (BOOL)isCameraOn {
  return _page && _page->IsCameraOn();
}

- (BOOL)isMicrophoneOn {
  return _page && _page->IsMicrophoneOn();
}

- (BOOL)isRecording {
  return _page && _page->IsRecording();
}

- (BOOL)isAudible {
  return _page && _page->IsAudible();
}

- (BOOL)isMuted {
  return _page ? _page->IsMuted() : _muted;
}

- (void)setMuted:(BOOL)muted {
  _muted = muted;
  if (_page) {
    _page->SetMuted(muted);
  }
}

- (BOOL)hasFocus {
  return _page && _page->HasFocus();
}

- (NSString*)selectedText {
  return _page ? ToNSString(_page->SelectedText()) : @"";
}

- (float)zoomFactor {
  return _page ? _page->ZoomFactor() : 1;
}

- (void)setZoomFactor:(float)zoomFactor {
  if (_page) {
    _page->SetZoomFactor(zoomFactor);
  }
}

- (BOOL)isPageScaled {
  return _page && _page->IsPageScaled();
}

- (ODYPageMediaSessionStatus)mediaSessionStatus {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  if (!state) {
    return ODYPageMediaSessionStatusNone;
  }
  switch (state->status) {
    case ody::MediaSessionState::Status::kActive:
      return ODYPageMediaSessionStatusActive;
    case ody::MediaSessionState::Status::kDucking:
      return ODYPageMediaSessionStatusDucking;
    case ody::MediaSessionState::Status::kSuspended:
      return ODYPageMediaSessionStatusSuspended;
    case ody::MediaSessionState::Status::kInactive:
      return ODYPageMediaSessionStatusInactive;
  }
}

- (ODYPageMediaContentType)mediaContentType {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  if (!state) {
    return ODYPageMediaContentTypeUnknown;
  }
  switch (state->content_type) {
    case ody::MediaSessionState::ContentType::kUnknown:
      return ODYPageMediaContentTypeUnknown;
    case ody::MediaSessionState::ContentType::kAudioOnly:
      return ODYPageMediaContentTypeAudioOnly;
    case ody::MediaSessionState::ContentType::kVideoOnly:
      return ODYPageMediaContentTypeVideoOnly;
    case ody::MediaSessionState::ContentType::kAudioVideo:
      return ODYPageMediaContentTypeAudioVideo;
  }
}

- (BOOL)mediaSessionHasNextTrack {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->has_next_track;
}

- (BOOL)mediaSessionHasPreviousTrack {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->has_previous_track;
}

- (BOOL)isMediaSessionMuted {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->muted;
}

- (double)mediaSessionVolume {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state ? state->volume : 1;
}

- (void)setMediaSessionVolume:(double)volume {
  if (_page) {
    _page->SetMediaSessionVolume(volume);
  }
}

- (BOOL)mediaSessionCanToggleMicrophone {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->can_toggle_microphone;
}

- (BOOL)mediaSessionCanToggleCamera {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->can_toggle_camera;
}

- (BOOL)isMediaSessionMicrophoneOn {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->microphone_on;
}

- (BOOL)isMediaSessionCameraOn {
  std::optional<ody::MediaSessionState> state;
  if (_page) {
    state = _page->GetMediaSessionState();
  }
  return state && state->camera_on;
}

- (void)toggleMediaSessionMicrophone {
  if (_page) {
    _page->ToggleMediaSessionMicrophone();
  }
}

- (void)toggleMediaSessionCamera {
  if (_page) {
    _page->ToggleMediaSessionCamera();
  }
}

- (ODYPageMediaPosition*)mediaSessionPosition {
  std::optional<ody::MediaPosition> position;
  if (_page) {
    position = _page->GetMediaSessionPosition();
  }
  return position ? [[ODYPageMediaPosition alloc] initWithPosition:*position]
                  : nil;
}

- (void)seekMediaSessionToSeconds:(int64_t)seconds {
  if (_page) {
    _page->SeekMediaSession(seconds);
  }
}

- (BOOL)requestPictureInPicture {
  return _page && _page->RequestPictureInPicture();
}

- (BOOL)requestPictureInPictureForMutedVideo {
  return _page && _page->RequestPictureInPictureForMutedVideo();
}

- (BOOL)exitPictureInPictureAndPause:(BOOL)pause {
  return _page && _page->EndPictureInPicture(pause);
}

- (void)playMediaSession {
  if (_page) {
    _page->PlayMediaSession();
  }
}

- (void)pauseMediaSession {
  if (_page) {
    _page->PauseMediaSession();
  }
}

- (void)playNextMediaSessionTrack {
  if (_page) {
    _page->PlayNextMediaSessionTrack();
  }
}

- (void)playPreviousMediaSessionTrack {
  if (_page) {
    _page->PlayPreviousMediaSessionTrack();
  }
}

- (void)loadURL:(NSURL*)url {
  if (_page) {
    _page->Load(url.absoluteString.UTF8String ?: "");
  }
}

- (void)goBack {
  if (_page) {
    _page->GoBack();
  }
}

- (void)goForward {
  if (_page) {
    _page->GoForward();
  }
}

- (void)reload {
  if (_page) {
    _page->Reload();
  }
}

- (void)reloadBypassingCache {
  if (_page) {
    _page->ReloadBypassingCache();
  }
}

- (void)findText:(NSString*)text
         forward:(BOOL)forward
       findMatch:(BOOL)findMatch {
  if (_page) {
    _page->Find(text.UTF8String ?: "", forward, findMatch);
  }
}

- (void)stopFinding {
  if (_page) {
    _page->StopFinding();
  }
}

- (void)resetZoomAndScaleFactors {
  if (_page) {
    _page->ResetZoomAndScaleFactors();
  }
}

- (void)savePage {
  if (_page) {
    _page->SavePage();
  }
}

- (void)print {
  if (_page) {
    _page->Print();
  }
}

- (void)loadIfNecessary {
  if (_page) {
    _page->LoadIfNecessary();
  }
}

- (void)stopLoading {
  if (_page) {
    _page->Stop();
  }
}

- (void)activate {
  if (_page) {
    _page->Activate();
  }
}

- (void)moveToWindowWithIdentifier:(NSString*)identifier {
  if (_page) {
    _page->MoveToWindow(identifier.UTF8String ?: "");
  }
}

- (NSArray<NSString*>*)frameIDs {
  NSMutableArray<NSString*>* frames = [NSMutableArray array];
  if (_page) {
    for (const auto& id : _page->FrameIDs()) {
      [frames addObject:ToNSString(id)];
    }
  }
  return frames;
}

- (void)insertStyleSheet:(NSString*)css
                 inFrame:(NSString*)frameID
              completion:(void (^)(ODYStyleSheetResult))completion {
  if (!_page) {
    completion(ODYStyleSheetResultFrameGone);
    return;
  }
  _page->InsertStyleSheet(
      base::SysNSStringToUTF8(frameID), base::SysNSStringToUTF8(css),
      [completion](ody::StyleSheetResult result) {
        switch (result) {
          case ody::StyleSheetResult::kInserted:
            return completion(ODYStyleSheetResultInserted);
          case ody::StyleSheetResult::kFrameGone:
            return completion(ODYStyleSheetResultFrameGone);
          case ody::StyleSheetResult::kRendererCrashed:
            return completion(ODYStyleSheetResultRendererCrashed);
          case ody::StyleSheetResult::kDisconnected:
            return completion(ODYStyleSheetResultDisconnected);
          case ody::StyleSheetResult::kTimedOut:
            return completion(ODYStyleSheetResultTimedOut);
        }
      });
}

- (void)snapshotWithCompletion:(void (^)(NSImage* _Nullable))completion {
  if (!_page) {
    completion(nil);
    return;
  }
  void (^handler)(NSImage* _Nullable) = [completion copy];
  _page->Snapshot(
      [handler](void* image) { handler((__bridge NSImage*)image); });
}

- (void)startObservingThumbnails {
  if (_page) {
    _page->StartObservingThumbnails();
  }
}

- (void)stopObservingThumbnails {
  if (_page) {
    _page->StopObservingThumbnails();
  }
}

- (void)requestThumbnail {
  if (_page) {
    _page->RequestThumbnail();
  }
}

- (void)close {
  if (_page) {
    _page->Close();
  }
}

- (void)drop {
  if (_page) {
    _page->Drop();
  }
}

- (nullable ODYPage*)clonePage {
  std::unique_ptr<ody::Page> clone = _page ? _page->Clone() : nullptr;
  if (!clone) {
    return nil;
  }
  ODYPage* page = [[ODYPage alloc] initWithDelegate:nil];
  [page setPage:std::move(clone)];
  return page;
}

- (void)pageStateChanged {
  [self.delegate pageDidChangeState:self];
}

- (void)pageOpenedPage:(std::unique_ptr<ody::Page>)page
             targetURL:(const std::string&)url
           disposition:(ody::OpenDisposition)disposition
                byPage:(BOOL)byPage {
  ODYPage* opened = [[ODYPage alloc] initWithDelegate:nil];
  [opened setPage:std::move(page)];
  [self.delegate page:self
          didOpenPage:opened
            targetURL:url.empty() ? nil : [NSURL URLWithString:ToNSString(url)]
          disposition:ToDisposition(disposition)
               byPage:byPage];
}

- (void)pageWantsActivation {
  [self.delegate pageWantsActivation:self];
}

- (void)pageOpenLinkInIncognitoWindow:(const std::string&)url {
  if (NSURL* link = [NSURL URLWithString:ToNSString(url)]) {
    [self.delegate page:self openLinkInIncognitoWindow:link];
  }
}

- (void)pageOpenLinkInLittleWindow:(const std::string&)url {
  if (NSURL* link = [NSURL URLWithString:ToNSString(url)]) {
    [self.delegate page:self openLinkInLittleWindow:link];
  }
}

- (void)pageRendererGone:(ody::RendererExit)exit {
  [self.delegate page:self rendererGone:ToRendererExit(exit)];
}

- (void)pageRendererReady {
  [self.delegate pageRendererReady:self];
}

- (void)pageDialog:(const ody::Dialog&)dialog
             reply:(ody::Page::DialogReply)reply {
  NSNumber* key = @(dialog.id);
  __weak ODYPage* weakSelf = self;
  ODYPageDialog* shown = [[ODYPageDialog alloc]
      initWithDialog:dialog
               reply:[weakSelf, key, reply = std::move(reply)](
                         bool accepted, const std::string& text,
                         bool suppress) {
                 if (ODYPage* page = weakSelf) {
                   [page->_dialogs removeObjectForKey:key];
                 }
                 reply(accepted, text, suppress);
               }];
  _dialogs[key] = shown;
  [self.delegate page:self didRequestDialog:shown];
}

- (void)pageDialogDismissed:(const ody::Dialog&)dialog {
  NSNumber* key = @(dialog.id);
  ODYPageDialog* shown = _dialogs[key];
  if (!shown) {
    return;
  }
  [_dialogs removeObjectForKey:key];
  [self.delegate page:self didDismissDialog:shown];
}

- (void)pagePermissionRequest:(const ody::PermissionRequest&)request
                        reply:(ody::Page::PermissionReply)reply {
  ODYPagePermissionRequest* shown =
      [[ODYPagePermissionRequest alloc] initWithRequest:request
                                                  reply:std::move(reply)];
  _permissionRequests[@(request.id)] = shown;
  [self.delegate page:self didRequestPermission:shown];
}

- (void)pagePermissionRequestClosed:(const ody::PermissionRequest&)request {
  NSNumber* key = @(request.id);
  ODYPagePermissionRequest* shown = _permissionRequests[key];
  if (!shown) {
    return;
  }
  [_permissionRequests removeObjectForKey:key];
  [self.delegate page:self didClosePermissionRequest:shown];
}

- (void)pageExtensionRequest:(const ody::ExtensionRequest&)request
                       reply:(ody::Page::ExtensionReply)reply {
  ODYPageExtensionRequest* shown =
      [[ODYPageExtensionRequest alloc] initWithRequest:request
                                                 reply:std::move(reply)];
  [_extensionRequests setObject:shown forKey:@(request.id)];
  [self.delegate page:self didRequestExtension:shown];
}

- (void)pageExtensionRequestClosed:(const ody::ExtensionRequest&)request {
  if (ODYPageExtensionRequest* shown =
          [_extensionRequests objectForKey:@(request.id)]) {
    [self.delegate page:self didCloseExtensionRequest:shown];
  }
}

- (void)pagePasswordSaveRequest:(const ody::PasswordSaveRequest&)request
                          reply:(ody::Page::PasswordSaveReply)reply {
  [self.delegate page:self
      didSubmitCredentials:[[ODYPagePasswordSaveRequest alloc]
                               initWithRequest:request
                                         reply:std::move(reply)]];
}

- (void)pageCreditCardInfoSaveRequest:(ody::Page::AutofillSaveReply)reply {
  [self.delegate page:self
      didSubmitCreditCardInfo:[[ODYPageAutofillSaveRequest alloc]
                                  initWithReply:std::move(reply)]];
}

- (void)pageAddressEntrySaveRequest:(ody::Page::AutofillSaveReply)reply {
  [self.delegate page:self
      didSubmitAddressEntry:[[ODYPageAutofillSaveRequest alloc]
                                initWithReply:std::move(reply)]];
}

- (void)pagePictureInPicture:(const ody::PictureInPictureEvent&)event
                        view:(nullable NSView*)view {
  ODYPagePictureInPictureEvent kind;
  NSInteger value = 0;
  switch (event.kind) {
    case ody::PictureInPictureEvent::Kind::kCreated:
      kind = ODYPagePictureInPictureEventCreated;
      break;
    case ody::PictureInPictureEvent::Kind::kShow:
      kind = ODYPagePictureInPictureEventShow;
      break;
    case ody::PictureInPictureEvent::Kind::kHide:
      kind = ODYPagePictureInPictureEventHide;
      break;
    case ody::PictureInPictureEvent::Kind::kClose:
      kind = ODYPagePictureInPictureEventClose;
      break;
    case ody::PictureInPictureEvent::Kind::kResolutionChanged:
      kind = ODYPagePictureInPictureEventResolutionChanged;
      break;
    case ody::PictureInPictureEvent::Kind::kDestroyed:
      kind = ODYPagePictureInPictureEventDestroyed;
      break;
    case ody::PictureInPictureEvent::Kind::kPlaybackStateChanged:
      kind = ODYPagePictureInPictureEventPlaybackStateChanged;
      value = static_cast<NSInteger>(event.playback_state);
      break;
    case ody::PictureInPictureEvent::Kind::kPlayPauseVisibilityChanged:
      kind = ODYPagePictureInPictureEventPlayPauseVisibilityChanged;
      value = event.play_pause_visible;
      break;
  }
  [self.delegate page:self
      pictureInPicture:kind
                  view:view
                  rect:NSMakeRect(event.x, event.y, event.width, event.height)
                 value:value];
}

- (void)pageWebDialog:(const ody::WebDialog&)dialog view:(NSView*)view {
  ODYPageWebDialog* shown = [[ODYPageWebDialog alloc] initWithDialog:dialog
                                                                view:view];
  _webDialogs[@(dialog.id)] = shown;
  [self.delegate page:self didShowWebDialog:shown];
}

- (void)pageWebDialogClosed:(const ody::WebDialog&)dialog {
  NSNumber* key = @(dialog.id);
  ODYPageWebDialog* shown = _webDialogs[key];
  if (!shown) {
    return;
  }
  [_webDialogs removeObjectForKey:key];
  [self.delegate page:self didCloseWebDialog:shown];
}

- (void)pageThumbnail:(NSImage*)thumbnail {
  [self.delegate page:self thumbnailReady:thumbnail];
}

- (void)pageConsumedKey:(unsigned short)keyCode
          modifierFlags:(NSEventModifierFlags)modifierFlags {
  [self.delegate page:self
          didConsumeKey:keyCode
      withModifierFlags:modifierFlags];
}

- (void)pageFindMatches:(int)numberOfMatches
     activeMatchOrdinal:(int)activeMatchOrdinal {
  [self.delegate page:self
          didFindMatches:numberOfMatches
      activeMatchOrdinal:activeMatchOrdinal];
}

- (BOOL)pageCanNavigateExternally:(ody::NavigationDirection)direction {
  return [self.delegate page:self
       canExternallyNavigate:ToNavigationDirection(direction)];
}

- (ody::NavigationPolicy)pageDecideNavigationPolicy:(const std::string&)url {
  NSURL* target = [NSURL URLWithString:ToNSString(url)];
  return target && [self.delegate page:self
                       decidePolicyForNavigationToURL:target] ==
                       ODYPageNavigationPolicyNewPage
             ? ody::NavigationPolicy::kNewPage
             : ody::NavigationPolicy::kNavigate;
}

- (void)pageWillNavigateExternally:(ody::NavigationDirection)direction {
  [self.delegate page:self
      willExternallyNavigate:ToNavigationDirection(direction)];
}

- (void)pageCloseCancelled {
  [self.delegate pageDidCancelClose:self];
}

- (void)pageClosedWithSessionID:(int32_t)sessionID {
  [self.delegate page:self didCloseWithSessionID:sessionID];
}

@end

@implementation ODYSiteSetting

@synthesize type = _type;
@synthesize value = _value;

- (instancetype)initWithSetting:(const ody::SiteSetting&)setting {
  if ((self = [super init])) {
    _type = static_cast<NSInteger>(setting.type);
    _value = static_cast<NSInteger>(setting.value);
  }
  return self;
}

@end

@implementation ODYImportSource

@synthesize sourceID = _sourceID;
@synthesize type = _type;
@synthesize appPath = _appPath;

- (instancetype)initWithSource:(const ody::ImportSource&)source {
  if ((self = [super init])) {
    _sourceID = source.id;
    _type = source.type;
    _appPath = @(source.app_path.c_str()) ?: @"";
  }
  return self;
}

@end

@implementation ODYImportSourceProfile

@synthesize name = _name;
@synthesize profileName = _profileName;
@synthesize type = _type;
@synthesize sourcePath = _sourcePath;
@synthesize supportedCategories = _supportedCategories;

- (instancetype)initWithProfile:(const ody::ImportSourceProfile&)profile {
  if ((self = [super init])) {
    _name = @(profile.name.c_str()) ?: @"";
    _profileName = @(profile.profile_name.c_str()) ?: @"";
    _type = profile.type;
    _sourcePath = @(profile.source_path.c_str()) ?: @"";
    _supportedCategories = profile.supported_categories;
  }
  return self;
}

@end

@implementation ODYBookmarkTreeNode

@synthesize title = _title;
@synthesize url = _url;
@synthesize isFolder = _isFolder;
@synthesize children = _children;

- (instancetype)initWithNode:(const ody::BookmarkTreeNode&)node {
  if ((self = [super init])) {
    _title = @(node.title.c_str()) ?: @"";
    _url = node.url.empty() ? nil : @(node.url.c_str());
    _isFolder = node.is_folder;
    NSMutableArray<ODYBookmarkTreeNode*>* children = [NSMutableArray array];
    for (const ody::BookmarkTreeNode& child : node.children) {
      [children addObject:[[ODYBookmarkTreeNode alloc] initWithNode:child]];
    }
    _children = children;
  }
  return self;
}

@end

@implementation ODYHistoryEntry

@synthesize url = _url;
@synthesize title = _title;
@synthesize visitTime = _visitTime;

- (instancetype)initWithEntry:(const ody::HistoryEntry&)entry {
  if ((self = [super init])) {
    _url = @(entry.url.c_str()) ?: @"";
    _title = @(entry.title.c_str()) ?: @"";
    _visitTime = [NSDate dateWithTimeIntervalSince1970:entry.visit_time];
  }
  return self;
}

@end

namespace {

ODYDownloadState ToDownloadState(ody::DownloadState state) {
  switch (state) {
    case ody::DownloadState::kInProgress:
      return ODYDownloadStateInProgress;
    case ody::DownloadState::kComplete:
      return ODYDownloadStateComplete;
    case ody::DownloadState::kCancelled:
      return ODYDownloadStateCancelled;
    case ody::DownloadState::kInterrupted:
      return ODYDownloadStateInterrupted;
  }
}

class DownloadsObserverBridge : public ody::Downloads::Observer {
 public:
  explicit DownloadsObserverBridge(ODYDownloads* downloads)
      : downloads_(downloads) {}
  void OnDownloadsInitialized(
      const std::vector<ody::Download>& downloads) override {
    [downloads_ downloadsInitialized:downloads];
  }
  void OnDownloadCreated(const ody::Download& download,
                         ody::Page* page) override {
    [downloads_ downloadCreated:download page:page];
  }
  void OnDownloadUpdated(const ody::Download& download,
                         ody::Page* page) override {
    [downloads_ downloadUpdated:download page:page];
  }
  void OnDownloadRemoved(const std::string& id) override {
    [downloads_ downloadRemoved:id];
  }

 private:
  __weak ODYDownloads* downloads_;
};

}  // namespace

@implementation ODYDownload

@synthesize identifier = _identifier;
@synthesize state = _state;
@synthesize receivedBytes = _receivedBytes;
@synthesize totalBytes = _totalBytes;
@synthesize bytesPerSecond = _bytesPerSecond;
@synthesize remainingSeconds = _remainingSeconds;
@synthesize targetFileURL = _targetFileURL;
@synthesize sourceURL = _sourceURL;
@synthesize sourceDomain = _sourceDomain;
@synthesize startTime = _startTime;
@synthesize paused = _paused;
@synthesize done = _done;
@synthesize canResume = _canResume;
@synthesize page = _page;

- (instancetype)initWithDownload:(const ody::Download&)download
                            page:(nullable ODYPage*)page {
  if ((self = [super init])) {
    _page = page;
    _identifier = ToNSString(download.id);
    _state = ToDownloadState(download.state);
    _receivedBytes = download.received_bytes;
    _totalBytes = download.total_bytes;
    _bytesPerSecond = download.bytes_per_second;
    _remainingSeconds = download.remaining_seconds;
    _targetFileURL =
        download.target_path.empty()
            ? nil
            : [NSURL fileURLWithPath:ToNSString(download.target_path)];
    _sourceURL = download.source_url.empty()
                     ? nil
                     : [NSURL URLWithString:ToNSString(download.source_url)];
    _sourceDomain = download.source_domain.empty()
                        ? nil
                        : ToNSString(download.source_domain);
    _startTime = [NSDate dateWithTimeIntervalSince1970:download.start_time];
    _paused = download.is_paused;
    _done = download.is_done;
    _canResume = download.can_resume;
  }
  return self;
}

@end

@implementation ODYDownloads {
  NSString* _profileIdentifier;
  ody::BrowserContextType _type;
  std::unique_ptr<DownloadsObserverBridge> _observer;
  std::unique_ptr<ody::Downloads> _downloads;
}

@synthesize delegate = _delegate;

- (instancetype)initWithProfileIdentifier:(NSString*)identifier
                                     type:(ody::BrowserContextType)type {
  if ((self = [super init])) {
    _profileIdentifier = [identifier copy];
    _type = type;
    _observer = std::make_unique<DownloadsObserverBridge>(self);
  }
  return self;
}

- (void)setDelegate:(nullable id<ODYDownloadsDelegate>)delegate {
  _delegate = delegate;
  if (delegate && !_downloads) {
    _downloads = ody::ObserveDownloads(_profileIdentifier.UTF8String ?: "",
                                       _type, _observer.get());
  }
}

- (void)pauseDownloadWithIdentifier:(NSString*)identifier {
  if (_downloads) {
    _downloads->Pause(identifier.UTF8String ?: "");
  }
}

- (void)resumeDownloadWithIdentifier:(NSString*)identifier {
  if (_downloads) {
    _downloads->Resume(identifier.UTF8String ?: "");
  }
}

- (void)cancelDownloadWithIdentifier:(NSString*)identifier {
  if (_downloads) {
    _downloads->Cancel(identifier.UTF8String ?: "");
  }
}

- (void)removeDownloadWithIdentifier:(NSString*)identifier {
  if (_downloads) {
    _downloads->Remove(identifier.UTF8String ?: "");
  }
}

- (void)downloadsInitialized:(const std::vector<ody::Download>&)downloads {
  NSMutableArray<ODYDownload*>* items = [NSMutableArray array];
  for (const ody::Download& download : downloads) {
    [items addObject:[[ODYDownload alloc] initWithDownload:download page:nil]];
  }
  [self.delegate downloadsDidInitialize:items];
}

- (ODYDownload*)download:(const ody::Download&)download page:(ody::Page*)page {
  auto found = PagesByCore().find(page);
  return [[ODYDownload alloc]
      initWithDownload:download
                  page:found == PagesByCore().end() ? nil : found->second];
}

- (void)downloadCreated:(const ody::Download&)download page:(ody::Page*)page {
  [self.delegate downloadWasCreated:[self download:download page:page]];
}

- (void)downloadUpdated:(const ody::Download&)download page:(ody::Page*)page {
  [self.delegate downloadWasUpdated:[self download:download page:page]];
}

- (void)downloadRemoved:(const std::string&)identifier {
  [self.delegate downloadWasRemovedWithIdentifier:ToNSString(identifier)];
}

@end

namespace {

class PreferencesObserverBridge : public ody::Preferences::Observer {
 public:
  explicit PreferencesObserverBridge(ODYPreferences* preferences)
      : preferences_(preferences) {}
  void OnDownloadLocationChanged() override {
    [preferences_ preferencesChanged];
  }
  void OnSearchEnginesChanged() override { [preferences_ preferencesChanged]; }
  void OnSearchSuggestEnabledChanged() override {
    [preferences_ preferencesChanged];
  }

 private:
  __weak ODYPreferences* preferences_;
};

}  // namespace

@implementation ODYSearchEngine

@synthesize name = _name;
@synthesize keyword = _keyword;
@synthesize url = _url;
@synthesize faviconURL = _faviconURL;
@synthesize prepopulated = _prepopulated;
@synthesize active = _active;

- (instancetype)initWithEngine:(const ody::SearchEngine&)engine {
  if ((self = [super init])) {
    _name = ToNSString(engine.name);
    _keyword = ToNSString(engine.keyword);
    _url = ToNSString(engine.url);
    _faviconURL = engine.favicon_url.empty()
                      ? nil
                      : [NSURL URLWithString:ToNSString(engine.favicon_url)];
    _prepopulated = engine.is_prepopulated;
    _active = engine.is_active;
  }
  return self;
}

@end

@implementation ODYPreferences {
  NSString* _profileIdentifier;
  std::unique_ptr<PreferencesObserverBridge> _observer;
  std::unique_ptr<ody::Preferences> _preferences;
}

@synthesize delegate = _delegate;

- (instancetype)initWithProfileIdentifier:(NSString*)identifier {
  if ((self = [super init])) {
    _profileIdentifier = [identifier copy];
    _observer = std::make_unique<PreferencesObserverBridge>(self);
  }
  return self;
}

- (void)setDelegate:(nullable id<ODYPreferencesDelegate>)delegate {
  _delegate = delegate;
  [self start];
}

- (void)start {
  if (!_preferences) {
    _preferences = ody::ObservePreferences(_profileIdentifier.UTF8String ?: "",
                                           _observer.get());
  }
}

- (nullable NSURL*)downloadDirectory {
  std::optional<ody::DownloadLocation> location =
      _preferences ? _preferences->GetDownloadLocation() : std::nullopt;
  return location ? [NSURL fileURLWithPath:ToNSString(location->directory)
                               isDirectory:YES]
                  : nil;
}

- (void)setDownloadDirectory:(nullable NSURL*)directory {
  [self start];
  if (directory.path) {
    _preferences->SetDownloadDirectory(directory.path.UTF8String);
  }
}

- (BOOL)asksWhereToSaveDownloads {
  std::optional<ody::DownloadLocation> location =
      _preferences ? _preferences->GetDownloadLocation() : std::nullopt;
  return location && location->asks_each_time;
}

- (void)setAsksWhereToSaveDownloads:(BOOL)asks {
  [self start];
  _preferences->SetAsksWhereToSaveDownloads(asks);
}

- (nullable NSArray<ODYSearchEngine*>*)searchEngines {
  std::optional<std::vector<ody::SearchEngine>> engines =
      _preferences ? _preferences->GetSearchEngines() : std::nullopt;
  if (!engines) {
    return nil;
  }
  NSMutableArray<ODYSearchEngine*>* result = [NSMutableArray array];
  for (const ody::SearchEngine& engine : *engines) {
    [result addObject:[[ODYSearchEngine alloc] initWithEngine:engine]];
  }
  return result;
}

- (nullable ODYSearchEngine*)defaultSearchEngine {
  std::optional<ody::SearchEngine> engine =
      _preferences ? _preferences->GetDefaultSearchEngine() : std::nullopt;
  return engine ? [[ODYSearchEngine alloc] initWithEngine:*engine] : nil;
}

- (void)setDefaultSearchEngineWithKeyword:(NSString*)keyword {
  [self start];
  _preferences->SetDefaultSearchEngine(keyword.UTF8String ?: "");
}

- (void)addSearchEngineWithName:(NSString*)name
                        keyword:(NSString*)keyword
                            url:(NSString*)url
                     faviconURL:(nullable NSURL*)faviconURL {
  [self start];
  ody::SearchEngine engine;
  engine.name = name.UTF8String ?: "";
  engine.keyword = keyword.UTF8String ?: "";
  engine.url = url.UTF8String ?: "";
  engine.favicon_url = faviconURL.absoluteString.UTF8String ?: "";
  _preferences->AddSearchEngine(engine);
}

- (BOOL)searchSuggestEnabled {
  std::optional<bool> enabled =
      _preferences ? _preferences->GetSearchSuggestEnabled() : std::nullopt;
  return enabled.value_or(true);
}

- (void)setSearchSuggestEnabled:(BOOL)enabled {
  [self start];
  _preferences->SetSearchSuggestEnabled(enabled);
}

- (void)preferencesChanged {
  [self.delegate preferencesDidChange:self];
}

@end

@implementation ODYAutocompleteMatch {
  ody::AutocompleteMatch _match;
}

@synthesize type = _type;
@synthesize provider = _provider;
@synthesize contents = _contents;
@synthesize matchDescription = _matchDescription;
@synthesize destinationURL = _destinationURL;
@synthesize fillIntoEdit = _fillIntoEdit;
@synthesize inlineAutocompletion = _inlineAutocompletion;
@synthesize keyword = _keyword;
@synthesize additionalInfo = _additionalInfo;

- (instancetype)initWithMatch:(const ody::AutocompleteMatch&)match {
  if ((self = [super init])) {
    _match = match;
    _type = ToNSString(match.type);
    _provider = ToNSString(match.provider);
    _contents = ToNSString(match.contents);
    _matchDescription = ToNSString(match.description);
    _destinationURL =
        match.destination_url.empty()
            ? nil
            : [NSURL URLWithString:ToNSString(match.destination_url)];
    _fillIntoEdit = ToNSString(match.fill_into_edit);
    _inlineAutocompletion = ToNSString(match.inline_autocompletion);
    _keyword = ToNSString(match.keyword);
    NSMutableDictionary<NSString*, NSString*>* info =
        [NSMutableDictionary dictionary];
    for (const auto& [key, value] : match.additional_info) {
      info[ToNSString(key)] = ToNSString(value);
    }
    _additionalInfo = info;
  }
  return self;
}

- (const ody::AutocompleteMatch&)match {
  return _match;
}

- (NSInteger)relevance {
  return _match.relevance;
}

- (BOOL)allowedToBeDefault {
  return _match.allowed_to_be_default;
}

- (BOOL)isDeletable {
  return _match.deletable;
}

- (BOOL)swapsContentsAndDescription {
  return _match.swap_contents_and_description;
}

- (BOOL)isFromKeyword {
  return _match.from_keyword;
}

- (BOOL)isFromPrevious {
  return _match.from_previous;
}

@end

namespace {

NSArray<ODYAutocompleteMatch*>* ToNSArray(
    const std::vector<ody::AutocompleteMatch>& matches) {
  NSMutableArray<ODYAutocompleteMatch*>* result = [NSMutableArray array];
  for (const ody::AutocompleteMatch& match : matches) {
    [result addObject:[[ODYAutocompleteMatch alloc] initWithMatch:match]];
  }
  return result;
}

}  // namespace

@implementation ODYAutocompleteResult

@synthesize combinedMatches = _combinedMatches;
@synthesize perProviderMatches = _perProviderMatches;

- (instancetype)initWithResult:(const ody::AutocompleteResult&)result {
  if ((self = [super init])) {
    _combinedMatches = ToNSArray(result.combined_matches);
    _perProviderMatches = ToNSArray(result.per_provider_matches);
  }
  return self;
}

@end

@implementation ODYAutocomplete {
  std::unique_ptr<ody::Autocomplete> _autocomplete;
}

- (instancetype)initWithProfileIdentifier:(NSString*)identifier
                                     type:(ody::BrowserContextType)type {
  if ((self = [super init])) {
    _autocomplete = ody::CreateAutocomplete(identifier.UTF8String ?: "", type);
  }
  return self;
}

- (void)startWithText:(NSString*)text
               cursorPosition:(NSUInteger)cursorPosition
    preventInlineAutocomplete:(BOOL)preventInlineAutocomplete
                   startFresh:(BOOL)startFresh
                      keyword:(nullable NSString*)keyword
                   currentURL:(nullable NSURL*)currentURL
                   completion:
                       (void (^)(ODYAutocompleteResult*, BOOL))completion {
  ody::AutocompleteInput input;
  input.text = text.UTF8String ?: "";
  input.cursor_position = cursorPosition;
  input.prevent_inline_autocomplete = preventInlineAutocomplete;
  input.start_fresh = startFresh;
  input.keyword = keyword.UTF8String ?: "";
  input.current_url = currentURL.absoluteString.UTF8String ?: "";
  void (^handler)(ODYAutocompleteResult*, BOOL) = [completion copy];
  _autocomplete->Start(
      input, [handler](const ody::AutocompleteResult& result, bool done) {
        handler([[ODYAutocompleteResult alloc] initWithResult:result], done);
      });
}

- (void)stop {
  _autocomplete->Stop();
}

- (void)deleteMatch:(ODYAutocompleteMatch*)match {
  _autocomplete->DeleteMatch(match.match);
}

@end

@implementation ODYExtension

@synthesize identifier = _identifier;
@synthesize name = _name;
@synthesize extensionDescription = _extensionDescription;
@synthesize version = _version;
@synthesize enabled = _enabled;
@synthesize hasAction = _hasAction;
@synthesize fromWebstore = _fromWebstore;

- (instancetype)initWithExtension:(const ody::Extension&)extension {
  if ((self = [super init])) {
    _identifier = ToNSString(extension.id);
    _name = ToNSString(extension.name);
    _extensionDescription = ToNSString(extension.description);
    _version = ToNSString(extension.version);
    _enabled = extension.enabled;
    _hasAction = extension.has_action;
    _fromWebstore = extension.from_webstore;
  }
  return self;
}

@end

namespace {

class ExtensionsObserverBridge : public ody::Extensions::Observer {
 public:
  explicit ExtensionsObserverBridge(ODYExtensions* extensions)
      : extensions_(extensions) {}
  void OnExtensionsInitialized(
      const std::vector<ody::Extension>& extensions) override {
    NSMutableArray<ODYExtension*>* items = [NSMutableArray array];
    for (const ody::Extension& extension : extensions) {
      [items addObject:[[ODYExtension alloc] initWithExtension:extension]];
    }
    [extensions_.target extensionsDidInitialize:items];
  }
  void OnExtensionInstalled(const ody::Extension& extension) override {
    [extensions_.target extensionWasInstalled:[[ODYExtension alloc]
                                                  initWithExtension:extension]];
  }
  void OnExtensionUninstalled(const std::string& id) override {
    [extensions_.target extensionWasUninstalledWithIdentifier:ToNSString(id)];
  }
  void OnExtensionEnabled(const ody::Extension& extension) override {
    [extensions_.target
        extensionWasEnabled:[[ODYExtension alloc] initWithExtension:extension]];
  }
  void OnExtensionDisabled(const ody::Extension& extension) override {
    [extensions_.target extensionWasDisabled:[[ODYExtension alloc]
                                                 initWithExtension:extension]];
  }

 private:
  __weak ODYExtensions* extensions_;
};

}  // namespace

@implementation ODYExtensions {
  NSString* _profileIdentifier;
  std::unique_ptr<ExtensionsObserverBridge> _observer;
  std::unique_ptr<ody::Extensions> _extensions;
}

@synthesize delegate = _delegate;

- (instancetype)initWithProfileIdentifier:(NSString*)identifier {
  if ((self = [super init])) {
    _profileIdentifier = [identifier copy];
    _observer = std::make_unique<ExtensionsObserverBridge>(self);
  }
  return self;
}

- (id<ODYExtensionsDelegate>)target {
  return _delegate;
}

- (void)setDelegate:(nullable id<ODYExtensionsDelegate>)delegate {
  _delegate = delegate;
  if (delegate && !_extensions) {
    _extensions = ody::ObserveExtensions(_profileIdentifier.UTF8String ?: "",
                                         _observer.get());
  }
}

- (void)installJSONFormatter {
  if (_extensions) {
    _extensions->InstallJsonFormatter();
  }
}

- (void)setExtensionWithIdentifier:(NSString*)identifier enabled:(BOOL)enabled {
  if (_extensions) {
    _extensions->SetEnabled(identifier.UTF8String ?: "", enabled);
  }
}

- (void)uninstallExtensionWithIdentifier:(NSString*)identifier {
  if (_extensions) {
    _extensions->Uninstall(identifier.UTF8String ?: "");
  }
}

@end

@implementation ODYExtensionToolbarAction

@synthesize identifier = _identifier;
@synthesize accessibleName = _accessibleName;
@synthesize tooltip = _tooltip;
@synthesize icon = _icon;
@synthesize enabled = _enabled;
@synthesize pinnedPosition = _pinnedPosition;

- (instancetype)initWithAction:(const ody::ExtensionToolbarAction&)action {
  if ((self = [super init])) {
    _identifier = ToNSString(action.id);
    _accessibleName = ToNSString(action.accessible_name);
    _tooltip = ToNSString(action.tooltip);
    _icon = (__bridge NSImage*)action.icon.get();
    _enabled = action.enabled;
    _pinnedPosition = action.pinned_position;
  }
  return self;
}

@end

namespace {

class BrowserObserverBridge : public ody::Browser::Observer {
 public:
  explicit BrowserObserverBridge(ODYBrowser* browser) : browser_(browser) {}
  void OnExtensionToolbarActionsChanged(
      const std::vector<ody::ExtensionToolbarAction>& actions) override {
    NSMutableArray<ODYExtensionToolbarAction*>* items = [NSMutableArray array];
    for (const ody::ExtensionToolbarAction& action : actions) {
      [items
          addObject:[[ODYExtensionToolbarAction alloc] initWithAction:action]];
    }
    ODYBrowser* browser = browser_;
    [browser.target browser:browser didUpdateExtensionToolbarActions:items];
  }
  void OnExtensionPopupOpened(const std::string& extension_id,
                              void* ns_view,
                              int width,
                              int height) override {
    ODYBrowser* browser = browser_;
    [browser.target browser:browser
        didOpenExtensionPopup:ToNSString(extension_id)
                         view:(__bridge NSView*)ns_view
                         size:NSMakeSize(width, height)];
  }
  void OnExtensionPopupResized(int width, int height) override {
    ODYBrowser* browser = browser_;
    [browser.target browser:browser
        didResizeExtensionPopup:NSMakeSize(width, height)];
  }
  void OnExtensionPopupClosed() override {
    ODYBrowser* browser = browser_;
    [browser.target browserDidCloseExtensionPopup:browser];
  }
  void OnBrowserOpenedPage(std::unique_ptr<ody::Page> page,
                           bool is_active) override {
    ODYBrowser* browser = browser_;
    ODYPage* opened = [[ODYPage alloc] initWithDelegate:nil];
    [opened setPage:std::move(page)];
    [browser.target browser:browser didOpenPage:opened active:is_active];
  }
  void OnBrowserRestoredPages(std::vector<ody::RestoredPage> pages) override {
    ODYBrowser* browser = browser_;
    NSMutableArray<ODYPage*>* restored = [NSMutableArray array];
    NSMutableArray<NSNumber*>* ids = [NSMutableArray array];
    for (ody::RestoredPage& entry : pages) {
      ODYPage* page = [[ODYPage alloc] initWithDelegate:nil];
      [page setPage:std::move(entry.page)];
      [restored addObject:page];
      [ids addObject:@(entry.last_session_id)];
    }
    [browser.target browser:browser
            didRestorePages:restored
             lastSessionIDs:ids];
  }

 private:
  __weak ODYBrowser* browser_;
};

}  // namespace

@implementation ODYBrowser {
  __weak id<ODYBrowserDelegate> _delegate;
  std::unique_ptr<BrowserObserverBridge> _observer;
  std::unique_ptr<ody::Browser> _browser;
}

- (instancetype)initWithWindowIdentifier:(NSString*)windowIdentifier
                       profileIdentifier:(NSString*)profileIdentifier
                                    type:(ody::BrowserContextType)type
                                   popup:(BOOL)popup
                                delegate:(id<ODYBrowserDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _observer = std::make_unique<BrowserObserverBridge>(self);
    _browser = ody::ObserveBrowser(
        windowIdentifier.UTF8String ?: "", profileIdentifier.UTF8String ?: "",
        type, popup ? ody::BrowserType::kPopup : ody::BrowserType::kNormal,
        _observer.get());
  }
  return self;
}

- (void)dealloc {
  // Before the observer it reports to.
  _browser.reset();
}

- (id<ODYBrowserDelegate>)target {
  return _delegate;
}

- (void)executeExtensionAction:(NSString*)identifier {
  _browser->ExecuteExtensionAction(identifier.UTF8String ?: "");
}

- (void)setExtension:(NSString*)identifier pinned:(BOOL)pinned {
  _browser->SetExtensionPinned(identifier.UTF8String ?: "", pinned);
}

- (void)showExtensionContextMenu:(NSString*)identifier {
  _browser->ShowExtensionContextMenu(identifier.UTF8String ?: "");
}

- (void)focusExtensionPopup {
  _browser->FocusExtensionPopup();
}

- (void)closeExtensionPopup {
  _browser->CloseExtensionPopup();
}

@end

@implementation ODYProfileAttributes

@synthesize identifier = _identifier;
@synthesize name = _name;

- (instancetype)initWithAttributes:(const ody::ProfileAttributes&)attributes {
  if ((self = [super init])) {
    _identifier = @(attributes.id.c_str());
    _name = @(attributes.name.c_str());
  }
  return self;
}

@end

@implementation ODYProfile {
  NSString* _identifier;
  ody::BrowserContextType _type;
}

@synthesize downloads = _downloads;
@synthesize preferences = _preferences;
@synthesize extensions = _extensions;

- (instancetype)initWithIdentifier:(NSString*)identifier
                              type:(ody::BrowserContextType)type
                            parent:(nullable ODYProfile*)parent {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _type = type;
    _downloads = [[ODYDownloads alloc] initWithProfileIdentifier:identifier
                                                            type:type];
    _preferences =
        parent.preferences
            ?: [[ODYPreferences alloc] initWithProfileIdentifier:identifier];
    _extensions =
        parent.extensions
            ?: [[ODYExtensions alloc] initWithProfileIdentifier:identifier];
  }
  return self;
}

- (void)createPageInWindow:(NSString*)windowIdentifier
        restoringSessionID:(int32_t)sessionID
                  delegate:(nullable id<ODYPageDelegate>)delegate
                completion:(void (^)(ODYPage* _Nullable, BOOL))completion {
  ODYPage* page = [[ODYPage alloc] initWithDelegate:delegate];
  void (^handler)(ODYPage* _Nullable, BOOL) = [completion copy];
  ody::CreatePage(
      windowIdentifier.UTF8String ?: "", _identifier.UTF8String ?: "", _type,
      sessionID < 0 ? std::nullopt : std::optional(sessionID), page.observer,
      [page, handler](std::unique_ptr<ody::Page> created, bool restored) {
        if (!created) {
          handler(nil, NO);
          return;
        }
        [page setPage:std::move(created)];
        handler(page, restored);
      });
}

- (nullable NSArray<ODYSiteSetting*>*)changedSiteSettingsForURL:(NSURL*)url {
  std::optional<std::vector<ody::SiteSetting>> settings =
      ody::GetChangedSiteSettings(_identifier.UTF8String ?: "", _type,
                                  url.absoluteString.UTF8String ?: "");
  if (!settings) {
    return nil;
  }
  NSMutableArray<ODYSiteSetting*>* result = [NSMutableArray array];
  for (const ody::SiteSetting& setting : *settings) {
    [result addObject:[[ODYSiteSetting alloc] initWithSetting:setting]];
  }
  return result;
}

- (ODYAutocomplete*)makeAutocomplete {
  return [[ODYAutocomplete alloc] initWithProfileIdentifier:_identifier
                                                       type:_type];
}

- (ODYBrowser*)browserInWindow:(NSString*)windowIdentifier
                         popup:(BOOL)popup
                      delegate:(id<ODYBrowserDelegate>)delegate {
  return [[ODYBrowser alloc] initWithWindowIdentifier:windowIdentifier
                                    profileIdentifier:_identifier
                                                 type:_type
                                                popup:popup
                                             delegate:delegate];
}

- (void)setSiteSetting:(NSInteger)type to:(NSInteger)value forURL:(NSURL*)url {
  ody::SetSiteSetting(_identifier.UTF8String ?: "", _type,
                      url.absoluteString.UTF8String ?: "",
                      static_cast<ody::SiteSettingType>(type),
                      static_cast<ody::SiteSettingValue>(value));
}

- (void)loadDocumentAtURL:(NSURL*)url
               completion:(void (^)(NSString*, NSInteger, NSData* _Nullable))
                              completion {
  void (^handler)(NSString*, NSInteger, NSData*) = [completion copy];
  ody::LoadProfileDocument(
      _identifier.UTF8String ?: "", _type, url.absoluteString.UTF8String ?: "",
      [handler](std::string final_url, int status,
                std::optional<std::string> body) {
        handler(ToNSString(final_url), status,
                body ? [NSData dataWithBytes:body->data() length:body->size()]
                     : nil);
      });
}

- (void)importFromProfileAtPath:(NSString*)sourcePath
                     sourceType:(NSInteger)sourceType
                     categories:(ODYImportCategory)categories
                       delegate:(id<ODYImportDelegate>)delegate {
  auto error = [](const std::string& error) -> NSString* {
    return error.empty() ? nil : base::SysUTF8ToNSString(error);
  };
  if (_type != ody::BrowserContextType::kNormal) {
    [delegate didImportEnd:@"An incognito profile takes no import."];
    return;
  }
  ody::ImportData(
      _identifier.UTF8String ?: "", static_cast<int>(sourceType),
      base::SysNSStringToUTF8(sourcePath), static_cast<int>(categories),
      {[delegate](int category) { [delegate didImportCategoryStart:category]; },
       [delegate, error](int category, const std::string& message) {
         [delegate didImportCategoryEnd:category error:error(message)];
       },
       [delegate, error](const std::string& message) {
         [delegate didImportEnd:error(message)];
       }});
}

- (void)getImportedBookmarksTree:
    (void (^)(NSArray<ODYBookmarkTreeNode*>*))completion {
  void (^handler)(NSArray<ODYBookmarkTreeNode*>*) = [completion copy];
  if (_type != ody::BrowserContextType::kNormal) {
    handler(@[]);
    return;
  }
  ody::GetImportedBookmarksTree(
      _identifier.UTF8String ?: "",
      [handler](std::vector<ody::BookmarkTreeNode> nodes) {
        NSMutableArray<ODYBookmarkTreeNode*>* result = [NSMutableArray array];
        for (const ody::BookmarkTreeNode& node : nodes) {
          [result addObject:[[ODYBookmarkTreeNode alloc] initWithNode:node]];
        }
        handler(result);
      });
}

- (void)clearBookmarks {
  if (_type == ody::BrowserContextType::kNormal) {
    ody::ClearBookmarks(_identifier.UTF8String ?: "");
  }
}

- (void)importPasswords:(NSString*)path
             completion:(void (^)(ODYPasswordsImportResult))completion {
  void (^handler)(ODYPasswordsImportResult) = [completion copy];
  if (_type != ody::BrowserContextType::kNormal) {
    handler(ODYPasswordsImportResultProfileUnavailable);
    return;
  }
  ody::ImportPasswords(_identifier.UTF8String ?: "",
                       base::SysNSStringToUTF8(path),
                       [handler](ody::PasswordsImportResult result) {
                         handler(static_cast<ODYPasswordsImportResult>(result));
                       });
}

- (void)queryHistoryWithSearchText:(NSString*)searchText
                        maxResults:(NSInteger)maxResults
                        completion:
                            (void (^)(NSArray<ODYHistoryEntry*>*))completion {
  void (^handler)(NSArray<ODYHistoryEntry*>*) = [completion copy];
  ody::QueryHistory(
      _identifier.UTF8String ?: "", searchText.UTF8String ?: "",
      static_cast<int>(maxResults),
      [handler](std::vector<ody::HistoryEntry> entries) {
        NSMutableArray<ODYHistoryEntry*>* result = [NSMutableArray array];
        for (const ody::HistoryEntry& entry : entries) {
          [result addObject:[[ODYHistoryEntry alloc] initWithEntry:entry]];
        }
        handler(result);
      });
}

- (void)faviconForPageURL:(NSString*)url
               completion:(void (^)(NSImage* _Nullable))completion {
  void (^handler)(NSImage* _Nullable) = [completion copy];
  ody::GetFaviconForPage(
      _identifier.UTF8String ?: "", url.UTF8String ?: "",
      [handler](void* image) { handler((__bridge NSImage*)image); });
}

- (void)setUserVisibleName:(NSString*)name {
  ody::SetProfileName(_identifier.UTF8String ?: "", name.UTF8String ?: "");
}

@end

@implementation ODYEngine {
  NSMutableDictionary<NSString*, ODYProfile*>* _profiles;
  NSMutableDictionary<NSString*, ODYProfile*>* _incognitoProfiles;
}

+ (ODYEngine*)sharedEngine {
  static ODYEngine* engine = [[ODYEngine alloc] initShared];
  return engine;
}

- (instancetype)initShared {
  if ((self = [super init])) {
    _profiles = [[NSMutableDictionary alloc] init];
    _incognitoProfiles = [[NSMutableDictionary alloc] init];
  }
  return self;
}

- (ODYProfile*)profileWithIdentifier:(NSString*)identifier
                           incognito:(BOOL)incognito {
  NSMutableDictionary<NSString*, ODYProfile*>* profiles =
      incognito ? _incognitoProfiles : _profiles;
  ODYProfile* profile = profiles[identifier];
  if (!profile) {
    profile = [[ODYProfile alloc]
        initWithIdentifier:identifier
                      type:incognito ? ody::BrowserContextType::kIncognito
                                     : ody::BrowserContextType::kNormal
                    parent:incognito ? [self profileWithIdentifier:identifier
                                                         incognito:NO]
                                     : nil];
    profiles[identifier] = profile;
  }
  return profile;
}

- (NSArray<ODYProfileAttributes*>*)availableProfileAttributes {
  NSMutableArray<ODYProfileAttributes*>* result = [NSMutableArray array];
  for (const ody::ProfileAttributes& attributes :
       ody::GetAvailableProfileAttributes()) {
    [result
        addObject:[[ODYProfileAttributes alloc] initWithAttributes:attributes]];
  }
  return result;
}

- (void)availableImportSources:
    (void (^)(NSArray<ODYImportSource*>*))completion {
  void (^handler)(NSArray<ODYImportSource*>*) = [completion copy];
  ody::AvailableImportSources([handler](std::vector<ody::ImportSource> all) {
    NSMutableArray<ODYImportSource*>* result = [NSMutableArray array];
    for (const ody::ImportSource& source : all) {
      [result addObject:[[ODYImportSource alloc] initWithSource:source]];
    }
    handler(result);
  });
}

- (void)loadImportSourceProfiles:(NSInteger)sourceID
                      completion:(void (^)(NSArray<ODYImportSourceProfile*>*))
                                     completion {
  void (^handler)(NSArray<ODYImportSourceProfile*>*) = [completion copy];
  ody::LoadImportSourceProfiles(
      static_cast<int>(sourceID),
      [handler](std::vector<ody::ImportSourceProfile> all) {
        NSMutableArray<ODYImportSourceProfile*>* result =
            [NSMutableArray array];
        for (const ody::ImportSourceProfile& profile : all) {
          [result addObject:[[ODYImportSourceProfile alloc]
                                initWithProfile:profile]];
        }
        handler(result);
      });
}

- (void)createProfileWithIdentifier:(NSString*)identifier
                               name:(NSString*)name
                         completion:(void (^)(BOOL))completion {
  void (^handler)(BOOL) = [completion copy];
  ody::CreateProfile(identifier.UTF8String ?: "", name.UTF8String ?: "",
                     [handler](bool loaded) { handler(loaded); });
}

- (BOOL)deleteProfileWithIdentifier:(NSString*)identifier {
  [_profiles removeObjectForKey:identifier];
  [_incognitoProfiles removeObjectForKey:identifier];
  return ody::DeleteProfile(identifier.UTF8String ?: "");
}

- (void)attachWindow:(NSWindow*)window withIdentifier:(NSString*)identifier {
  ody::AttachWindow(identifier.UTF8String ?: "", (__bridge void*)window);
}

- (void)closeWindowWithIdentifier:(NSString*)identifier {
  ody::CloseWindow(identifier.UTF8String ?: "");
}

- (void)askToLeaveWindowWithIdentifier:(NSString*)identifier
                            completion:(void (^)(BOOL))completion {
  void (^handler)(BOOL) = [completion copy];
  ody::AskToLeaveWindow(identifier.UTF8String ?: "",
                        [handler](bool leave) { handler(leave); });
}

- (void)setRestoresLastSession:(BOOL)restores {
  ody::SetRestoresLastSession(restores);
}

- (void)finishedRestoringWindows {
  ody::FinishedRestoringWindows();
}

- (void)saveSessionsForQuit {
  ody::SaveSessionsForQuit();
}

- (void)shutDownForQuit:(void (^)(void))completion {
  void (^handler)(void) = [completion copy];
  ody::ShutDownForQuit([handler] { handler(); });
}

- (void)setBlockLists:(NSArray<NSString*>*)lists
           completion:(void (^)(BOOL))completion {
  std::vector<std::string> texts;
  for (NSString* text in lists) {
    texts.emplace_back(text.UTF8String ?: "");
  }
  void (^handler)(BOOL) = [completion copy];
  ody::SetBlockLists(std::move(texts),
                     [handler](bool success) { handler(success); });
}

- (void)setAdBlockExcludedHosts:(NSArray<NSString*>*)hosts {
  std::vector<std::string> values;
  for (NSString* host in hosts) {
    values.emplace_back(host.UTF8String ?: "");
  }
  ody::SetAdBlockExcludedHosts(std::move(values));
}

@end

namespace {

struct ReadyTarget {
  ODYCoreReadyCallback callback;
  raw_ptr<void> context;
};

void RunReady(void* target) {
  auto* ready = static_cast<ReadyTarget*>(target);
  ready->callback(ready->context.get(),
                  (__bridge void*)[ODYEngine sharedEngine]);
}

}  // namespace

int ODYCoreMain(int argc,
                const char* _Nullable* _Nonnull argv,
                ODYCoreReadyCallback ready,
                void* _Nullable context) {
  ReadyTarget target{ready, context};
  return ody::RunEngine(argc, argv, &RunReady, &target);
}
