#include "ody/browser/window_browser.h"

#import <AppKit/AppKit.h>

#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/auto_reset.h"
#include "base/check.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/logging.h"
#include "base/no_destructor.h"
#include "base/strings/sys_string_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/lifetime/browser_shutdown.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/tab_list/tab_removed_reason.h"
#include "chrome/browser/ui/browser_init_state.h"
#include "chrome/browser/ui/browser_window.h"
#include "chrome/browser/ui/browser_window/public/browser_window_interface.h"
#include "chrome/browser/ui/browser_window/public/create_browser_window.h"
#include "chrome/browser/ui/navigator/browser_navigator.h"
#include "chrome/browser/ui/navigator/browser_navigator_params.h"
#include "chrome/browser/ui/tabs/tab_enums.h"
#include "chrome/browser/ui/tabs/tab_model.h"
#include "chrome/browser/ui/tabs/tab_strip_model.h"
#include "chrome/browser/ui/window_metadata/window_metadata_controller.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "ody/browser/browser_impl.h"
#include "ody/browser/page_impl.h"
#include "ody/browser/session_restoration.h"
#include "ody/browser/ui/browser_window_impl.h"
#include "ody/browser/ui/extensions_container_impl.h"
#include "ui/base/window_open_disposition.h"

namespace ody {
namespace {

std::vector<WindowBrowser*>& AllWindowBrowsers() {
  static base::NoDestructor<std::vector<WindowBrowser*>> all;
  return *all;
}

NSMapTable<NSString*, NSWindow*>* AttachedWindows() {
  static NSMapTable<NSString*, NSWindow*>* windows =
      [NSMapTable strongToWeakObjectsMapTable];
  return windows;
}

std::vector<base::WeakPtr<WindowBrowser>> OpenWindowBrowsers(
    const std::string* window_id) {
  std::vector<base::WeakPtr<WindowBrowser>> result;
  for (WindowBrowser* window_browser : AllWindowBrowsers()) {
    if (!window_id || window_browser->window_id() == *window_id) {
      result.push_back(window_browser->GetWeakPtr());
    }
  }
  return result;
}

void AskPagesToLeave(std::vector<base::WeakPtr<PageImpl>> pages,
                     size_t index,
                     std::function<void(bool leave)> completion) {
  while (index < pages.size() && !pages[index]) {
    ++index;
  }
  if (index == pages.size()) {
    completion(true);
    return;
  }
  PageImpl* page = pages[index].get();
  page->AskToLeave([pages = std::move(pages), index,
                    completion = std::move(completion)](bool leave) mutable {
    if (!leave) {
      completion(false);
      return;
    }
    AskPagesToLeave(std::move(pages), index + 1, std::move(completion));
  });
}

// As UnloadController's kRunningUnload: the next page is closed once the last
// one is gone. Owns itself until the list ends.
class QuitUnloader : public content::WebContentsObserver {
 public:
  static void Start(std::vector<base::WeakPtr<content::WebContents>> pages) {
    (new QuitUnloader(std::move(pages)))->Next();
  }

 private:
  explicit QuitUnloader(std::vector<base::WeakPtr<content::WebContents>> pages)
      : pages_(std::move(pages)) {}

  void Next() {
    while (next_ < pages_.size()) {
      content::WebContents* contents = pages_[next_++].get();
      if (contents && contents->GetPrimaryMainFrame()->GetRenderViewHost()) {
        Observe(contents);
        contents->ClosePage();
        return;
      }
    }
    delete this;
  }

  void WebContentsDestroyed() override {
    Observe(nullptr);
    base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&QuitUnloader::Next, base::Unretained(this)));
  }

  std::vector<base::WeakPtr<content::WebContents>> pages_;
  size_t next_ = 0;
};

void RemoveAllTabs(base::WeakPtr<WindowBrowser> window_browser) {
  while (window_browser) {
    TabStripModel* model = window_browser->browser()->GetTabStripModel();
    if (model->empty()) {
      window_browser->CloseIfEmpty();
      return;
    }
    const int count = model->count();
    content::WebContents* contents = model->GetWebContentsAt(count - 1);
    if (PageImpl* page = PageImpl::FromWebContents(contents)) {
      page->Drop();
    }
    if (window_browser && model->count() == count) {
      model->DetachAndDeleteWebContentsAt(count - 1);
    }
  }
}

}  // namespace

