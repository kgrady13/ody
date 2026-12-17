#include "ody/browser/page_impl.h"

#import <AppKit/AppKit.h>

#include <algorithm>
#include <set>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/location.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "base/supports_user_data.h"
#include "base/task/bind_post_task.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "cc/trees/render_frame_metadata.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/profiles/profile.h"
#import "chrome/browser/renderer_host/chrome_render_widget_host_view_mac_history_swiper.h"
#include "chrome/browser/sessions/tab_restore_service_factory.h"
#include "chrome/browser/ssl/chrome_security_state_util.h"
#include "chrome/browser/tab_contents/tab_util.h"
#include "chrome/browser/ui/browser_live_tab_context.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/exclusive_access/exclusive_access_manager.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_model.h"
#include "chrome/browser/ui/tabs/tab_muted_utils.h"
#include "chrome/browser/ui/thumbnails/thumbnail_tab_helper.h"
#include "chrome/common/pref_names.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/find_in_page/find_notification_details.h"
#include "components/find_in_page/find_types.h"
#include "components/prefs/pref_service.h"
#include "components/security_state/core/security_state.h"
#include "components/sessions/content/content_live_tab.h"
#include "components/sessions/content/session_tab_helper.h"
#include "components/sessions/core/tab_restore_service.h"
#include "components/tabs/public/tab_interface.h"
#include "components/url_formatter/elide_url.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/frame_tree_node_id.h"
#include "content/public/browser/media_session.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_frame_metadata_provider.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/site_instance.h"
#include "content/public/browser/video_picture_in_picture_window_controller.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/referrer.h"
#include "content/public/common/url_constants.h"
#include "ody/browser/devtools_impl.h"
#include "ody/browser/profile_services.h"
#include "ody/browser/window_browser.h"
#include "services/media_session/public/mojom/media_session.mojom.h"
#include "skia/ext/skia_utils_mac.h"
#include "third_party/blink/public/common/input/web_input_event.h"
#include "third_party/blink/public/common/input/web_keyboard_event.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/common/renderer_preferences/renderer_preferences.h"
#include "third_party/blink/public/mojom/frame/fullscreen.mojom.h"
#include "third_party/blink/public/mojom/input/input_event_result.mojom-shared.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/base/page_transition_types.h"
#include "ui/base/window_open_disposition.h"
#include "ui/gfx/font_list.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/geometry/size.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/range/range.h"
#include "url/gurl.h"

namespace ody {
namespace {

const void* const kPageMarkerKey = &kPageMarkerKey;

class PageMarker : public base::SupportsUserData::Data {
 public:
  explicit PageMarker(base::WeakPtr<PageImpl> page) : page_(std::move(page)) {}
  PageImpl* page() const { return page_.get(); }

