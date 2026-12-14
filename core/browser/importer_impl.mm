// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#import <AppKit/AppKit.h>

#include <functional>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/apple/foundation_util.h"
#include "base/base_paths.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/path_service.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/bind_post_task.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/values.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/importer/external_process_importer_host.h"
#include "chrome/browser/importer/importer_progress_observer.h"
#include "chrome/browser/importer/profile_writer.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/webdata_services/web_data_service_factory.h"
#include "chrome/common/importer/firefox_importer_utils.h"
#include "components/autofill/core/browser/webdata/autofill_webdata_service.h"
#include "components/bookmarks/browser/base_bookmark_model_observer.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/bookmarks/browser/bookmark_node.h"
#include "components/history/core/browser/history_service.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/user_data_importer/common/imported_bookmark_entry.h"
#include "components/user_data_importer/common/importer_data_types.h"
#include "components/user_data_importer/common/importer_type.h"
#include "ody/browser/profile_services.h"
#include "ody/public/importer.h"

namespace ody {
namespace {

// ArcCore's text for the dialog its host raises when Firefox holds a source
// profile's lock.
constexpr char kFirefoxLocked[] =
    "To finish importing, close all Firefox windows.";

// ArcCore's catalogue rows for the sources Ody reads, in its order: its source
// id, importer type, the app's bundle id and, for a Chromium-family browser,
// its data folder in Application Support. Safari and Firefox keep their
// profiles their own way.
struct Source {
  int id;
  user_data_importer::ImporterType type;
  const char* bundle_id;
  const char* folder;
};
constexpr Source kSources[] = {
    {0, user_data_importer::TYPE_CHROME, "com.google.Chrome", "Google/Chrome"},
    {2, user_data_importer::TYPE_BRAVE, "com.brave.Browser",
     "BraveSoftware/Brave-Browser"},
    {3, user_data_importer::TYPE_EDGE_CHROMIUM, "com.microsoft.edgemac",
     "Microsoft Edge"},
    {8, user_data_importer::TYPE_SAFARI, "com.apple.Safari", nullptr},
    {9, user_data_importer::TYPE_FIREFOX, "org.mozilla.firefox", nullptr},
    {10, user_data_importer::TYPE_DIA, "company.thebrowser.dia",
     "Dia/User Data"},
};

std::vector<ImportSource> AvailableSources() {
  std::vector<ImportSource> sources;
  for (const Source& source : kSources) {
    NSURL* app = [NSWorkspace.sharedWorkspace
        URLForApplicationWithBundleIdentifier:@(source.bundle_id)];
    if (app) {
      sources.push_back(
          {source.id, source.type, base::SysNSStringToUTF8(app.path)});
    }
  }
  return sources;
}

// As ArcCore's Safari detection: one profile, the user's Library, with the
// items whose file is there. The files are looked for and not read, so Safari
// is offered before the app has Full Disk Access.
std::vector<ImportSourceProfile> SafariProfiles() {
  const base::FilePath library = base::apple::GetUserLibraryPath();
  const base::FilePath safari = library.Append("Safari");
  ImportSourceProfile profile;
  profile.name = "Safari";
  profile.type = user_data_importer::TYPE_SAFARI;
  profile.source_path = library.value();
  if (base::PathExists(safari.Append("Bookmarks.plist"))) {
    profile.supported_categories |= kImportBookmarks;
  }
  if (base::PathExists(safari.Append("History.db"))) {
    profile.supported_categories |=
        kImportRecentHistory | kImportNotRecentHistory;
  }
  if (!profile.supported_categories) {
    return {};
  }
  return {profile};
}

// As Chromium's DetectFirefoxProfiles, which ArcCore keeps: the profiles in
// profiles.ini that Firefox 48 or later last ran, under its names for them.
// The items are ArcCore's, here those whose file is there.
std::vector<ImportSourceProfile> FirefoxProfiles() {
  std::vector<ImportSourceProfile> profiles;
  for (const FirefoxDetail& detail : GetFirefoxDetails(std::string())) {
    int version = 0;
    base::FilePath app_path;
    if (detail.path.empty()) {
      continue;
    }
    GetFirefoxVersionAndPathFromProfile(detail.path, &version, &app_path);
    if (version < 48) {
      continue;
    }
    ImportSourceProfile profile;
    if (base::PathExists(detail.path.AppendASCII("places.sqlite"))) {
      profile.supported_categories |=
          kImportRecentHistory | kImportNotRecentHistory | kImportBookmarks;
    }
    if (base::PathExists(detail.path.AppendASCII("formhistory.sqlite"))) {
      profile.supported_categories |= kImportAutofillFormData;
    }
    if (!profile.supported_categories) {
      continue;
    }
    profile.name = base::UTF16ToUTF8(detail.name);
    profile.type = user_data_importer::TYPE_FIREFOX;
    profile.source_path = detail.path.value();
    profiles.push_back(std::move(profile));
  }
  return profiles;
}

// The app folder Chromium's DetectFirefoxProfiles hands the importer, which
// looks there for the default bookmarks to pass over.
base::FilePath FirefoxAppPath(const base::FilePath& profile) {
  int version = 0;
  base::FilePath app_path;
  GetFirefoxVersionAndPathFromProfile(profile, &version, &app_path);
  return app_path;
}

std::vector<ImportSourceProfile> ChromiumProfiles(const Source& source) {
  std::vector<ImportSourceProfile> profiles;
  base::FilePath data;
  std::string contents;
  if (!base::PathService::Get(base::DIR_APP_DATA, &data) ||
      !base::ReadFileToString(
          data.Append(source.folder).AppendASCII("Local State"), &contents)) {
    return profiles;
  }
  data = data.Append(source.folder);
  std::optional<base::DictValue> state =
      base::JSONReader::ReadDict(contents, base::JSON_PARSE_RFC);
  const base::DictValue* cache =
      state ? state->FindDictByDottedPath("profile.info_cache") : nullptr;
  if (!cache) {
    return profiles;
  }
  for (const auto [folder, value] : *cache) {
    const base::DictValue* info = value.GetIfDict();
    const std::string* name = info ? info->FindString("name") : nullptr;
    // The key names a folder beside Local State and nothing else.
    if (!name || folder.empty() || folder == "." || folder == ".." ||
        folder.find('/') != std::string::npos) {
      continue;
    }
    ImportSourceProfile profile;
    const base::FilePath path = data.Append(folder);
    if (base::PathExists(path.AppendASCII("History"))) {
      profile.supported_categories |=
          kImportRecentHistory | kImportNotRecentHistory;
    }
    if (base::PathExists(path.AppendASCII("Bookmarks"))) {
      profile.supported_categories |= kImportBookmarks;
    }
    if (!profile.supported_categories) {
      continue;
    }
    profile.name = *name;
    if (const std::string* user = info->FindString("user_name")) {
      profile.profile_name = *user;
    }
    profile.type = source.type;
    profile.source_path = path.value();
    profiles.push_back(std::move(profile));
  }
  return profiles;
}

std::vector<ImportSourceProfile> SourceProfiles(int source_id) {
  const Source* source = std::ranges::find(kSources, source_id, &Source::id);
  if (source == std::end(kSources)) {
    return {};
  }
  switch (source->type) {
    case user_data_importer::TYPE_SAFARI:
      return SafariProfiles();
    case user_data_importer::TYPE_FIREFOX:
      return FirefoxProfiles();
    default:
      return ChromiumProfiles(*source);
  }
}

// Runs `done` with the profile's bookmark model once it has loaded, and owns
// itself until then.
class LoadedBookmarks : public bookmarks::BaseBookmarkModelObserver {
 public:
  static void Run(Profile* profile,
                  base::OnceCallback<void(bookmarks::BookmarkModel*)> done) {
    bookmarks::BookmarkModel* model =
        profile ? BookmarkModelFactory::GetForBrowserContext(profile) : nullptr;
    if (!model || model->loaded()) {
      std::move(done).Run(model);
    } else {
      new LoadedBookmarks(model, std::move(done));
    }
  }