// static
WindowBrowser* WindowBrowser::Find(const std::string& window_id,
                                   Profile* profile) {
  for (WindowBrowser* window_browser : AllWindowBrowsers()) {
    if (!window_browser->closing_ && window_browser->window_id_ == window_id &&
        window_browser->browser_->GetProfile() == profile) {
      return window_browser;
    }
  }
  return nullptr;
}

// static
WindowBrowser* WindowBrowser::GetOrCreate(const std::string& window_id,
                                          Profile* profile,
                                          BrowserType type) {
  if (WindowBrowser* window_browser = Find(window_id, profile)) {
    return window_browser;
  }
  if (GetBrowserWindowCreationStatusForProfile(*profile) !=
      BrowserWindowInterface::CreationStatus::kOk) {
    LOG(ERROR) << "ody: can't create a Browser for this profile now";
    return nullptr;
  }
  BrowserWindowCreateParams params(type == BrowserType::kPopup
                                       ? BrowserWindowInterface::TYPE_POPUP
                                       : BrowserWindowInterface::TYPE_NORMAL,
                                   *profile, /*from_user_gesture=*/false);
  // As ArcCore keeps an ArcBrowser's window identifier: Chrome saves the title
  // with the session, and a restored window finds its Browser by it.
  params.user_title = window_id;
  BrowserWindowInterface* browser = CreateBrowserWindow(std::move(params));
  BrowserWindowImpl* window = BrowserWindowImpl::FromBrowser(browser);
  CHECK(window) << "BrowserWindowImpl::InstallFactory() wasn't called";
  window->window_browser()->extensions_container_->ReportActions();
  return window->window_browser();
}

// static
void WindowBrowser::AttachWindow(const std::string& window_id,
                                 void* ns_window) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (NSNotificationName name in @[
           NSWindowDidEnterFullScreenNotification,
           NSWindowDidExitFullScreenNotification
         ]) {
      [NSNotificationCenter.defaultCenter
          addObserverForName:name
                      object:nil
                       queue:nil
                  usingBlock:^(NSNotification* note) {
                    // AppKit finishes its Space transition after delivering the
                    // notification.
                    dispatch_async(dispatch_get_main_queue(), ^{
                      for (auto& candidate : OpenWindowBrowsers(nullptr)) {
                        if (candidate &&
                            candidate->GetNativeWindow().GetNativeNSWindow() ==
                                note.object) {
                          BrowserWindowImpl::FromBrowser(candidate->browser())
                              ->WindowFullscreenDidChange();
                        }
                      }
                    });
                  }];
    }
  });
  NSString* key = base::SysUTF8ToNSString(window_id);
  if (![AttachedWindows() objectForKey:key]) {
    [AttachedWindows() setObject:(__bridge NSWindow*)ns_window forKey:key];
  }
}

// static
void WindowBrowser::CloseWindow(const std::string& window_id) {
  [AttachedWindows() removeObjectForKey:base::SysUTF8ToNSString(window_id)];
  for (base::WeakPtr<WindowBrowser>& window_browser :
       OpenWindowBrowsers(&window_id)) {
    RemoveAllTabs(window_browser);
  }
}

// static
void WindowBrowser::AskToLeave(const std::string& window_id,
                               std::function<void(bool leave)> completion) {
  std::vector<base::WeakPtr<PageImpl>> pages;
  for (base::WeakPtr<WindowBrowser>& window_browser :
       OpenWindowBrowsers(&window_id)) {
    TabStripModel* model = window_browser->browser()->GetTabStripModel();
    for (int index = 0; index < model->count(); ++index) {
      if (PageImpl* page =
              PageImpl::FromWebContents(model->GetWebContentsAt(index))) {
        pages.push_back(page->GetWeakPtr());
      }
    }
  }
  AskPagesToLeave(std::move(pages), 0, std::move(completion));
}

// static
void WindowBrowser::CloseAll() {
  for (base::WeakPtr<WindowBrowser>& window_browser :
       OpenWindowBrowsers(nullptr)) {
    RemoveAllTabs(window_browser);
  }
}

// static
void WindowBrowser::UnloadForQuit() {
  for (base::WeakPtr<WindowBrowser>& window_browser :
       OpenWindowBrowsers(nullptr)) {
    std::vector<base::WeakPtr<content::WebContents>> pages;
    TabStripModel* model = window_browser->browser()->GetTabStripModel();
    for (int index = 0; index < model->count(); ++index) {
      content::WebContents* contents = model->GetWebContentsAt(index);
      if (contents->NeedToFireBeforeUnloadOrUnloadEvents()) {
        pages.push_back(contents->GetWeakPtr());
      }
    }
    QuitUnloader::Start(std::move(pages));
  }
}