 private:
  base::WeakPtr<PageImpl> page_;
};

std::set<PageImpl*>& OpenPages() {
  static base::NoDestructor<std::set<PageImpl*>> pages;
  return *pages;
}

bool ToOpenDisposition(WindowOpenDisposition disposition,
                       OpenDisposition* result) {
  switch (disposition) {
    case WindowOpenDisposition::kNewForegroundTab:
    case WindowOpenDisposition::kSingletonTab:
    case WindowOpenDisposition::kSwitchToTab:
      *result = OpenDisposition::kForegroundTab;
      return true;
    case WindowOpenDisposition::kNewBackgroundTab:
      *result = OpenDisposition::kBackgroundTab;
      return true;
    case WindowOpenDisposition::kNewWindow:
      *result = OpenDisposition::kNewWindow;
      return true;
    case WindowOpenDisposition::kNewPopup:
      *result = OpenDisposition::kPopup;
      return true;
    case WindowOpenDisposition::kNewSplitView:
      *result = OpenDisposition::kBackgroundTab;
      return true;
    case WindowOpenDisposition::kSplitView:
      *result = OpenDisposition::kSplitView;
      return true;
    default:
      return false;
  }
}

RendererExit ToRendererExit(base::TerminationStatus status) {
  switch (status) {
    case base::TERMINATION_STATUS_NORMAL_TERMINATION:
      return RendererExit::kNormal;
    case base::TERMINATION_STATUS_PROCESS_WAS_KILLED:
      return RendererExit::kKilled;
    case base::TERMINATION_STATUS_PROCESS_CRASHED:
      return RendererExit::kCrashed;
    case base::TERMINATION_STATUS_STILL_RUNNING:
      return RendererExit::kStillRunning;
    case base::TERMINATION_STATUS_LAUNCH_FAILED:
      return RendererExit::kLaunchFailed;
    case base::TERMINATION_STATUS_OOM:
      return RendererExit::kOutOfMemory;
    case base::TERMINATION_STATUS_EVICTED_FOR_MEMORY:
      return RendererExit::kEvictedForMemory;
    default:
      return RendererExit::kAbnormal;
  }
}

}  // namespace

// static
std::unique_ptr<PageImpl> PageImpl::Create(WindowBrowser* window_browser,
                                           Page::Observer* observer) {
  std::unique_ptr<PageImpl> page(new PageImpl(window_browser, observer));
  if (!page->Insert(
          content::WebContents::Create(content::WebContents::CreateParams(
              window_browser->browser()->GetProfile())))) {
    return nullptr;
  }
  return page;
}

// static
std::unique_ptr<PageImpl> PageImpl::Restore(WindowBrowser* window_browser,
                                            int32_t session_id,
                                            Page::Observer* observer) {
  BrowserWindowInterface* browser = window_browser->browser();
  sessions::TabRestoreService* service =
      TabRestoreServiceFactory::GetForProfile(browser->GetProfile());
  BrowserLiveTabContext* context = BrowserLiveTabContext::From(browser);
  if (!service || !context) {
    return nullptr;
  }
  // In the background: the app's sidebar selects the tab, not Chrome.
  std::optional<std::vector<sessions::LiveTab*>> tabs =
      service->RestoreEntryById(context,
                                SessionID::FromSerializedValue(session_id),
                                WindowOpenDisposition::kNewBackgroundTab);
  if (!tabs || tabs->size() != 1) {
    return nullptr;
  }
  content::WebContents* contents =
      &static_cast<sessions::ContentLiveTab*>(tabs->front())->GetWebContents();
  // Chrome hides the view of a tab restored in the background until a
  // BrowserView shows it; Ody has none.
  contents->GetNativeView().GetNativeNSView().hidden = NO;
  std::unique_ptr<PageImpl> page(new PageImpl(window_browser, observer));
  page->Adopt(contents);
  return page;
}

// static
std::unique_ptr<PageImpl> PageImpl::AdoptInserted(
    WindowBrowser* window_browser,
    content::WebContents* contents) {
  // As for a restored tab: Chrome hides a background tab's view until a
  // BrowserView shows it.
  contents->GetNativeView().GetNativeNSView().hidden = NO;
  std::unique_ptr<PageImpl> page(
      new PageImpl(window_browser, /*observer=*/nullptr));
  page->Adopt(contents);
  return page;
}

// static
PageImpl* PageImpl::FromWebContents(content::WebContents* contents) {
  auto* marker =
      static_cast<PageMarker*>(contents->GetUserData(kPageMarkerKey));
  return marker ? marker->page() : nullptr;
}

// static
void PageImpl::CloseAll() {
  std::vector<PageImpl*> pages(OpenPages().begin(), OpenPages().end());
  for (PageImpl* page : pages) {
    page->Drop();
  }
}

PageImpl::PageImpl(WindowBrowser* window_browser, Page::Observer* observer)
    : window_browser_(window_browser->GetWeakPtr()),
      observer_(observer),
      devtools_(std::make_unique<DevToolsImpl>(this)) {
  capture_observation_.Observe(MediaCaptureDevicesDispatcher::GetInstance()
                                   ->GetMediaStreamCaptureIndicator()
                                   .get());
}

PageImpl::~PageImpl() {
  observer_ = nullptr;
  Drop();
}

bool PageImpl::Insert(std::unique_ptr<content::WebContents> contents) {
  content::WebContents* page = contents.get();
  if (!window_browser_ || !window_browser_->Insert(std::move(contents))) {
    return false;
  }
  // Hidden until its view first joins a window, as Chrome's background tabs.
  page->WasHidden();
  Adopt(page);
  return true;
}

void PageImpl::Adopt(content::WebContents* contents) {
  contents->SetUserData(
      kPageMarkerKey, std::make_unique<PageMarker>(weak_factory_.GetWeakPtr()));
  Bind(contents);
  OpenPages().insert(this);
}

std::unique_ptr<PageImpl> PageImpl::Wrap(
    std::unique_ptr<content::WebContents> contents) {
  if (!window_browser_) {
    return nullptr;
  }
  std::unique_ptr<PageImpl> page(
      new PageImpl(window_browser_.get(), /*observer=*/nullptr));
  if (!page->Insert(std::move(contents))) {
    return nullptr;
  }
  return page;
}

void PageImpl::Bind(content::WebContents* contents) {
  set_inner(contents->GetDelegate());
  contents->SetDelegate(this);
  // As ArcCore, on every page: the renderer hands every top-level navigation to
  // the browser, so a link that keeps its address can open a new page and an
  // ⌥-clicked one reaches the app rather than being saved in the renderer.
  contents->GetMutableRendererPrefs()->browser_handles_all_top_level_requests =
      true;
  contents->SyncRendererPrefs();
  Observe(contents);
  DevToolsWindow::Embedder::SetForWebContents(contents, devtools_.get());
  favicon_observation_.Reset();
  if (auto* driver = favicon::ContentFaviconDriver::FromWebContents(contents)) {
    favicon_observation_.Observe(driver);
  }
  zoom_observation_.Reset();
  if (zoom::ZoomController* zoom = GetZoomController()) {
    zoom_observation_.Observe(zoom);
  }
  if (content::MediaSession* session = GetMediaSession()) {
    MediaSessionCreated(session);
  }
  // As ArcCore subscribes again where a page's WebContents is replaced.
  if (observing_thumbnails_) {
    SubscribeToThumbnail();
  }
  ObserveMainWidget();
}

void PageImpl::Unbind() {
  favicon_observation_.Reset();
  find_observation_.Reset();
  finding_ = false;
  zoom_observation_.Reset();
  media_session_receiver_.reset();
  media_position_.reset();
  thumbnail_subscription_.reset();
  StopObservingMainWidget();
  if (content::WebContents* contents = web_contents()) {
    contents->RemoveUserData(kPageMarkerKey);
    DevToolsWindow::Embedder::SetForWebContents(contents, nullptr);
    if (contents->GetDelegate() == this) {
      contents->SetDelegate(inner());
    }
  }
  Observe(nullptr);
  set_inner(nullptr);
}

void PageImpl::Rebind(content::WebContents* new_contents) {
  Unbind();
  if (observer_) {
    observer_->OnPageStatusTextChanged({});
  }
  new_contents->SetUserData(
      kPageMarkerKey, std::make_unique<PageMarker>(weak_factory_.GetWeakPtr()));
  Bind(new_contents);
  NotifyStateChanged();
}

void PageImpl::OnRemovedFromStrip(std::optional<SessionID> session_id) {
  Unbind();
  NotifyClosed(session_id);
}

void PageImpl::SetObserver(Page::Observer* observer) {
  observer_ = observer;
}

void* PageImpl::NativeView() const {
  if (!web_contents()) {
    return nullptr;
  }
  return (__bridge void*)web_contents()->GetNativeView().GetNativeNSView();
}

std::string PageImpl::VisibleURL() const {
  return web_contents() ? web_contents()->GetVisibleURL().spec()
                        : std::string();
}

std::string PageImpl::CommittedURL() const {
  return web_contents() ? web_contents()->GetLastCommittedURL().spec()
                        : std::string();
}

std::string PageImpl::Title() const {
  return web_contents() ? base::UTF16ToUTF8(web_contents()->GetTitle())
                        : std::string();
}

std::string PageImpl::DevToolsTargetID() const {
  return web_contents()
             ? content::DevToolsAgentHost::GetOrCreateFor(web_contents())
                   ->GetId()
             : std::string();
}

bool PageImpl::IsLoading() const {
  return web_contents() && web_contents()->IsLoading();
}

double PageImpl::LoadProgress() const {
  return load_progress_;
}

int32_t PageImpl::GetTabSessionID() const {
  return web_contents()
             ? sessions::SessionTabHelper::IdForTab(web_contents()).id()
             : SessionID::InvalidValue().id();
}

std::string PageImpl::GetProfileID() const {
  return web_contents()
             ? GetBrowserProfileIdentifier(Profile::FromBrowserContext(
                   web_contents()->GetBrowserContext()))
             : std::string();
}

bool PageImpl::CanGoBack() const {
  return web_contents() && web_contents()->GetController().CanGoBack();
}

bool PageImpl::CanGoForward() const {
  return web_contents() && web_contents()->GetController().CanGoForward();
}

void* PageImpl::Favicon() const {
  auto* driver =
      web_contents()
          ? favicon::ContentFaviconDriver::FromWebContents(web_contents())
          : nullptr;
  if (!driver || !driver->FaviconIsValid()) {
    return nullptr;
  }
  return (__bridge void*)driver->GetFavicon().ToNSImage();
}

std::optional<std::string> PageImpl::GetFullscreenOrigin() const {
  if (!window_browser_ || !web_contents()) {
    return std::nullopt;
  }
  auto* manager = ExclusiveAccessManager::From(window_browser_->browser());
  if (!manager) {
    return std::nullopt;
  }
  auto* controller = manager->fullscreen_controller();
  if (controller->GetFullscreenState(web_contents()).target_mode !=
      content::FullscreenMode::kContent) {
    return std::nullopt;
  }
  return controller->GetOriginForExclusiveAccessBubble().Serialize();
}

void PageImpl::ExitFullscreen() {
  if (web_contents() && web_contents()->IsFullscreen()) {
    web_contents()->ExitFullscreen(/*will_cause_resize=*/false);
  }
}

std::optional<Color> PageImpl::GetRootBackgroundColor() const {
  if (!root_background_color_) {
    return std::nullopt;
  }
  const SkColor4f& color = *root_background_color_;
  return Color{color.fR, color.fG, color.fB, color.fA};
}

bool PageImpl::IsReadyToDisplay() const {
  return ready_to_display_;
}

SecurityLevel PageImpl::GetSecurityLevel() const {
  if (!web_contents()) {
    return SecurityLevel::kNeutral;
  }
  switch (chrome_security_state::GetSecurityLevel(web_contents())) {
    case security_state::SECURE:
      return SecurityLevel::kSecure;
    case security_state::WARNING:
      return SecurityLevel::kWarning;
    case security_state::DANGEROUS:
      return SecurityLevel::kDangerous;
    default:
      return SecurityLevel::kNeutral;
  }
}

NavigationResult PageImpl::GetNavigationResult() const {
  return navigation_result_;
}

bool PageImpl::IsCameraOn() const {
  return web_contents() && MediaCaptureDevicesDispatcher::GetInstance()
                               ->GetMediaStreamCaptureIndicator()
                               ->IsCapturingVideo(web_contents());
}

bool PageImpl::IsMicrophoneOn() const {
  return web_contents() && MediaCaptureDevicesDispatcher::GetInstance()
                               ->GetMediaStreamCaptureIndicator()
                               ->IsCapturingAudio(web_contents());
}

bool PageImpl::IsRecording() const {
  return IsCameraOn() && IsMicrophoneOn();
}

bool PageImpl::IsAudible() const {
  return web_contents() && web_contents()->IsCurrentlyAudible();
}

bool PageImpl::IsMuted() const {
  return web_contents() && web_contents()->IsAudioMuted();
}

// As the user's own mute, which Chrome's sound setting leaves alone when the
// page changes.
void PageImpl::SetMuted(bool muted) {
  if (web_contents()) {
    SetTabAudioMuted(web_contents(), muted, TabMutedReason::kAudioIndicator,
                     std::string());
  }
}

bool PageImpl::HasFocus() const {
  return has_focus_;
}

std::string PageImpl::SelectedText() const {
  return base::UTF16ToUTF8(selected_text_);
}

content::MediaSession* PageImpl::GetMediaSession() const {
  return web_contents() ? content::MediaSession::GetIfExists(web_contents())
                        : nullptr;
}

std::optional<MediaSessionState> PageImpl::GetMediaSessionState() const {
  content::MediaSession* session = GetMediaSession();
  if (!session) {
    return std::nullopt;
  }
  media_session::mojom::MediaSessionInfoPtr info =
      session->GetMediaSessionInfoSync();
  MediaSessionState state;
  switch (info->state) {
    case media_session::mojom::MediaSessionInfo::SessionState::kActive:
      state.status = MediaSessionState::Status::kActive;
      break;
    case media_session::mojom::MediaSessionInfo::SessionState::kDucking:
      state.status = MediaSessionState::Status::kDucking;
      break;
    case media_session::mojom::MediaSessionInfo::SessionState::kSuspended:
      state.status = MediaSessionState::Status::kSuspended;
      break;
    case media_session::mojom::MediaSessionInfo::SessionState::kInactive:
      state.status = MediaSessionState::Status::kInactive;
      break;
  }
  // Chromium reports a kind per player; the richest stands for the session.
  // How ADK folds ArcCore's list into one is not known.
  if (info->audio_video_states) {
    for (media_session::mojom::MediaAudioVideoState kind :
         *info->audio_video_states) {
      MediaSessionState::ContentType type =
          MediaSessionState::ContentType::kUnknown;
      switch (kind) {
        case media_session::mojom::MediaAudioVideoState::kAudioOnly:
          type = MediaSessionState::ContentType::kAudioOnly;
          break;
        case media_session::mojom::MediaAudioVideoState::kVideoOnly:
          type = MediaSessionState::ContentType::kVideoOnly;
          break;
        case media_session::mojom::MediaAudioVideoState::kAudioVideo:
          type = MediaSessionState::ContentType::kAudioVideo;
          break;
        case media_session::mojom::MediaAudioVideoState::kDeprecatedUnknown:
          break;
      }
      state.content_type = std::max(state.content_type, type);
    }
  }
  std::vector<media_session::mojom::MediaSessionAction> actions =
      session->GetMediaSessionActionsSync();
  state.has_next_track = std::ranges::contains(
      actions, media_session::mojom::MediaSessionAction::kNextTrack);
  state.has_previous_track = std::ranges::contains(
      actions, media_session::mojom::MediaSessionAction::kPreviousTrack);
  state.muted = info->muted;
  state.volume = media_volume_;
  state.can_toggle_microphone = std::ranges::contains(
      actions, media_session::mojom::MediaSessionAction::kToggleMicrophone);
  state.can_toggle_camera = std::ranges::contains(
      actions, media_session::mojom::MediaSessionAction::kToggleCamera);
  state.microphone_on =
      info->microphone_state == media_session::mojom::MicrophoneState::kUnmuted;
  state.camera_on =
      info->camera_state == media_session::mojom::CameraState::kTurnedOn;
  return state;
}

std::optional<MediaPosition> PageImpl::GetMediaSessionPosition() const {
  if (!media_position_) {
    return std::nullopt;
  }
  return MediaPosition{
      .current_time = media_position_->GetPosition().InSecondsF(),
      .duration = media_position_->duration().InSecondsF(),
      .playback_rate = media_position_->playback_rate(),
      .end_of_media = media_position_->end_of_media()};
}

zoom::ZoomController* PageImpl::GetZoomController() const {
  return web_contents() ? zoom::ZoomController::FromWebContents(web_contents())
                        : nullptr;
}

float PageImpl::ZoomFactor() const {
  zoom::ZoomController* zoom = GetZoomController();
  return zoom ? blink::ZoomLevelToZoomFactor(zoom->GetZoomLevel()) : 1;
}

bool PageImpl::IsPageScaled() const {
  zoom::ZoomController* zoom = GetZoomController();
  return zoom && !zoom->PageScaleFactorIsOne();
}

void PageImpl::SetZoomFactor(float factor) {
  if (zoom::ZoomController* zoom = GetZoomController()) {
    zoom->SetZoomLevelByClient(blink::ZoomFactorToZoomLevel(factor), nullptr);
  }
}

void PageImpl::ResetZoomAndScaleFactors() {
  if (zoom::ZoomController* zoom = GetZoomController()) {
    zoom->SetZoomLevelByClient(0, nullptr);
    web_contents()->SetPageScale(1);
  }
}

void PageImpl::Load(const std::string& url) {
  GURL gurl(url);
  if (!web_contents() || !gurl.is_valid()) {
    return;
  }
  web_contents()->GetController().LoadURL(
      gurl, content::Referrer(),
      ui::PageTransitionFromInt(ui::PAGE_TRANSITION_TYPED |
                                ui::PAGE_TRANSITION_FROM_ADDRESS_BAR),
      std::string());
}

void PageImpl::GoBack() {
  if (CanGoBack()) {
    web_contents()->GetController().GoBack();
  }
}

void PageImpl::GoForward() {
  if (CanGoForward()) {
    web_contents()->GetController().GoForward();
  }
}

void PageImpl::Reload() {
  if (web_contents()) {
    web_contents()->GetController().Reload(content::ReloadType::NORMAL,
                                           /*check_for_repost=*/false);
  }
}

void PageImpl::ReloadBypassingCache() {
  if (web_contents()) {
    web_contents()->GetController().Reload(content::ReloadType::BYPASSING_CACHE,
                                           /*check_for_repost=*/false);
  }
}

// As ArcCore: the WebContents' own save, not chrome::SavePage, so a PDF
// viewer gets no save event first.
void PageImpl::SavePage() {
  if (web_contents()) {
    web_contents()->OnSavePage();
  }
}

// As ArcCore: its own checks, then the page itself printed with no selection,
// without chrome::Print's other ones.
void PageImpl::Print() {
  content::WebContents* contents = web_contents();
  if (!contents || contents->IsCrashed() || !window_browser_ ||
      !tabs::TabInterface::MaybeGetFromContents(contents)) {
    return;
  }
  printing::StartPrint(
      contents,
      Profile::FromBrowserContext(contents->GetBrowserContext())
          ->GetPrefs()
          ->GetBoolean(prefs::kPrintPreviewDisabled),
      /*has_selection=*/false);
}

void PageImpl::Stop() {
  if (web_contents()) {
    web_contents()->Stop();
  }
}

void PageImpl::LoadIfNecessary() {
  if (web_contents()) {
    web_contents()->GetController().LoadIfNecessary();
  }
}

void PageImpl::Activate() {
  if (!window_browser_ || !web_contents()) {
    return;
  }
  window_browser_->Activate(web_contents());
  // As Arc: a page restored from the last session loads when first shown.
  web_contents()->GetController().LoadIfNecessary();
  NSWindow* window = window_browser_->GetNativeWindow().GetNativeNSWindow();
  if (window.isKeyWindow) {
    web_contents()->Focus();
  }
}

void PageImpl::Find(const std::string& text, bool forward, bool find_match) {
  auto* helper =
      web_contents()
          ? find_in_page::FindTabHelper::FromWebContents(web_contents())
          : nullptr;
  if (!helper) {
    return;
  }
  if (!find_observation_.IsObservingSource(helper)) {
    find_observation_.Reset();
    find_observation_.Observe(helper);
  }
  if (text.empty()) {
    finding_ = false;
    helper->StopFinding(find_in_page::SelectionAction::kClear);
    if (observer_) {
      observer_->OnPageFindResult(0, -1);
    }
    return;
  }
  finding_ = true;
  helper->StartFinding(base::UTF8ToUTF16(text), forward,
                       /*case_sensitive=*/false, find_match);
}

void PageImpl::StopFinding() {
  finding_ = false;
  if (auto* helper =
          web_contents()
              ? find_in_page::FindTabHelper::FromWebContents(web_contents())
              : nullptr) {
    helper->StopFinding(find_in_page::SelectionAction::kKeep);
  }
}

std::unique_ptr<Page> PageImpl::Clone() {
  if (!web_contents()) {
    return nullptr;
  }
  std::unique_ptr<PageImpl> page = Wrap(web_contents()->Clone());
  if (page) {
    page->web_contents()->GetController().LoadIfNecessary();
  }
  return page;
}

void PageImpl::MoveToWindow(const std::string& window_id) {
  content::WebContents* contents = web_contents();
  if (!contents || !window_browser_) {
    return;
  }
  // A little window's Browser is made with the window, so one made here is a
  // standard window's.
  WindowBrowser* target = WindowBrowser::GetOrCreate(
      window_id, window_browser_->browser()->GetProfile(),
      BrowserType::kNormal);
  if (!target || target == window_browser_.get()) {
    return;
  }
  // The same tab moves, so its WebContents, history, tab helpers and session
  // ID stay. Leaving the strip clears its delegate; the new Browser's goes in
  // on insertion, and this page's goes in front of it again.
  std::unique_ptr<tabs::TabModel> tab = window_browser_->Detach(contents);
  if (!tab) {
    return;
  }
  set_inner(nullptr);
  window_browser_ = target->GetWeakPtr();
  target->InsertDetached(std::move(tab));
  Bind(contents);
}

void PageImpl::Snapshot(SnapshotCallback callback) {
  content::RenderWidgetHostView* view =
      web_contents() ? web_contents()->GetRenderWidgetHostView() : nullptr;
  if (!view || !view->IsSurfaceAvailableForCopy()) {
    callback(nullptr);
    return;
  }
  // The result can arrive on another sequence.
  view->CopyFromSurface(
      gfx::Rect(), gfx::Size(), base::Seconds(2),
      base::BindPostTaskToCurrentDefault(base::BindOnce(
          [](SnapshotCallback callback,
             const content::CopyFromSurfaceResult& result) {
            if (!result.has_value() || result->bitmap.drawsNothing()) {
              callback(nullptr);
              return;
            }
            NSImage* image = skia::SkBitmapToNSImage(result->bitmap);
            callback((__bridge void*)image);
          },
          std::move(callback))));
}

ThumbnailTabHelper* PageImpl::ThumbnailHelper() const {
  content::WebContents* contents = web_contents();
  tabs::TabInterface* tab =
      contents ? tabs::TabInterface::MaybeGetFromContents(contents) : nullptr;
  return tab ? ThumbnailTabHelper::From(tab) : nullptr;
}

void PageImpl::StartObservingThumbnails() {
  observing_thumbnails_ = true;
  SubscribeToThumbnail();
}

void PageImpl::StopObservingThumbnails() {
  observing_thumbnails_ = false;
  thumbnail_subscription_.reset();
}

// As ArcCore's generator with an observer: it holds a subscription to the tab's
// thumbnail, which is what makes Chrome capture one, and sends the stored
// thumbnail again.
void PageImpl::SubscribeToThumbnail() {
  ThumbnailTabHelper* helper = ThumbnailHelper();
  if (!helper) {
    return;
  }
  if (!thumbnail_subscription_) {
    thumbnail_subscription_ = helper->thumbnail()->Subscribe();
    thumbnail_subscription_->SetUncompressedImageCallback(base::BindRepeating(
        &PageImpl::OnThumbnail, weak_factory_.GetWeakPtr()));
  }
  helper->thumbnail()->RequestThumbnailImage();
}

void PageImpl::RequestThumbnail() {
  ThumbnailTabHelper* helper = ThumbnailHelper();
  if (!helper || !thumbnail_subscription_) {
    return;
  }
  // The copy Chrome makes of a tab that stops being active, as ArcCore's
  // request calls it: of the whole view since patch 0016.
  if (web_contents()->GetVisibility() == content::Visibility::VISIBLE) {
    helper->CaptureThumbnailOnTabBackgrounded();
  } else {
    helper->thumbnail()->RequestThumbnailImage();
  }
}

void PageImpl::OnThumbnail(gfx::ImageSkia image) {
  if (image.isNull() || !observer_) {
    return;
  }
  observer_->OnPageThumbnail((__bridge void*)gfx::Image(image).ToNSImage());
}

bool PageImpl::RequestPictureInPicture() {
  content::WebContents* contents = web_contents();
  if (!contents || contents->HasPictureInPictureVideo()) {
    return false;
  }
  // The action is listed when the page handles it or its one player can enter
  // picture-in-picture, which a disablepictureinpicture video can't.
  content::MediaSession* session = content::MediaSession::GetIfExists(contents);
  if (!session ||
      !std::ranges::contains(
          session->GetMediaSessionActionsSync(),
          media_session::mojom::MediaSessionAction::kEnterPictureInPicture)) {
    return false;
  }
  session->EnterPictureInPicture();
  return true;
}

bool PageImpl::RequestPictureInPictureForMutedVideo() {
  return web_contents() &&
         content::VideoPictureInPictureWindowController::EnterForMutedVideo(
             web_contents());
}

// As ArcCore: Chrome's close from the window's own controls, which tells the
// page's auto picture-in-picture helper the user closed it.
bool PageImpl::EndPictureInPicture(bool pause_video) {
  content::WebContents* contents = web_contents();
  PictureInPictureWindowManager* manager =
      PictureInPictureWindowManager::GetInstance();
  if (!contents || !contents->HasPictureInPictureVideo() ||
      manager->GetWebContents() != contents) {
    return false;
  }
  return manager->ExitPictureInPictureViaWindowUi(
      pause_video
          ? PictureInPictureWindowManager::UiBehavior::kCloseWindowAndPauseVideo
          : PictureInPictureWindowManager::UiBehavior::kCloseWindowOnly);
}

void PageImpl::PlayMediaSession() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->Resume(content::MediaSession::SuspendType::kUI);
  }
}

