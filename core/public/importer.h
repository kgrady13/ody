// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#ifndef ODY_PUBLIC_IMPORTER_H_
#define ODY_PUBLIC_IMPORTER_H_

#include <functional>
#include <string>
#include <vector>

// Importing another browser's data into a profile, as ADK reaches it through
// ArcCore's source catalogue, import call and delegate. No Chromium headers
// here.

namespace ody {

// ArcCore's import items, by the bits its importer takes. Chromium keeps 90
// days of history, so the older item ends there.
enum ImportCategory {
  kImportBookmarks = 1 << 1,  // With favicons, except Safari's.
  // What Firefox remembers of form fields, as autocomplete suggestions.
  kImportAutofillFormData = 1 << 6,
  kImportRecentHistory = 1 << 9,      // The last 30 days.
  kImportNotRecentHistory = 1 << 10,  // What is older.
};

// A browser installed on this Mac, by ArcCore's source id and importer type.
struct ImportSource {
  int id = 0;
  int type = 0;
  std::string app_path;
};

// One profile of a source, as ArcCore's ArcImportSourceProfile.
struct ImportSourceProfile {
  std::string name;
  // The account signed in to it, empty when none is.
  std::string profile_name;
  int type = 0;
  std::string source_path;
  // The categories its folder holds data for.
  int supported_categories = 0;
};

// The events ArcCore's import delegate gets. A category that ended with an
// empty `error` is in the profile, and history is on disk.
struct ImportDelegate {
  std::function<void(int category)> category_started;
  std::function<void(int category, const std::string& error)> category_ended;
  std::function<void(const std::string& error)> ended;
};

// A profile's bookmark, as ArcCore's ArcBookmarkTreeNode. A folder has no
// `url`.
struct BookmarkTreeNode {
  std::string title;
  std::string url;
  bool is_folder = false;
  std::vector<BookmarkTreeNode> children;
};

// The sources whose app is installed, in ArcCore's order.
void AvailableImportSources(
    std::function<void(std::vector<ImportSource>)> done);

// The profiles of the source `source_id`: those in a Chromium-family
// browser's data folder, those in Firefox's profiles.ini that hold data, or
// Safari's one, whose `source_path` is the user's Library.
void LoadImportSourceProfiles(
    int source_id,
    std::function<void(std::vector<ImportSourceProfile>)> done);

// Imports `categories` from the source profile at `source_path` of importer
// type `source_type` into the app profile `profile_id`. Chromium's
// importer host reads the source in a utility process and writes through its
// profile writer; bookmarks go to the profile's bookmark model. While Firefox
// holds its profile's lock nothing is read, and every category and the import
// end with "To finish importing, close all Firefox windows.".
void ImportData(const std::string& profile_id,
                int source_type,
                const std::string& source_path,
                int categories,
                ImportDelegate delegate);

// The profile's bookmark model, where an import leaves its bookmarks for the
// app to pick from: the bookmarks bar's children, then the other bookmarks'.
// An import's are in one folder named after its source, as ArcCore's.
void GetImportedBookmarksTree(
    const std::string& profile_id,
    std::function<void(std::vector<BookmarkTreeNode>)> done);

// Empties the profile's bookmark model.
void ClearBookmarks(const std::string& profile_id);

// How a passwords file's import ended, by what Chromium's importer reports.
enum class PasswordsImportResult {
  kImported,
  // No row brought a login: none is valid, or each has a saved login with
  // another password.
  kNothingImported,
  kUnreadable,
  // Not a CSV with site, username and password columns.
  kNotPasswords,
  // Over Chromium's 1000 KB.
  kTooLarge,
  // Over Chromium's 3000 rows.
  kTooMany,
  // No password store, or one that could not be read or written.
  kProfileUnavailable,
  // The store wrote some of the file's new logins and not the others.
  kPartlyImported,
};

// Imports the passwords CSV at `path` into the profile's password store
// through Chromium's PasswordImporter, as ArcCore's importPasswords:. Ody's
// own, where ArcCore drops the importer's answer: `done` gets how the import
// ended, and a row whose site and username are saved with another password
// leaves the saved one and no longer holds back the file's other rows.
void ImportPasswords(const std::string& profile_id,
                     const std::string& path,
                     std::function<void(PasswordsImportResult)> done);

}  // namespace ody

#endif  // ODY_PUBLIC_IMPORTER_H_
