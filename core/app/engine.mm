#include "ody/public/engine.h"

#import <AppKit/AppKit.h>
#import <objc/message.h>

#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <utility>
#include <variant>
#include <vector>

#include "base/barrier_closure.h"
#include "base/base_switches.h"
#include "base/command_line.h"
#include "base/feature_list.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/ref_counted.h"
#include "base/no_destructor.h"
#include "base/sampling_heap_profiler/poisson_allocation_sampler.h"
#include "base/strings/strcat.h"
#include "base/strings/string_number_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/time/time.h"
#include "chrome/app/chrome_main_delegate.h"
#include "chrome/app/chrome_main_mac.h"
#include "chrome/app/startup_timestamps.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/chrome_browser_application_mac.h"
#include "chrome/browser/chrome_browser_main_mac.h"
#include "chrome/browser/chrome_content_browser_client.h"
#include "chrome/browser/contextual_cueing/features.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/mac/code_sign_clone_manager.h"
#include "chrome/browser/prefs/session_startup_pref.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/profiles/profile_manager.h"
#include "chrome/browser/sessions/exit_type_service.h"
#include "chrome/browser/sessions/session_service.h"
#include "chrome/browser/ui/omnibox/omnibox_next_features.h"
#include "chrome/browser/ui/startup/startup_browser_creator.h"
#include "chrome/browser/ui/toasts/toast_features.h"
#include "chrome/browser/ui/ui_features.h"
#include "chrome/common/chrome_constants.h"
#include "chrome/common/chrome_features.h"
#include "chrome/common/chrome_switches.h"
#include "chrome/common/profiler/main_thread_stack_sampling_profiler.h"
#include "components/autofill/core/common/autofill_debug_features.h"
#include "components/contextual_tasks/public/features.h"
#include "components/keep_alive_registry/keep_alive_types.h"
#include "components/keep_alive_registry/scoped_keep_alive.h"
#include "components/lens/lens_features.h"
#include "components/network_time/network_time_tracker.h"
#include "components/omnibox/browser/autocomplete_provider.h"
#include "components/omnibox/common/omnibox_features.h"
#include "components/os_crypt/common/keychain_password_mac.h"
#include "components/page_content_annotations/core/page_content_annotations_features.h"
#include "components/page_info/core/features.h"
#include "components/prefs/pref_service.h"
#include "components/privacy_sandbox/privacy_sandbox_features.h"
#include "components/safe_browsing/core/common/features.h"
#include "components/security_interstitials/core/features.h"
#include "content/public/app/content_main.h"
#include "content/public/browser/browser_main_runner.h"
#include "content/public/browser/storage_partition.h"
#include "content/public/common/content_features.h"
#include "content/public/common/main_function_params.h"
#include "media/base/media_switches.h"
#include "ody/browser/ad_blocker_service.h"
#include "ody/browser/page_impl.h"
#include "ody/browser/profile_services.h"
#include "ody/browser/session_restoration.h"
#include "ody/browser/ui/browser_window_impl.h"
#include "ody/browser/ui/context_menu_impl.h"
#include "ody/browser/ui/extension_dialogs_impl.h"
#include "ody/browser/ui/javascript_dialog_impl.h"
#include "ody/browser/ui/permission_prompt_impl.h"
#include "ody/browser/ui/sad_tab_impl.h"
#include "ody/browser/ui/video_overlay_window_impl.h"
#include "ody/browser/window_browser.h"
#include "ody/public/ad_blocker.h"
#include "services/device/public/cpp/device_features.h"
#include "services/network/public/cpp/features.h"
#include "services/network/public/mojom/cookie_manager.mojom.h"
#include "ui/views/views_features.h"

// The app's NSApplication: Chrome's event handling without its AppController.
@interface ODYApplication : BrowserCrApplication
@end

@implementation ODYApplication

- (void)terminate:(id)sender {
  struct objc_super target = {self, [NSApplication class]};
  ((void (*)(struct objc_super*, SEL, id))objc_msgSendSuper)(&target, _cmd,
                                                             sender);
}

- (void)cancelTerminate:(id)sender {
}

@end