// static
void WindowBrowser::CloseUnclaimed() {
  for (base::WeakPtr<WindowBrowser>& window_browser :
       OpenWindowBrowsers(nullptr)) {
    // Only one Chrome's restore made is waiting for a window.
    if (window_browser && !window_browser->closing_ &&
        BrowserInitState::From(window_browser->browser_)
                ->create_params()
                .creation_source ==
            BrowserWindowCreateParams::CreationSource::kSessionRestore &&
        !window_browser->GetNativeWindow().GetNativeNSWindow()) {
      RemoveAllTabs(window_browser);
    }
  }
}

// static
PageImpl* WindowBrowser::ActivePage(gfx::NativeWindow window,
                                    Profile* profile) {
  NSWindow* ns_window = window ? window.GetNativeNSWindow() : NSApp.keyWindow;
  for (WindowBrowser* window_browser : AllWindowBrowsers()) {
    if (window_browser->closing_ ||
        window_browser->browser_->GetProfile() != profile ||
        window_browser->GetNativeWindow().GetNativeNSWindow() != ns_window) {
      continue;
    }
    content::WebContents* contents =
        window_browser->browser_->GetTabStripModel()->GetActiveWebContents();
    return contents ? PageImpl::FromWebContents(contents) : nullptr;
  }
  return nullptr;
}

WindowBrowser::WindowBrowser(BrowserWindowInterface* browser)
    : browser_(browser),
      extensions_container_(std::make_unique<ExtensionsContainerImpl>(this)),
      window_id_(WindowMetadataController::From(browser)->user_title()) {
  browser_->GetTabStripModel()->AddObserver(this);
  AllWindowBrowsers().push_back(this);
}

WindowBrowser::~WindowBrowser() {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&SessionRestoration::OnBrowserGone));
  extensions_container_.reset();
  std::erase(AllWindowBrowsers(), this);
  browser_->GetTabStripModel()->RemoveObserver(this);
}

gfx::NativeWindow WindowBrowser::GetNativeWindow() const {
  if (window_id_.empty()) {
    return gfx::NativeWindow();
  }
  return gfx::NativeWindow(
      [AttachedWindows() objectForKey:base::SysUTF8ToNSString(window_id_)]);
}

Browser::Observer* WindowBrowser::observer() const {
  return window_id_.empty()
             ? nullptr
             : FindBrowserObserver(window_id_, browser_->GetProfile());
}

void WindowBrowser::AdoptInserted(
    base::WeakPtr<content::WebContents> contents) {
  Browser::Observer* observer = this->observer();
  TabStripModel* model = browser_->GetTabStripModel();
  // The app's own pages were adopted as they went in.
  if (!contents || !observer || closing_ ||
      PageImpl::FromWebContents(contents.get()) ||
      model->GetIndexOfWebContents(contents.get()) == TabStripModel::kNoTab) {
    return;
  }
  observer->OnBrowserOpenedPage(
      PageImpl::AdoptInserted(this, contents.get()),
      model->GetActiveWebContents() == contents.get());
}

bool WindowBrowser::Insert(std::unique_ptr<content::WebContents> contents) {
  if (closing_) {
    return false;
  }
  NavigateParams params(browser_, std::move(contents));
  params.disposition = WindowOpenDisposition::kNewBackgroundTab;
  params.user_gesture = false;
  Navigate(&params);
  return params.navigated_or_inserted_contents != nullptr;
}

std::unique_ptr<tabs::TabModel> WindowBrowser::Detach(
    content::WebContents* contents) {
  TabStripModel* model = browser_->GetTabStripModel();
  const int index = model->GetIndexOfWebContents(contents);
  if (index == TabStripModel::kNoTab) {
    return nullptr;
  }
  return model->DetachTabAtForInsertion(index);
}

bool WindowBrowser::InsertDetached(std::unique_ptr<tabs::TabModel> tab) {
  if (closing_) {
    return false;
  }
  TabStripModel* model = browser_->GetTabStripModel();
  model->InsertDetachedTabAt(
      model->count(), std::move(tab),
      model->empty() ? AddTabTypes::ADD_ACTIVE : AddTabTypes::ADD_NONE);
  return true;
}

void WindowBrowser::Activate(content::WebContents* contents) {
  TabStripModel* model = browser_->GetTabStripModel();
  const int index = model->GetIndexOfWebContents(contents);
  if (index == TabStripModel::kNoTab || index == model->active_index()) {
    return;
  }
  base::AutoReset<bool> guard(&activating_, true);
  model->ActivateTabAt(index);
}

