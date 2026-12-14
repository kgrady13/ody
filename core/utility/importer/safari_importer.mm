// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include "ody/utility/importer/safari_importer.h"

#import <Foundation/Foundation.h>

#include <string_view>
#include <vector>

#include "base/apple/foundation_util.h"
#include "base/files/file_util.h"
#include "base/files/scoped_temp_dir.h"
#include "base/strings/strcat.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "chrome/common/importer/importer_bridge.h"
#include "components/user_data_importer/common/imported_bookmark_entry.h"
#include "components/user_data_importer/common/importer_url_row.h"
#include "ody/utility/importer/database_copy.h"
#include "sql/database.h"
#include "sql/statement.h"
#include "url/gurl.h"

namespace ody {
namespace {

inline constexpr sql::Database::Tag kDatabaseTag{"SafariImporter"};

// macOS keeps Safari's files from an app without Full Disk Access. The Arc app
// looks for this text with the path after it; ArcCore 159's own message ends
// before the path.
std::string Unreadable(std::string_view what, const base::FilePath& file) {
  return base::StrCat({"Safari ", what,
                       " database is unreadable for the importer."
                       " Database path: ",
                       file.value()});
}

// Chromium's RecursiveReadBookmarksFolder, which its SafariImporter keeps
// private and runs without reporting an error. A list without a title is
// passed over here, where Chromium's stops the process.
void ReadBookmarkFolder(
    NSDictionary* folder,
    const std::vector<std::u16string>& parent_path,
    bool in_toolbar,
    std::vector<user_data_importer::ImportedBookmarkEntry>* bookmarks) {
  NSString* title = base::apple::ObjCCast<NSString>(folder[@"Title"]);
  const bool is_root = folder[@"WebBookmarkFileVersion"] != nil;
  if (!is_root && !title) {
    return;
  }
  const bool is_menu =
      parent_path.empty() && [title isEqualToString:@"BookmarksMenu"];
  NSArray* children = base::apple::ObjCCast<NSArray>(folder[@"Children"]);
  if (!children && (!parent_path.empty() || !in_toolbar) &&
      ![title isEqualToString:@"BookmarksMenu"]) {
    user_data_importer::ImportedBookmarkEntry entry;
    entry.creation_time = base::Time::Now();
    entry.title = base::SysNSStringToUTF16(title);
    entry.path = parent_path;
    entry.in_toolbar = in_toolbar;
    entry.is_folder = true;
    bookmarks->push_back(entry);
    return;
  }

  std::vector<std::u16string> path = parent_path;
  if (parent_path.empty() && [title isEqualToString:@"BookmarksBar"]) {
    in_toolbar = true;
    path.push_back(u"Bookmarks Bar");
  } else if (!is_root && !is_menu) {
    path.push_back(base::SysNSStringToUTF16(title));
  }

  for (id child in children) {
    NSDictionary* bookmark = base::apple::ObjCCast<NSDictionary>(child);
    NSString* type =
        base::apple::ObjCCast<NSString>(bookmark[@"WebBookmarkType"]);
    if ([type isEqualToString:@"WebBookmarkTypeList"]) {
      ReadBookmarkFolder(bookmark, path, in_toolbar, bookmarks);
    }
    if (![type isEqualToString:@"WebBookmarkTypeLeaf"]) {
      continue;
    }
    NSString* url = base::apple::ObjCCast<NSString>(bookmark[@"URLString"]);
    NSString* name =
        base::apple::ObjCCast<NSString>(base::apple::ObjCCast<NSDictionary>(
            bookmark[@"URIDictionary"])[@"title"]);
    if (!url || !name) {
      continue;
    }
    user_data_importer::ImportedBookmarkEntry entry;
    entry.creation_time = base::Time::Now();
    entry.title = base::SysNSStringToUTF16(name);
    entry.url = GURL(base::SysNSStringToUTF8(url));
    entry.path = path;
    entry.in_toolbar = in_toolbar;
    bookmarks->push_back(entry);
  }
}

}  // namespace

SafariImporter::SafariImporter(const base::FilePath& library_dir)
    : safari_dir_(library_dir.Append("Safari")) {}

SafariImporter::~SafariImporter() = default;

void SafariImporter::StartImport(
    const user_data_importer::SourceProfile& source_profile,
    uint16_t items,
    ImporterBridge* bridge) {
  bridge_ = bridge;
  bridge_->NotifyStarted();
  for (auto item :
       {user_data_importer::FAVORITES, user_data_importer::RECENT_HISTORY,
        user_data_importer::NOT_RECENT_HISTORY}) {
    if (!(items & item) || cancelled()) {
      continue;
    }
    bridge_->NotifyItemStarted(item);
    if (auto result = item == user_data_importer::FAVORITES
                          ? ImportBookmarks()
                          : ImportHistory(item);
        !result.has_value()) {
      bridge_->NotifyItemFailed(item, result.error());
    }
    bridge_->NotifyItemEnded(item);
  }
  bridge_->NotifyEnded();
}

base::expected<void, std::string> SafariImporter::ImportBookmarks() {
  const base::FilePath source = safari_dir_.Append("Bookmarks.plist");
  if (!base::PathExists(source)) {
    return base::unexpected("Unable to find Safari bookmarks data file");
  }
  if (!base::PathIsReadable(source)) {
    return base::unexpected(Unreadable("bookmarks", source));
  }
  NSDictionary* plist = [NSDictionary
      dictionaryWithContentsOfURL:base::apple::FilePathToNSURL(source)
                            error:nil];
  if (!plist) {
    return base::unexpected(
        "Unable to parse Bookmarks.plist while importing bookmarks from "
        "Safari.");
  }
  std::vector<user_data_importer::ImportedBookmarkEntry> bookmarks;
  ReadBookmarkFolder(plist, {}, false, &bookmarks);
  if (!bookmarks.empty() && !cancelled()) {
    bridge_->AddBookmarks(bookmarks, u"Imported From Safari");
  }
  return base::ok();
}

base::expected<void, std::string> SafariImporter::ImportHistory(
    user_data_importer::ImportItem item) {
  const base::FilePath source = safari_dir_.Append("History.db");
  if (!base::PathExists(source)) {
    return base::unexpected(
        "Didn't find the database file to import Safari history from");
  }
  if (!base::PathIsReadable(source)) {
    return base::unexpected(Unreadable("history", source));
  }
  // Ody's own: ArcCore opens Safari's database itself, which settles its
  // write-ahead log and leaves it in another journal mode. A copy has the same
  // rows and leaves Safari's files as they were.
  base::ScopedTempDir directory;
  sql::Database db(kDatabaseTag);
  if (!directory.CreateUniqueTempDir() ||
      !CopyDatabase(source, directory.GetPath().Append("History.db")) ||
      !db.Open(directory.GetPath().Append("History.db"))) {
    return base::unexpected("Unable to open Safari history database.");
  }

  // ArcCore's query, one row per visit, split at 30 days ago. Ody's own, as
  // its ChromeImporter: newest first, so a new page's row takes its latest
  // visit.
  const std::string query = base::StrCat(
      {"select i.url, v.title, i.visit_count, v.visit_time from history_items "
       "i join history_visits v on i.id = v.history_item ",
       item == user_data_importer::RECENT_HISTORY ? " AND v.visit_time >= ?"
                                                  : " AND v.visit_time < ?",
       " ORDER BY v.visit_time DESC"});
  sql::Statement statement(db.GetUniqueStatement(query));
  if (!statement.is_valid()) {
    return base::unexpected(
        base::StrCat({"Failed to query history database file when importing "
                      "from Safari browser (invalid query),",
                      " query template: `", query, "`"}));
  }
  // Safari keeps a visit's time as seconds since 2001.
  statement.BindDouble(0,
                       (base::Time::Now() - base::Days(30)).ToCFAbsoluteTime());

  std::vector<user_data_importer::ImporterURLRow> rows;
  bool skipped = false;
  while (statement.Step() && !cancelled()) {
    const GURL url(statement.ColumnStringView(0));
    if (!url.is_valid()) {
      skipped = true;
      continue;
    }
    auto& row = rows.emplace_back(url);
    row.title = statement.ColumnString16(1);
    if (row.title.empty()) {
      row.title = base::UTF8ToUTF16(url.spec());
    }
    row.visit_count = statement.ColumnInt(2);
    row.last_visit = base::Time::FromCFAbsoluteTime(statement.ColumnDouble(3));
  }
  if (cancelled()) {
    return base::ok();
  }
  // Ody's own, as its ChromeImporter: a read that stops on an error brings
  // nothing. ArcCore's item is fine once a row came.
  if (!statement.Succeeded()) {
    return base::unexpected("Unable to read Safari history database.");
  }
  // As ArcCore: an address that does not parse fails the item only when no
  // visit came.
  if (rows.empty() && skipped) {
    return base::unexpected("Failed to parse Safari history url");
  }
  if (!rows.empty()) {
    bridge_->SetHistoryItems(rows,
                             user_data_importer::VISIT_SOURCE_SAFARI_IMPORTED);
  }
  return base::ok();
}

}  // namespace ody