namespace ody {
namespace {

struct EngineState {
  ReadyCallback ready = nullptr;
  raw_ptr<void> ready_context = nullptr;
  bool running = false;
  std::unique_ptr<ScopedKeepAlive> keep_alive;
};

EngineState& State() {
  static base::NoDestructor<EngineState> state;
  return *state;
}

// Arc's switches are field-trial overrides, registered after the command line,
// so a feature the user names there keeps the user's choice.
bool NamedByUser(const base::CommandLine& command_line, std::string_view name) {
  std::string enabled =
      command_line.GetSwitchValueASCII(switches::kEnableFeatures);
  for (std::string_view entry :
       base::FeatureList::SplitFeatureListString(enabled)) {
    if (entry.starts_with('*')) {
      entry.remove_prefix(1);
    }
    std::string feature, study, group, params;
    if (base::FeatureList::ParseEnableFeatureString(entry, &feature, &study,
                                                    &group, &params) &&
        feature == name) {
      return true;
    }
  }
  std::string disabled =
      command_line.GetSwitchValueASCII(switches::kDisableFeatures);
  for (std::string_view entry :
       base::FeatureList::SplitFeatureListString(disabled)) {
    if (entry.starts_with('*')) {
      entry.remove_prefix(1);
    }
    if (entry.substr(0, entry.find('<')) == name) {
      return true;
    }
  }
  return false;
}

void DisableFeature(base::CommandLine& command_line,
                    const base::Feature& feature) {
  if (NamedByUser(command_line, feature.name)) {
    return;
  }
  std::string disabled =
      command_line.GetSwitchValueASCII(switches::kDisableFeatures);
  if (!disabled.empty()) {
    disabled += ",";
  }
  command_line.RemoveSwitch(switches::kDisableFeatures);
  command_line.AppendSwitchASCII(switches::kDisableFeatures,
                                 disabled + feature.name);
}

// `feature` is a name, with its params as --enable-features takes them.
void EnableFeature(base::CommandLine& command_line,
                   const std::string& feature) {
  if (NamedByUser(command_line, feature.substr(0, feature.find(':')))) {
    return;
  }
  std::string enabled =
      command_line.GetSwitchValueASCII(switches::kEnableFeatures);
  if (!enabled.empty()) {
    enabled += ",";
  }
  command_line.RemoveSwitch(switches::kEnableFeatures);
  command_line.AppendSwitchASCII(switches::kEnableFeatures, enabled + feature);
}

// Chrome's video picture-in-picture window is a views widget with its own
// controls. ArcCore replaces it too.
class ContentBrowserClient : public ChromeContentBrowserClient {
 public:
  void RenderProcessWillLaunch(content::RenderProcessHost* host) override {
    ChromeContentBrowserClient::RenderProcessWillLaunch(host);
    BindAdBlockRenderer(host);
  }

  std::vector<std::unique_ptr<blink::URLLoaderThrottle>>
  CreateURLLoaderThrottles(
      const network::ResourceRequest& request,
      content::BrowserContext* context,
      const base::RepeatingCallback<content::WebContents*()>& get_contents,
      content::NavigationUIData* navigation_data,
      content::FrameTreeNodeId frame_id,
      std::optional<int64_t> navigation_id) override {
    auto throttles = ChromeContentBrowserClient::CreateURLLoaderThrottles(
        request, context, get_contents, navigation_data, frame_id,
        navigation_id);
    throttles.push_back(
        std::make_unique<AdBlockThrottle>(BrowserAdBlockState(), true));
    return throttles;
  }

  std::unique_ptr<content::VideoOverlayWindow>
  CreateWindowForVideoPictureInPicture(
      content::VideoPictureInPictureWindowController* controller) override {
    return std::make_unique<VideoOverlayWindowImpl>(controller);
  }
};

class MainDelegate : public ChromeMainDelegate {
 public:
  using ChromeMainDelegate::ChromeMainDelegate;

 protected:
  // ChromeMainDelegate's, with the client's class changed.
  content::ContentBrowserClient* CreateContentBrowserClient() override {
    chrome_content_browser_client_ = std::make_unique<ContentBrowserClient>();
    chrome_content_browser_client_->SetSamplingProfiler(
        std::move(sampling_profiler_));
    return chrome_content_browser_client_.get();
  }