  void BookmarkModelChanged() override {}

  void BookmarkModelLoaded(bool ids_reassigned) override {
    std::move(done_).Run(model_);
    delete this;
  }

  void BookmarkModelBeingDeleted() override {
    std::move(done_).Run(nullptr);
    delete this;
  }

 private:
  LoadedBookmarks(bookmarks::BookmarkModel* model,
                  base::OnceCallback<void(bookmarks::BookmarkModel*)> done)
      : model_(model), done_(std::move(done)) {
    model_->AddObserver(this);
  }

  ~LoadedBookmarks() override { model_->RemoveObserver(this); }

  const raw_ptr<bookmarks::BookmarkModel> model_;
  base::OnceCallback<void(bookmarks::BookmarkModel*)> done_;
};

// ArcCore's bookmark writer as the Arc app runs it, with its
// kAlwaysImportToBookmarkBarSubfolder on: every bookmark goes under one new
// folder in the bookmarks bar, inside the folders its source had it in.
// Chromium's own puts the bar's bookmarks straight on an empty bar.
class BookmarkFolderWriter : public ProfileWriter {
 public:
  explicit BookmarkFolderWriter(Profile* profile)
      : ProfileWriter(profile), profile_(profile) {}

  void AddBookmarks(
      const std::vector<user_data_importer::ImportedBookmarkEntry>& bookmarks,
      const std::u16string& top_level_folder_name) override {
    bookmarks::BookmarkModel* model =
        BookmarkModelFactory::GetForBrowserContext(profile_);
    if (bookmarks.empty() || !model->loaded()) {
      return;
    }
    auto folder_named = [](const bookmarks::BookmarkNode* parent,
                           const std::u16string& title) {
      const auto it =
          std::ranges::find_if(parent->children(), [&title](const auto& node) {
            return node->is_folder() && node->GetTitle() == title;
          });
      return it == parent->children().end() ? nullptr : it->get();
    };
    const bookmarks::BookmarkNode* bar = model->bookmark_bar_node();
    std::u16string name = top_level_folder_name;
    for (int i = 1; folder_named(bar, name); ++i) {
      name = top_level_folder_name + u" (" + base::NumberToString16(i) + u")";
    }
    model->BeginExtensiveChanges();
    const bookmarks::BookmarkNode* folder =
        model->AddFolder(bar, bar->children().size(), name);
    for (const auto& bookmark : bookmarks) {
      if (!bookmark.is_folder && !bookmark.url.is_valid()) {
        continue;
      }
      const bookmarks::BookmarkNode* parent = folder;
      for (const std::u16string& title : bookmark.path) {
        const bookmarks::BookmarkNode* existing = folder_named(parent, title);
        parent = existing ? existing
                          : model->AddFolder(parent, parent->children().size(),
                                             title);
      }
      if (bookmark.is_folder) {
        model->AddFolder(parent, parent->children().size(), bookmark.title);
      } else {
        model->AddURL(parent, parent->children().size(), bookmark.title,
                      bookmark.url, nullptr, bookmark.creation_time);
      }
    }
    model->EndExtensiveChanges();
  }