void PageImpl::PauseMediaSession() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->Suspend(content::MediaSession::SuspendType::kUI);
  }
}

void PageImpl::PlayNextMediaSessionTrack() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->NextTrack();
  }
}

void PageImpl::PlayPreviousMediaSessionTrack() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->PreviousTrack();
  }
}

void PageImpl::SetMediaSessionVolume(double volume) {
  if (content::MediaSession* session = GetMediaSession()) {
    session->SetVolume(volume);
  }
}

void PageImpl::SeekMediaSession(int64_t seconds) {
  if (content::MediaSession* session = GetMediaSession()) {
    session->SeekTo(base::Seconds(seconds));
  }
}

void PageImpl::ToggleMediaSessionMicrophone() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->ToggleMicrophone();
  }
}

void PageImpl::ToggleMediaSessionCamera() {
  if (content::MediaSession* session = GetMediaSession()) {
    session->ToggleCamera();
  }
}

void PageImpl::AskToLeave(std::function<void(bool leave)> callback) {
  content::WebContents* contents = web_contents();
  if (!contents || closing_ || leave_callback_) {
    callback(!contents);
    return;
  }
  leave_callback_ = std::move(callback);
  contents->DispatchBeforeUnload(/*auto_cancel=*/false);
}

void PageImpl::Close() {
  content::WebContents* contents = web_contents();
  if (!contents) {
    return;
  }
  closing_ = true;
  if (!window_browser_ || !window_browser_->Close(contents)) {
    Drop();
  }
}