  std::variant<int, content::MainFunctionParams> RunProcess(
      const std::string& process_type,
      content::MainFunctionParams main_function_params) override {
    if (!process_type.empty()) {
      return ChromeMainDelegate::RunProcess(process_type,
                                            std::move(main_function_params));
    }
    State().keep_alive = std::make_unique<ScopedKeepAlive>(
        KeepAliveOrigin::APP_CONTROLLER, KeepAliveRestartOption::DISABLED);
    std::unique_ptr<content::BrowserMainRunner> runner =
        content::BrowserMainRunner::Create();
    int exit_code = runner->Initialize(std::move(main_function_params));
    if (exit_code >= 0) {
      State().keep_alive.reset();
      return exit_code;
    }
    // After Chrome's PreProfileInit installed its Cocoa factory.
    InstallJavaScriptDialogFactories();
    State().running = true;
    if (State().ready) {
      State().ready(State().ready_context.get());
    }
    exit_code = runner->Run();
    State().running = false;
    ShutdownAdBlocker();
    PageImpl::CloseAll();
    WindowBrowser::CloseAll();
    UnloadBrowserProfiles();
    runner->Shutdown();
    return exit_code;
  }
};

}  // namespace

int RunEngine(int argc, const char** argv, ReadyCallback ready, void* context) {
  State().ready = ready;
  State().ready_context = context;
  StartupTimestamps timestamps{.exe_entry_point_ticks = base::TimeTicks::Now()};

  base::CommandLine::Init(argc, argv);
  base::CommandLine& command_line = *base::CommandLine::ForCurrentProcess();
  // Startup loads only Chrome's initial profile; the app's profiles load on
  // demand (profile_services).
  if (!command_line.HasSwitch(switches::kProfileDirectory)) {
    command_line.AppendSwitchASCII(switches::kProfileDirectory,
                                   chrome::kInitialProfile);
  }
  // As Arc's is "Arc Safe Storage", account "Arc".
  KeychainPassword::GetServiceName() = "Ody Safe Storage";
  KeychainPassword::GetAccountName() = "Ody";

  // ArcCore's compiled overrides on 159 (arc-startup-features.md), without its
  // blink study; its omnibox one is below. Arc adds the occluded-window auto
  // picture-in-picture one unless its remote config names it. With the
  // keychain one on, a user-data directory that isn't Chrome's default loses
  // the key its cookies and passwords were stored with.
  for (const base::Feature* feature : {
           &autofill::features::debug::kAutofillServerCommunication,
           &code_sign_clone_manager::kMacAppCodeSignClone,
           &code_sign_clone_manager::kMacAppCodeSignCloneRenameAsBundle,
           &features::kFedCm,
           &features::kServiceWorkerAutoPreload,
           &contextual_cueing::kContextualCueingV2,
           &contextual_tasks::kContextualTasks,
           &features::kGlic,
           &features::kHttpsFirstBalancedModeAutoEnable,
           &features::kIndigo,
           &features::kKeychainKeyProviderUserDataDirProtection,
           &lens::features::kLensOverlay,
           &media::kLiveCaption,
           &media::kPreloadMediaEngagementData,
           &network::features::kBrowsingTopics,
           &network_time::kNetworkTimeServiceQuerying,
           &page_content_annotations::features::kPageContentCache,
           &page_info::kMerchantTrust,
           &page_info::kPageInfoAboutThisSite,
           &page_info::kPageInfoAboutThisSiteMoreLangs,
           &privacy_sandbox::kEnforcePrivacySandboxAttestations,
           &safe_browsing::kTailoredSecurityIntegration,
           &views::features::kMacActivateWidgetOnFocusRequest,
       }) {
    DisableFeature(command_line, *feature);
  }
  for (const base::Feature* feature : {
           &features::kLocationProviderManager,
           &page_content_annotations::features::kAnnotatedPageContentExtraction,
           &media::kAutoPictureInPictureOnWindowOccluded,
       }) {
    EnableFeature(command_line, feature->name);
  }

  // Chrome UI that CHECKs without a BrowserView.
  DisableFeature(command_line,
                 security_interstitials::features::kHttpsFirstDialogUi);
  for (const base::Feature* toast :
       {&toast_features::kLinkCopiedToast, &toast_features::kImageCopiedToast,
        &toast_features::kVideoFrameCopiedToast,
        &toast_features::kLinkToHighlightCopiedToast,
        &toast_features::kReadingListToast, &toast_features::kTranslateToast}) {
    DisableFeature(command_line, *toast);
  }
  DisableFeature(command_line, lens::features::kLensStandalone);
  // Chromium's testing field trials turn this on. Its background mode holds a
  // keep-alive that only Chrome's own quit path lets go, so Ody never exits.
  DisableFeature(command_line, omnibox::kOmniboxEverywhere);
  // ArcCore's Chromium has the history quick provider offer 10 matches where
  // upstream has every provider offer 3, which is where the command bar's ten
  // history rows come from. This param does the same without a patch.
  EnableFeature(command_line,
                base::StrCat({omnibox::kMlUrlScoring.name,
                              ":MlUrlScoringMaxMatchesByProvider/",
                              base::NumberToString(static_cast<int>(
                                  AutocompleteProvider::Type::kHistoryQuick)),
                              "%3A10"}));

  // Chrome gives a tab its thumbnail helper only with this, which is off on
  // macOS. A page's thumbnails come from that helper, as ArcCore's do.
  EnableFeature(command_line, features::kTabHoverCardImages.name);

  ChromeBrowserMainPartsMac::DisableAppControllerForEmbedder();
  // The app's switch decides about the last session. As ArcCore's, a profile
  // defaults to continuing it, which keeps its session storage for the
  // restore.
  SessionService::SetLastSessionRestoreForEmbedder(false);
  SessionStartupPref::SetDefaultStartupTypeToLastForEmbedder();
  SessionRestoration::Install();
  StartupBrowserCreator::SetLoadProfileWithoutWindowForEmbedder();
  BrowserWindowImpl::InstallFactory();
  PermissionPromptImpl::InstallFactory();
  SadTabImpl::InstallFactory();
  PageImpl::InstallFrameObservers();
  InstallContextMenuEditor();
  InstallExtensionDialogs();

  [ODYApplication sharedApplication];
  SetUpBundleOverrides();
  base::PoissonAllocationSampler::Init();

  MainDelegate delegate(timestamps);
  content::ContentMainParams params(&delegate);
  params.argc = argc;
  params.argv = argv;
  return content::ContentMain(std::move(params));
}

void CreatePage(
    const std::string& window_id,
    const std::string& profile_id,
    BrowserContextType type,
    std::optional<int32_t> restorable_session_id,
    Page::Observer* observer,
    std::function<void(std::unique_ptr<Page> page, bool restored)> completion) {
  if (!State().running) {
    completion(nullptr, false);
    return;
  }
  LoadBrowserContext(
      profile_id, type,
      base::BindOnce(
          [](std::string window_id,
             std::optional<int32_t> restorable_session_id,
             Page::Observer* observer,
             std::function<void(std::unique_ptr<Page>, bool)> completion,
             Profile* profile) {
            if (!State().running || !profile) {
              completion(nullptr, false);
              return;
            }
            // The app makes a little window's Browser before its pages, as
            // ADK does, so one made here is a standard window's.
            WindowBrowser* browser = WindowBrowser::GetOrCreate(
                window_id, profile, BrowserType::kNormal);
            if (!browser) {
              completion(nullptr, false);
              return;
            }
            if (restorable_session_id) {
              if (std::unique_ptr<PageImpl> page = PageImpl::Restore(
                      browser, *restorable_session_id, observer)) {
                completion(std::move(page), true);
                return;
              }
            }
            completion(PageImpl::Create(browser, observer), false);
          },
          window_id, restorable_session_id, base::Unretained(observer),
          std::move(completion)));
}

void AttachWindow(const std::string& window_id, void* ns_window) {
  WindowBrowser::AttachWindow(window_id, ns_window);
}

void CloseWindow(const std::string& window_id) {
  WindowBrowser::CloseWindow(window_id);
}

void AskToLeaveWindow(const std::string& window_id,
                      std::function<void(bool leave)> completion) {
  WindowBrowser::AskToLeave(window_id, std::move(completion));
}

void SetRestoresLastSession(bool restores) {
  SessionService::SetLastSessionRestoreForEmbedder(restores);
}

void FinishedRestoringWindows() {
  SessionRestoration::FinishedRestoringWindows();
}

void SaveSessionsForQuit() {
  ProfileManager::ShutdownSessionServices();
}

void ShutDownForQuit(std::function<void()> completion) {
  browser_shutdown::SetTryingToQuit(true);
  WindowBrowser::UnloadForQuit();
  auto pending =
      base::MakeRefCounted<base::RefCountedData<std::function<void()>>>(
          std::move(completion));
  base::RepeatingClosure finish = base::BindRepeating(
      [](scoped_refptr<base::RefCountedData<std::function<void()>>> pending) {
        if (std::function<void()> completion =
                std::exchange(pending->data, nullptr)) {
          completion();
        }
      },
      pending);
  std::vector<Profile*> profiles =
      g_browser_process->profile_manager()->GetLoadedProfiles();
  // As ArcCore's flush: each loaded profile's cookies and prefs, then Local
  // State.
  base::RepeatingClosure flushed =
      base::BarrierClosure(2 * profiles.size() + 1, finish);
  for (Profile* profile : profiles) {
    // As ArcCore, for every loaded profile: without it the next launch reads
    // as one after a crash.
    if (ExitTypeService* exit_type =
            ExitTypeService::GetInstanceForProfile(profile)) {
      exit_type->SetCurrentSessionExitType(ExitType::kClean);
    }
    profile->GetDefaultStoragePartition()
        ->GetCookieManagerForBrowserProcess()
        ->FlushCookieStore(flushed);
    profile->GetPrefs()->CommitPendingWrite(flushed);
  }
  g_browser_process->local_state()->CommitPendingWrite(flushed);
  // As ArcCore's watchdog.
  base::SequencedTaskRunner::GetCurrentDefault()->PostDelayedTask(
      FROM_HERE, finish, base::Seconds(10));
}

}  // namespace ody