 private:
  ~BookmarkFolderWriter() override = default;

  const raw_ptr<Profile> profile_;
};

BookmarkTreeNode ToTreeNode(const bookmarks::BookmarkNode& node) {
  BookmarkTreeNode result;
  result.title = base::UTF16ToUTF8(node.GetTitle());
  result.is_folder = node.is_folder();
  if (node.is_url()) {
    result.url = node.url().spec();
  }
  for (const auto& child : node.children()) {
    result.children.push_back(ToTreeNode(*child));
  }
  return result;
}

// Owns itself from Start until the host, which deletes itself too, reports
// the end. That can be inside Start.
class Import : public importer::ImporterProgressObserver {
 public:
  Import(Profile* profile, int categories, ImportDelegate delegate)
      : history_(HistoryServiceFactory::GetForProfile(
            profile,
            ServiceAccessType::EXPLICIT_ACCESS)),
        web_data_(WebDataServiceFactory::GetAutofillWebDataForProfile(
            profile,
            ServiceAccessType::EXPLICIT_ACCESS)),
        remaining_(categories),
        delegate_(std::move(delegate)) {}

  void Start(const user_data_importer::SourceProfile& source,
             Profile* profile) {
    auto* host = new ExternalProcessImporterHost;
    host->set_headless();
    host->set_observer(this);
    host->StartImportSettings(source, profile, remaining_,
                              new BookmarkFolderWriter(profile));
  }

  void ImportStarted() override {}

  void ImportItemStarted(user_data_importer::ImportItem item) override {
    delegate_.category_started(item);
  }

  void ImportItemFailed(user_data_importer::ImportItem item,
                        const std::string& error) override {
    error_ = error;
  }

  void ImportItemEnded(user_data_importer::ImportItem item) override {
    remaining_ &= ~item;
    AfterWrites(base::BindOnce(
        [](std::function<void(int, const std::string&)> ended, int category,
           const std::string& error) { ended(category, error); },
        delegate_.category_ended, item, std::exchange(error_, {})));
  }

  void ImportSourceLocked() override { locked_ = true; }

  void ImportEnded() override {
    std::string error;
    if (locked_) {
      // Ody's own: ArcCore's host hands its delegate a dialog, and the Arc app
      // then shows nothing and imports nothing. Here every category asked for
      // ends with the dialog's text, and so does the import, so the app can
      // tell a running Firefox from a failure.
      error = kFirefoxLocked;
      const int asked = remaining_;
      for (int category = 1; category <= asked; category <<= 1) {
        if (asked & category) {
          error_ = error;
          ImportItemEnded(
              static_cast<user_data_importer::ImportItem>(category));
        }
      }
    } else if (remaining_) {
      error = "The importer stopped before it finished.";
    }
    AfterWrites(base::BindOnce([](std::function<void(const std::string&)> ended,
                                  const std::string& error) { ended(error); },
                               delegate_.ended, std::move(error)));
    delete this;
  }