void PageImpl::Drop() {
  if (leave_callback_) {
    std::exchange(leave_callback_, nullptr)(true);
  }
  content::WebContents* contents = web_contents();
  if (!contents) {
    return;
  }
  Unbind();
  if (window_browser_) {
    window_browser_->Remove(contents);
  }
  OpenPages().erase(this);
}

DevTools* PageImpl::GetDevTools() {
  return devtools_.get();
}

void PageImpl::RunDialog(const Dialog& dialog, DialogReply reply) {
  if (suppress_dialogs_ || !observer_) {
    // A silenced or unwatched page gets Chrome's answers: alerts and unloads
    // go on, questions are declined.
    const bool accepted = dialog.kind == Dialog::Kind::kAlert ||
                          dialog.kind == Dialog::Kind::kBeforeUnload;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(
                       [](DialogReply reply, bool accepted) {
                         reply(accepted, std::string(), false);
                       },
                       std::move(reply), accepted));
    return;
  }
  Dialog shown = dialog;
  shown.offers_suppression =
      dialog.kind != Dialog::Kind::kBeforeUnload && ++dialogs_shown_ >= 7;
  observer_->OnPageDialog(
      shown, [weak = weak_factory_.GetWeakPtr(), reply = std::move(reply)](
                 bool accepted, const std::string& text, bool suppress) {
        if (weak && suppress) {
          weak->suppress_dialogs_ = true;
        }
        reply(accepted, text, suppress);
      });
}