bool WindowBrowser::Close(content::WebContents* contents) {
  TabStripModel* model = browser_->GetTabStripModel();
  const int index = model->GetIndexOfWebContents(contents);
  if (index == TabStripModel::kNoTab) {
    return false;
  }
  model->CloseWebContentsAt(index,
                            TabCloseTypes::CLOSE_USER_GESTURE |
                                TabCloseTypes::CLOSE_CREATE_HISTORICAL_TAB);
  return true;
}

void WindowBrowser::Remove(content::WebContents* contents) {
  TabStripModel* model = browser_->GetTabStripModel();
  const int index = model->GetIndexOfWebContents(contents);
  if (index != TabStripModel::kNoTab) {
    model->DetachAndDeleteWebContentsAt(index);
  }
}

void WindowBrowser::OnWindowClosing() {
  closing_ = true;
}

bool WindowBrowser::StaysOpenEmpty() const {
  return !close_requested_ && browser_->GetTabStripModel()->empty() &&
         observer() && !browser_shutdown::IsTryingToQuit();
}

void WindowBrowser::CloseIfEmpty() {
  if (!closing_ && browser_->GetTabStripModel()->empty()) {
    close_requested_ = true;
    BrowserWindow::FromBrowser(browser_)->Close();
  }
}

std::vector<RestoredPage> WindowBrowser::AdoptParked(
    Browser::Observer* observer) {
  std::vector<RestoredPage> restored;
  TabStripModel* model = browser_->GetTabStripModel();
  for (base::WeakPtr<content::WebContents>& contents :
       std::exchange(parked_, {})) {
    // The app's own pages were adopted as they went in.
    if (!contents || closing_ || PageImpl::FromWebContents(contents.get()) ||
        model->GetIndexOfWebContents(contents.get()) == TabStripModel::kNoTab) {
      continue;
    }
    std::optional<int32_t> last_session_id =
        SessionRestoration::LastSessionID(contents.get());
    // Ody's own: ADK hands every parked tab over as restored.
    if (!last_session_id) {
      observer->OnBrowserOpenedPage(
          PageImpl::AdoptInserted(this, contents.get()),
          model->GetActiveWebContents() == contents.get());
      continue;
    }
    // Chrome restores a Browser's selected tab shown. Hidden until its view
    // joins a window, as the app's own pages.
    contents->WasHidden();
    restored.push_back(
        {*last_session_id, PageImpl::AdoptInserted(this, contents.get())});
  }
  return restored;
}

void WindowBrowser::OnTabStripModelChanged(
    TabStripModel* tab_strip_model,
    const TabStripModelChange& change,
    const TabStripSelectionChange& selection) {
  switch (change.type()) {
    case TabStripModelChange::kReplaced: {
      const TabStripModelChange::Replace* replace = change.GetReplace();
      if (PageImpl* page = PageImpl::FromWebContents(replace->old_contents)) {
        page->Rebind(replace->new_contents);
      }
      break;
    }
    case TabStripModelChange::kRemoved:
      for (const TabStripModelChange::RemovedTab& removed :
           change.GetRemove()->contents) {
        if (!TabRemoveReasonUtils::WillDeleteWebContents(
                removed.remove_reason)) {
          continue;
        }
        if (PageImpl* page = PageImpl::FromWebContents(removed.contents)) {
          page->OnRemovedFromStrip(removed.session_id);
        }
      }
      break;
    case TabStripModelChange::kInserted:
      // From a task: the app's own page is adopted right after it goes in.
      for (const TabStripModelChange::ContentsWithIndex& inserted :
           change.GetInsert()->contents) {
        // As ADK's restoration delegate: while a session restore is awaited
        // a new tab is parked, not reported, and never in incognito.
        if (SessionRestoration::IsWaiting() &&
            !browser_->GetProfile()->IsOffTheRecord()) {
          parked_.push_back(inserted.contents->GetWeakPtr());
          continue;
        }
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
            FROM_HERE, base::BindOnce(&WindowBrowser::AdoptInserted,
                                      weak_factory_.GetWeakPtr(),
                                      inserted.contents->GetWeakPtr()));
      }
      break;
    case TabStripModelChange::kSelectionOnly:
    case TabStripModelChange::kMoved:
      break;
  }
  if (selection.active_tab_changed()) {
    extensions_container_->ReportActions();
  }
}

}  // namespace ody