 private:
  // The writer hands visits to the history sequence, which commits imported
  // ones at once, and form entries to the web database's, which commits each
  // write. A reply through both comes after them, so the app can quit on it.
  void AfterWrites(base::OnceClosure done) {
    if (web_data_) {
      done = base::BindOnce(
          [](scoped_refptr<base::SequencedTaskRunner> web_database,
             base::OnceClosure done) {
            web_database->PostTaskAndReply(FROM_HERE, base::DoNothing(),
                                           std::move(done));
          },
          web_data_->GetDBTaskRunner(), std::move(done));
    }
    history_->ScheduleDBTaskForUI(
        base::BindOnce([](base::OnceClosure done, history::HistoryBackend*,
                          history::URLDatabase*) { std::move(done).Run(); },
                       base::BindPostTaskToCurrentDefault(std::move(done))));
  }

  const raw_ptr<history::HistoryService> history_;
  const scoped_refptr<autofill::AutofillWebDataService> web_data_;
  int remaining_;
  std::string error_;
  bool locked_ = false;
  ImportDelegate delegate_;
};

}  // namespace

void AvailableImportSources(
    std::function<void(std::vector<ImportSource>)> done) {
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock()}, base::BindOnce(&AvailableSources),
      base::BindOnce(
          [](std::function<void(std::vector<ImportSource>)> done,
             std::vector<ImportSource> sources) { done(std::move(sources)); },
          std::move(done)));
}

void LoadImportSourceProfiles(
    int source_id,
    std::function<void(std::vector<ImportSourceProfile>)> done) {
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock()}, base::BindOnce(&SourceProfiles, source_id),
      base::BindOnce(
          [](std::function<void(std::vector<ImportSourceProfile>)> done,
             std::vector<ImportSourceProfile> profiles) {
            done(std::move(profiles));
          },
          std::move(done)));
}

void ImportData(const std::string& profile_id,
                int source_type,
                const std::string& source_path,
                int categories,
                ImportDelegate delegate) {
  if (std::ranges::find(kSources, source_type, &Source::type) ==
      std::end(kSources)) {
    delegate.ended("Unknown import source.");
    return;
  }
  user_data_importer::SourceProfile source;
  source.importer_type =
      static_cast<user_data_importer::ImporterType>(source_type);
  source.source_path = base::FilePath(source_path);
  source.services_supported = categories;
  // As Chromium's DetectFirefoxProfiles sets it, for the Firefox importer.
  source.locale = g_browser_process->GetApplicationLocale();
  auto start = base::BindOnce(
      [](const std::string& profile_id,
         user_data_importer::SourceProfile source, int categories,
         ImportDelegate delegate, base::FilePath app_path) {
        source.app_path = std::move(app_path);
        LoadBrowserProfile(
            profile_id,
            base::BindOnce(
                [](const user_data_importer::SourceProfile& source,
                   int categories, ImportDelegate delegate, Profile* profile) {
                  if (!profile) {
                    delegate.ended("The profile is unavailable.");
                    return;
                  }
                  (new Import(profile, categories, std::move(delegate)))
                      ->Start(source, profile);
                },
                std::move(source), categories, std::move(delegate)));
      },
      profile_id, source, categories, std::move(delegate));
  if (source.importer_type != user_data_importer::TYPE_FIREFOX) {
    std::move(start).Run(base::FilePath());
    return;
  }
  base::ThreadPool::PostTaskAndReplyWithResult(
      FROM_HERE, {base::MayBlock()},
      base::BindOnce(&FirefoxAppPath, source.source_path), std::move(start));
}

void GetImportedBookmarksTree(
    const std::string& profile_id,
    std::function<void(std::vector<BookmarkTreeNode>)> done) {
  LoadBrowserProfile(
      profile_id,
      base::BindOnce(
          [](std::function<void(std::vector<BookmarkTreeNode>)> done,
             Profile* profile) {
            LoadedBookmarks::Run(
                profile,
                base::BindOnce(
                    [](std::function<void(std::vector<BookmarkTreeNode>)> done,
                       bookmarks::BookmarkModel* model) {
                      std::vector<BookmarkTreeNode> tree;
                      if (model) {
                        for (const bookmarks::BookmarkNode* root :
                             {static_cast<const bookmarks::BookmarkNode*>(
                                  model->bookmark_bar_node()),
                              static_cast<const bookmarks::BookmarkNode*>(
                                  model->other_node())}) {
                          for (const auto& child : root->children()) {
                            tree.push_back(ToTreeNode(*child));
                          }
                        }
                      }
                      done(std::move(tree));
                    },
                    std::move(done)));
          },
          std::move(done)));
}

void ClearBookmarks(const std::string& profile_id) {
  LoadBrowserProfile(profile_id, base::BindOnce([](Profile* profile) {
                       LoadedBookmarks::Run(
                           profile,
                           base::BindOnce([](bookmarks::BookmarkModel* model) {
                             if (model) {
                               model->RemoveAllUserBookmarks(FROM_HERE);
                             }
                           }));
                     }));
}

}  // namespace ody