void PageImpl::DismissDialog(const Dialog& dialog) {
  if (observer_) {
    observer_->OnPageDialogDismissed(dialog);
  }
}

void PageImpl::RequestPermission(const PermissionRequest& request,
                                 PermissionReply reply) {
  if (!observer_) {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE,
        base::BindOnce(
            [](PermissionReply reply) { reply(PermissionResponse::kDismiss); },
            std::move(reply)));
    return;
  }
  observer_->OnPagePermissionRequest(request, std::move(reply));
}

void PageImpl::ClosePermissionRequest(const PermissionRequest& request) {
  if (observer_) {
    observer_->OnPagePermissionRequestClosed(request);
  }
}

void PageImpl::RequestExtension(const ExtensionRequest& request,
                                ExtensionReply reply) {
  if (observer_) {
    observer_->OnPageExtensionRequest(request, std::move(reply));
  }
}

void PageImpl::CloseExtensionRequest(const ExtensionRequest& request) {
  if (observer_) {
    observer_->OnPageExtensionRequestClosed(request);
  }
}

void PageImpl::RequestPasswordSave(const PasswordSaveRequest& request,
                                   PasswordSaveReply reply) {
  if (observer_) {
    observer_->OnPagePasswordSaveRequest(request, std::move(reply));
  }
}

void PageImpl::RequestCreditCardInfoSave(AutofillSaveReply reply) {
  if (observer_) {
    observer_->OnPageCreditCardInfoSaveRequest(std::move(reply));
  }
}

void PageImpl::RequestAddressEntrySave(AutofillSaveReply reply) {
  if (observer_) {
    observer_->OnPageAddressEntrySaveRequest(std::move(reply));
  }
}

void PageImpl::NotifyPictureInPicture(const PictureInPictureEvent& event,
                                      void* ns_view) {
  if (observer_) {
    observer_->OnPagePictureInPicture(event, ns_view);
  }
}

bool PageImpl::NotifyWebDialog(const WebDialog& dialog, void* ns_view) {
  if (!observer_) {
    return false;
  }
  observer_->OnPageWebDialog(dialog, ns_view);
  return true;
}

void PageImpl::NotifyWebDialogClosed(const WebDialog& dialog) {
  if (observer_) {
    observer_->OnPageWebDialogClosed(dialog);
  }
}

content::WebContents* PageImpl::OpenURLFromTab(
    content::WebContents* source,
    const content::OpenURLParams& params,
    base::OnceCallback<void(content::NavigationHandle&)> callback) {
  // As ArcCore: an address the browser refused the page goes nowhere.
  if (params.url.spec() == content::kBlockedURL) {
    return nullptr;
  }
  OpenDisposition disposition;
  if (params.disposition == WindowOpenDisposition::kCurrentTab) {
    // As ArcCore, which asks the app whatever made the request and whatever
    // the addresses are: the app holds the rules for which links leave a page.
    if (!observer_ || observer_->OnPageDecideNavigationPolicy(
                          params.url.spec()) != NavigationPolicy::kNewPage) {
      return ForwardingWebContentsDelegate::OpenURLFromTab(source, params,
                                                           std::move(callback));
    }
    disposition = OpenDisposition::kForegroundTab;
  } else if (params.disposition == WindowOpenDisposition::kOffTheRecord) {
    if (observer_) {
      observer_->OnPageOpenLinkInIncognitoWindow(params.url.spec());
    }
    return nullptr;
  } else if (params.disposition == WindowOpenDisposition::kLittleWindow) {
    if (observer_) {
      observer_->OnPageOpenLinkInLittleWindow(params.url.spec());
    }
    return nullptr;
  } else if (params.disposition == WindowOpenDisposition::kSaveToDisk &&
             params.is_renderer_initiated) {
    // As ArcCore: a link the page sends as a save, as Blink does an
    // ⌥-clicked one, opens as a background page, which the app may make a
    // split view.
    disposition = OpenDisposition::kBackgroundTab;
  } else if (!ToOpenDisposition(params.disposition, &disposition)) {
    return nullptr;
  }
  if (!observer_ || !window_browser_) {
    return nullptr;
  }
  Profile* profile = window_browser_->browser()->GetProfile();
  std::unique_ptr<PageImpl> opened =
      Wrap(content::WebContents::Create(content::WebContents::CreateParams(
          profile, tab_util::GetSiteInstanceForNewTab(profile, params.url))));
  if (!opened) {
    return nullptr;
  }
  content::WebContents* page = opened->web_contents();
  content::NavigationController::LoadURLParams load(params);
  // The request's frame is the source's; the new page loads in its own.
  load.frame_tree_node_id = content::FrameTreeNodeId();
  load.should_replace_current_entry = false;
  base::WeakPtr<content::NavigationHandle> navigation =
      page->GetController().LoadURLWithParams(load);
  if (navigation && callback) {
    std::move(callback).Run(*navigation);
  }
  observer_->OnPageOpenedPage(std::move(opened), params.url.spec(), disposition,
                              params.is_renderer_initiated);
  return page;
}

content::WebContents* PageImpl::AddNewContents(
    content::WebContents* source,
    std::unique_ptr<content::WebContents> new_contents,
    const GURL& target_url,
    WindowOpenDisposition disposition,
    const blink::mojom::WindowFeatures& window_features,
    bool user_gesture,
    bool* was_blocked) {
  // Window features are ignored, as Arc does.
  OpenDisposition open_disposition;
  if (!observer_ || !ToOpenDisposition(disposition, &open_disposition)) {
    return nullptr;
  }
  content::WebContents* page = new_contents.get();
  std::unique_ptr<PageImpl> opened = Wrap(std::move(new_contents));
  if (!opened) {
    return nullptr;
  }
  observer_->OnPageOpenedPage(
      std::move(opened),
      target_url.is_valid() ? target_url.spec() : std::string(),
      open_disposition, /*by_page=*/true);
  return page;
}

void PageImpl::ActivateContents(content::WebContents* contents) {
  if (observer_) {
    observer_->OnPageWantsActivation();
  }
}

void PageImpl::UpdateTargetURL(content::WebContents* source, const GURL& url) {
  if (observer_) {
    // As ArcCore: the width is the page view's, 400 with none.
    float width = 400;
    if (content::RenderWidgetHostView* view =
            source->GetRenderWidgetHostView()) {
      width = view->GetViewBounds().width();
    }
    observer_->OnPageStatusTextChanged(
        url.is_valid() ? base::UTF16ToUTF8(url_formatter::ElideUrl(
                             url, gfx::FontList(), width))
                       : std::string());
  }
  ForwardingWebContentsDelegate::UpdateTargetURL(source, url);
}

void PageImpl::OnVisibilityChanged(content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN && observer_) {
    observer_->OnPageStatusTextChanged({});
  }
}

void PageImpl::NavigationStateChanged(content::WebContents* source,
                                      content::InvalidateTypes changed_flags) {
  NotifyStateChanged();
  ForwardingWebContentsDelegate::NavigationStateChanged(source, changed_flags);
}

void PageImpl::LoadingStateChanged(content::WebContents* source,
                                   bool should_show_loading_ui) {
  if (!source->IsLoading()) {
    load_progress_ = 0;
  }
  NotifyStateChanged();
  ForwardingWebContentsDelegate::LoadingStateChanged(source,
                                                     should_show_loading_ui);
}

void PageImpl::CloseContents(content::WebContents* source) {
  ForwardingWebContentsDelegate::CloseContents(source);
}

bool PageImpl::CanEnterFullscreenModeForTab(
    content::RenderFrameHost* requesting_frame) {
  NSWindow* window =
      window_browser_ ? window_browser_->GetNativeWindow().GetNativeNSWindow()
                      : nil;
  return inner() && window &&
         web_contents()->GetNativeView().GetNativeNSView().window == window &&
         ForwardingWebContentsDelegate::CanEnterFullscreenModeForTab(
             requesting_frame);
}

void PageImpl::EnterFullscreenModeForTab(
    content::RenderFrameHost* requesting_frame,
    const blink::mojom::FullscreenOptions& options) {
  // Ody keeps the window on its current display so AppKit restores its Space on
  // exit.
  auto local_options = options.Clone();
  local_options->display_id = display::kInvalidDisplayId;
  ForwardingWebContentsDelegate::EnterFullscreenModeForTab(requesting_frame,
                                                           *local_options);
}

void PageImpl::DidToggleFullscreenModeForTab(bool entered_fullscreen,
                                             bool will_cause_resize) {
  NotifyStateChanged();
}

// Chrome would close the page once the handler lets it go; asking keeps it.
void PageImpl::BeforeUnloadFired(content::WebContents* tab,
                                 bool proceed,
                                 bool* proceed_to_fire_unload) {
  if (!leave_callback_) {
    ForwardingWebContentsDelegate::BeforeUnloadFired(tab, proceed,
                                                     proceed_to_fire_unload);
    return;
  }
  *proceed_to_fire_unload = false;
  std::exchange(leave_callback_, nullptr)(proceed);
}

void PageImpl::BeforeUnloadFired(bool proceed) {
  if (proceed || !closing_) {
    return;
  }
  closing_ = false;
  if (observer_) {
    observer_->OnPageCloseCancelled();
  }
}

// Unlike RenderFrameCreated, this comes after a crashed page's replacement
// frame becomes primary; Arc and Chrome's sad tab clear theirs here too.
void PageImpl::RenderViewReady() {
  if (observer_) {
    observer_->OnPageRendererReady();
  }
}

void PageImpl::PrimaryMainFrameRenderProcessGone(
    base::TerminationStatus status) {
  if (observer_) {
    observer_->OnPageRendererGone(ToRendererExit(status));
  }
}

// As ArcCore: an error page's own document loading doesn't count as loaded,
// and a navigation that never commits leaves the result cleared.
void PageImpl::DidStartNavigation(
    content::NavigationHandle* navigation_handle) {
  if (navigation_handle->IsInPrimaryMainFrame()) {
    navigation_result_ = NavigationResult::kNone;
    NotifyStateChanged();
  }
}

void PageImpl::DidFinishNavigation(
    content::NavigationHandle* navigation_handle) {
  if (navigation_handle->IsInPrimaryMainFrame() &&
      navigation_handle->HasCommitted()) {
    if (navigation_handle->IsSameDocument()) {
      navigation_result_ = NavigationResult::kLoaded;
    } else if (navigation_handle->IsErrorPage()) {
      navigation_result_ = NavigationResult::kFailed;
    }
  }
  NotifyStateChanged();
}

void PageImpl::DidFinishLoad(content::RenderFrameHost* render_frame_host,
                             const GURL& validated_url) {
  if (render_frame_host->IsInPrimaryMainFrame() &&
      !validated_url.SchemeIs(content::kChromeErrorScheme)) {
    navigation_result_ = NavigationResult::kLoaded;
    NotifyStateChanged();
  }
}

void PageImpl::DidFailLoad(content::RenderFrameHost* render_frame_host,
                           const GURL& validated_url,
                           int error_code) {
  if (render_frame_host->IsInPrimaryMainFrame() &&
      !validated_url.SchemeIs(content::kChromeErrorScheme)) {
    navigation_result_ = NavigationResult::kFailed;
    NotifyStateChanged();
  }
}

void PageImpl::LoadProgressChanged(double progress) {
  load_progress_ = progress;
  NotifyStateChanged();
}

void PageImpl::TitleWasSet(content::NavigationEntry* entry) {
  NotifyStateChanged();
}

void PageImpl::DidChangeVisibleSecurityState() {
  NotifyStateChanged();
}

void PageImpl::OnWebContentsFocused(
    content::RenderWidgetHost* render_widget_host) {
  if (render_widget_host !=
      web_contents()->GetPrimaryMainFrame()->GetRenderWidgetHost()) {
    return;
  }
  has_focus_ = true;
  NotifyStateChanged();
}

void PageImpl::OnWebContentsLostFocus(
    content::RenderWidgetHost* render_widget_host) {
  if (render_widget_host !=
      web_contents()->GetPrimaryMainFrame()->GetRenderWidgetHost()) {
    return;
  }
  has_focus_ = false;
  NotifyStateChanged();
}

void PageImpl::OnFaviconUpdated(favicon::FaviconDriver* favicon_driver,
                                NotificationIconType notification_icon_type,
                                const GURL& icon_url,
                                bool icon_url_changed,
                                const gfx::Image& image) {
  NotifyStateChanged();
}

void PageImpl::OnAudioStateChanged(bool audible) {
  NotifyStateChanged();
}

void PageImpl::DidUpdateAudioMutingState(bool muted) {
  NotifyStateChanged();
}

void PageImpl::MediaSessionCreated(content::MediaSession* media_session) {
  media_session_receiver_.reset();
  media_position_.reset();
  media_session->AddObserver(
      media_session_receiver_.BindNewPipeAndPassRemote());
}

void PageImpl::MediaVolumeChanged(const content::MediaPlayerId& id,
                                  double volume) {
  media_volume_ = volume;
  NotifyStateChanged();
}

void PageImpl::MediaSessionInfoChanged(
    media_session::mojom::MediaSessionInfoPtr info) {
  NotifyStateChanged();
}

void PageImpl::MediaSessionActionsChanged(
    const std::vector<media_session::mojom::MediaSessionAction>& actions) {
  NotifyStateChanged();
}

void PageImpl::MediaSessionPositionChanged(
    const std::optional<media_session::MediaPosition>& position) {
  media_position_ = position;
}

// Chromium sends a frame's selection to the browser only for input, so a
// script's selection isn't seen, as in Arc. ArcCore's rule: the selection when
// the frame could copy it, which a revealed password's is, else none.
void PageImpl::OnTextSelectionRangeChanged(
    content::RenderFrameHost* render_frame_host,
    const std::u16string& text,
    uint32_t offset,
    const gfx::Range& range,
    bool can_copy) {
  const uint32_t start = range.start() - offset;
  const bool within = can_copy && range.start() >= offset &&
                      start + range.length() <= text.length();
  selected_text_ = within ? text.substr(start, range.length()) : u"";
}

void PageImpl::OnFindResultAvailable(content::WebContents* contents) {
  if (!finding_ || !observer_) {
    return;
  }
  const find_in_page::FindNotificationDetails& result =
      find_in_page::FindTabHelper::FromWebContents(contents)->find_result();
  observer_->OnPageFindResult(result.number_of_matches(),
                              result.active_match_ordinal());
}

void PageImpl::OnFindTabHelperDestroyed(find_in_page::FindTabHelper* helper) {
  find_observation_.Reset();
}

void PageImpl::OnIsCapturingVideoChanged(content::WebContents* contents,
                                         bool is_capturing_video) {
  if (contents == web_contents()) {
    NotifyStateChanged();
  }
}

void PageImpl::OnIsCapturingAudioChanged(content::WebContents* contents,
                                         bool is_capturing_audio) {
  if (contents == web_contents()) {
    NotifyStateChanged();
  }
}

void PageImpl::OnZoomControllerDestroyed(
    zoom::ZoomController* zoom_controller) {
  zoom_observation_.Reset();
}

// Also when a pinch first scales the page or ends at 1, and after a
// navigation.
void PageImpl::OnZoomChanged(
    const zoom::ZoomController::ZoomChangedEventData& data) {
  NotifyStateChanged();
}

namespace {

NavigationDirection FromSwipe(history_swiper::NavigationDirection direction) {
  return direction == history_swiper::kForwards ? NavigationDirection::kForward
                                                : NavigationDirection::kBack;
}

}  // namespace

// static
void PageImpl::InstallFrameObservers() {
  content::RenderFrameMetadataProvider::SetObserverForEmbedder(
      &PageImpl::OnFrameMetadata);
  content::RenderWidgetHostView::SetFirstFrameObserverForEmbedder(
      &PageImpl::OnFirstFrame);
  history_swiper::SetExternalNavigationForEmbedder(
      {[](content::WebContents* web_contents,
          history_swiper::NavigationDirection direction) {
         return CanNavigateExternally(web_contents, FromSwipe(direction));
       },
       [](content::WebContents* web_contents,
          history_swiper::NavigationDirection direction) {
         WillNavigateExternally(web_contents, FromSwipe(direction));
       }});
}

// static
bool PageImpl::CanNavigateExternally(content::WebContents* web_contents,
                                     NavigationDirection direction) {
  PageImpl* page = FromWebContents(web_contents);
  return page && page->observer_ &&
         page->observer_->OnPageCanNavigateExternally(direction);
}

// static
void PageImpl::WillNavigateExternally(content::WebContents* web_contents,
                                      NavigationDirection direction) {
  PageImpl* page = FromWebContents(web_contents);
  if (page && page->observer_) {
    page->observer_->OnPageWillNavigateExternally(direction);
  }
}

// As ArcCore: the colour arrives with each new metadata, before the frame
// activates, and is kept until another differs. Only the primary main frame's
// counts, Ody's own guard: Arc takes every RenderViewHost's.
// static
void PageImpl::OnFrameMetadata(content::RenderWidgetHost* widget_host,
                               content::WebContents* web_contents,
                               const cc::RenderFrameMetadata& metadata) {
  PageImpl* page = FromWebContents(web_contents);
  if (!page ||
      widget_host !=
          web_contents->GetPrimaryMainFrame()->GetRenderWidgetHost() ||
      page->root_background_color_ == metadata.root_background_color) {
    return;
  }
  page->root_background_color_ = metadata.root_background_color;
  page->NotifyStateChanged();
}

// static
void PageImpl::OnFirstFrame(content::WebContents* web_contents) {
  PageImpl* page = FromWebContents(web_contents);
  if (!page || page->ready_to_display_) {
    return;
  }
  page->ready_to_display_ = true;
  page->NotifyStateChanged();
}

void PageImpl::RenderFrameHostChanged(content::RenderFrameHost* old_host,
                                      content::RenderFrameHost* new_host) {
  ObserveMainWidget();
}

// The acks of the primary main frame's widget are watched for the keys the
// page consumes. Chromium's own observer, Ody's choice: where ArcCore takes
// its report from isn't known, and Arc too hears nothing from a frame in
// another process, which has a widget of its own.
void PageImpl::ObserveMainWidget() {
  content::RenderWidgetHost* widget_host =
      web_contents()
          ? web_contents()->GetPrimaryMainFrame()->GetRenderWidgetHost()
          : nullptr;
  if (main_widget_observation_.GetSource() == widget_host) {
    return;
  }
  StopObservingMainWidget();
  if (widget_host) {
    widget_host->AddInputEventObserver(this);
    main_widget_observation_.Observe(widget_host);
  }
}

void PageImpl::StopObservingMainWidget() {
  if (main_widget_observation_.IsObserving()) {
    main_widget_observation_.GetSource()->RemoveInputEventObserver(this);
    main_widget_observation_.Reset();
  }
}

void PageImpl::RenderWidgetHostDestroyed(
    content::RenderWidgetHost* widget_host) {
  StopObservingMainWidget();
}

// As ArcCore's didConsumeKey for the event Arc acts on: a raw key down, with
// the NSEvent's key code and modifier flags.
void PageImpl::OnInputEventAck(const content::RenderWidgetHost& widget_host,
                               blink::mojom::InputEventResultSource source,
                               blink::mojom::InputEventResultState state,
                               const blink::WebInputEvent& event) {
  if (!observer_ || state != blink::mojom::InputEventResultState::kConsumed ||
      event.GetType() != blink::WebInputEvent::Type::kRawKeyDown) {
    return;
  }
  NSEventModifierFlags flags = 0;
  if (event.GetModifiers() & blink::WebInputEvent::kShiftKey) {
    flags |= NSEventModifierFlagShift;
  }
  if (event.GetModifiers() & blink::WebInputEvent::kControlKey) {
    flags |= NSEventModifierFlagControl;
  }
  if (event.GetModifiers() & blink::WebInputEvent::kAltKey) {
    flags |= NSEventModifierFlagOption;
  }
  if (event.GetModifiers() & blink::WebInputEvent::kMetaKey) {
    flags |= NSEventModifierFlagCommand;
  }
  observer_->OnPageConsumedKey(
      static_cast<const blink::WebKeyboardEvent&>(event).native_key_code,
      flags);
}

void PageImpl::WebContentsDestroyed() {
  StopObservingMainWidget();
  media_session_receiver_.reset();
  favicon_observation_.Reset();
  set_inner(nullptr);
  NotifyClosed(std::nullopt);
}

void PageImpl::NotifyStateChanged() {
  if (observer_) {
    observer_->OnPageStateChanged();
  }
}

void PageImpl::NotifyClosed(std::optional<SessionID> session_id) {
  if (!OpenPages().erase(this)) {
    return;
  }
  if (observer_) {
    observer_->OnPageClosed(session_id && session_id->is_valid()
                                ? std::optional(session_id->id())
                                : std::nullopt);
  }
}

}  // namespace ody
