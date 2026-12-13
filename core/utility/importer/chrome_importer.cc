// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include "ody/utility/importer/chrome_importer.h"

#include <map>
#include <optional>
#include <set>
#include <utility>
#include <vector>

#include "base/files/file.h"
#include "base/files/file_util.h"
#include "base/files/scoped_temp_dir.h"
#include "base/json/json_reader.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "base/values.h"
#include "chrome/common/importer/importer_bridge.h"
#include "components/favicon_base/favicon_usage_data.h"
#include "components/user_data_importer/common/imported_bookmark_entry.h"
#include "components/user_data_importer/common/importer_url_row.h"
#include "components/user_data_importer/content/favicon_reencode.h"
#include "sql/database.h"
#include "sql/statement.h"
#include "ui/base/page_transition_types.h"
#include "url/gurl.h"

namespace ody {
namespace {

inline constexpr sql::Database::Tag kDatabaseTag{"ChromeImporter"};

// ArcCore copies History alone. Ody's own: a running or crashed source keeps
// what it has not settled in the journal or write-ahead log beside it, so
// those come along, and a copy taken while any of them changed is refused.
bool CopyDatabase(const base::FilePath& source, const base::FilePath& copy) {
  static constexpr const char* kSuffixes[] = {"", "-journal", "-wal"};
  auto stamps = [&source] {
    std::vector<std::pair<int64_t, base::Time>> stamps;
    for (const char* suffix : kSuffixes) {
      base::File::Info info;
      base::GetFileInfo(base::FilePath(source.value() + suffix), &info);
      stamps.emplace_back(info.size, info.last_modified);
    }
    return stamps;
  };
  const auto before = stamps();
  for (const char* suffix : kSuffixes) {
    const base::FilePath file(source.value() + suffix);
    if (base::PathExists(file) &&
        !base::CopyFile(file, base::FilePath(copy.value() + suffix))) {
      return false;
    }
  }
  return stamps() == before;
}

// The names ArcCore's importer gives the folder that holds a source's
// bookmarks.
std::u16string BookmarkFolderName(user_data_importer::ImporterType type) {
  switch (type) {
    case user_data_importer::TYPE_EDGE_CHROMIUM:
      return u"Imported From Edge";
    case user_data_importer::TYPE_BRAVE:
      return u"Imported From Brave";
    case user_data_importer::TYPE_DIA:
      return u"Imported";
    default:
      return u"Imported From Chrome";
  }
}

// Folders come with their children's paths, so only an empty one is an entry
// of its own.
void ReadBookmarkFolder(
    const base::DictValue& folder,
    const std::vector<std::u16string>& path,
    bool in_toolbar,
    std::vector<user_data_importer::ImportedBookmarkEntry>* bookmarks) {
  const base::ListValue* children = folder.FindList("children");
  if (!children) {
    return;
  }
  for (const base::Value& value : *children) {
    const base::DictValue* child = value.GetIfDict();
    const std::string* type = child ? child->FindString("type") : nullptr;
    const std::string* name = child ? child->FindString("name") : nullptr;
    if (!type || !name) {
      continue;
    }
    user_data_importer::ImportedBookmarkEntry entry;
    entry.in_toolbar = in_toolbar;
    entry.path = path;
    entry.title = base::UTF8ToUTF16(*name);
    int64_t added = 0;
    if (const std::string* date = child->FindString("date_added");
        date && base::StringToInt64(*date, &added)) {
      entry.creation_time =
          base::Time::FromDeltaSinceWindowsEpoch(base::Microseconds(added));
    }
    if (*type == "folder") {
      const base::ListValue* inner = child->FindList("children");
      if (inner && inner->empty()) {
        entry.is_folder = true;
        bookmarks->push_back(entry);
      }
      std::vector<std::u16string> inner_path = path;
      inner_path.push_back(entry.title);
      ReadBookmarkFolder(*child, inner_path, in_toolbar, bookmarks);
    } else if (const std::string* url = child->FindString("url");
               *type == "url" && url) {
      entry.is_folder = false;
      entry.url = GURL(*url);
      bookmarks->push_back(entry);
    }
  }
}

}  // namespace

ChromeImporter::ChromeImporter() = default;

ChromeImporter::~ChromeImporter() = default;

void ChromeImporter::StartImport(
    const user_data_importer::SourceProfile& source_profile,
    uint16_t items,
    ImporterBridge* bridge) {
  bridge_ = bridge;
  source_path_ = source_profile.source_path;
  bridge_->NotifyStarted();
  for (auto item : {user_data_importer::RECENT_HISTORY,
                    user_data_importer::NOT_RECENT_HISTORY}) {
    if (!(items & item) || cancelled()) {
      continue;
    }
    bridge_->NotifyItemStarted(item);
    if (auto result = ImportHistory(item); !result.has_value()) {
      bridge_->NotifyItemFailed(item, result.error());
    }
    bridge_->NotifyItemEnded(item);
  }
  if ((items & user_data_importer::FAVORITES) && !cancelled()) {
    bridge_->NotifyItemStarted(user_data_importer::FAVORITES);
    if (auto result =
            ImportBookmarks(BookmarkFolderName(source_profile.importer_type));
        !result.has_value()) {
      bridge_->NotifyItemFailed(user_data_importer::FAVORITES, result.error());
    } else {
      ImportFavicons();
    }
    bridge_->NotifyItemEnded(user_data_importer::FAVORITES);
  }
  bridge_->NotifyEnded();
}

base::expected<void, std::string> ChromeImporter::ImportHistory(
    user_data_importer::ImportItem item) {
  const base::FilePath source = source_path_.AppendASCII("History");
  if (!base::PathExists(source)) {
    return base::unexpected("Unable to find the history database.");
  }
  base::ScopedTempDir directory;
  if (!directory.CreateUniqueTempDir()) {
    return base::unexpected("Unable to copy the history database.");
  }
  const base::FilePath copy = directory.GetPath().AppendASCII("History");
  if (!CopyDatabase(source, copy)) {
    return base::unexpected("Unable to copy the history database.");
  }
  sql::Database db(kDatabaseTag);
  if (!db.Open(copy)) {
    return base::unexpected("Unable to open the history database.");
  }

  // ArcCore's query: one row per visit that ended a navigation, without
  // subframe loads and generated keyword visits, split at 30 days ago. Ody's
  // own: newest first, so a new page's row takes its latest visit. ArcCore
  // reads in table order, which leaves the row at the oldest one.
  std::string query =
      "SELECT u.url, u.title, v.visit_time, u.typed_count, u.visit_count "
      "FROM urls u JOIN visits v ON u.id = v.url "
      "WHERE hidden = 0 AND (transition & ?) != 0 "
      "AND (transition & ?) NOT IN (?, ?, ?)";
  query += item == user_data_importer::RECENT_HISTORY ? " AND v.visit_time >= ?"
                                                      : " AND v.visit_time < ?";
  query += " ORDER BY v.visit_time DESC";
  sql::Statement statement(db.GetUniqueStatement(query));
  if (!statement.is_valid()) {
    return base::unexpected("Unable to query the history database.");
  }
  statement.BindInt64(0, ui::PAGE_TRANSITION_CHAIN_END);
  statement.BindInt64(1, ui::PAGE_TRANSITION_CORE_MASK);
  statement.BindInt64(2, ui::PAGE_TRANSITION_AUTO_SUBFRAME);
  statement.BindInt64(3, ui::PAGE_TRANSITION_MANUAL_SUBFRAME);
  statement.BindInt64(4, ui::PAGE_TRANSITION_KEYWORD_GENERATED);
  statement.BindTime(5, base::Time::Now() - base::Days(30));

  std::vector<user_data_importer::ImporterURLRow> rows;
  while (statement.Step() && !cancelled()) {
    auto& row = rows.emplace_back(GURL(statement.ColumnStringView(0)));
    row.title = statement.ColumnString16(1);
    row.last_visit = statement.ColumnTime(2);
    row.typed_count = statement.ColumnInt(3);
    row.visit_count = statement.ColumnInt(4);
  }
  if (cancelled()) {
    return base::ok();
  }
  if (!statement.Succeeded()) {
    return base::unexpected("Unable to read the history database.");
  }
  if (!rows.empty()) {
    bridge_->SetHistoryItems(rows,
                             user_data_importer::VISIT_SOURCE_CHROME_IMPORTED);
  }
  return base::ok();
}

base::expected<void, std::string> ChromeImporter::ImportBookmarks(
    const std::u16string& folder_name) {
  const base::FilePath source = source_path_.AppendASCII("Bookmarks");
  if (!base::PathExists(source)) {
    return base::unexpected("Unable to find the bookmarks file.");
  }
  base::ScopedTempDir directory;
  std::string contents;
  if (!directory.CreateUniqueTempDir() ||
      !base::CopyFile(source, directory.GetPath().AppendASCII("Bookmarks")) ||
      !base::ReadFileToString(directory.GetPath().AppendASCII("Bookmarks"),
                              &contents)) {
    return base::unexpected("Unable to copy the bookmarks file.");
  }
  std::optional<base::DictValue> file =
      base::JSONReader::ReadDict(contents, base::JSON_PARSE_RFC);
  const base::DictValue* roots = file ? file->FindDict("roots") : nullptr;
  if (!roots) {
    return base::unexpected("Unable to read the bookmarks file.");
  }

  // ArcCore's two roots: the bar's bookmarks as toolbar ones, then the others.
  std::vector<user_data_importer::ImportedBookmarkEntry> bookmarks;
  for (const char* root : {"bookmark_bar", "other"}) {
    const base::DictValue* folder = roots->FindDict(root);
    const std::string* name = folder ? folder->FindString("name") : nullptr;
    if (name) {
      ReadBookmarkFolder(*folder, {base::UTF8ToUTF16(*name)},
                         std::string_view(root) == "bookmark_bar", &bookmarks);
    }
  }
  if (!bookmarks.empty() && !cancelled()) {
    bridge_->AddBookmarks(bookmarks, folder_name);
  }
  return base::ok();
}

void ChromeImporter::ImportFavicons() {
  const base::FilePath source = source_path_.AppendASCII("Favicons");
  base::ScopedTempDir directory;
  if (!base::PathExists(source) || !directory.CreateUniqueTempDir()) {
    return;
  }
  const base::FilePath copy = directory.GetPath().AppendASCII("Favicons");
  sql::Database db(kDatabaseTag);
  if (!CopyDatabase(source, copy) || !db.Open(copy)) {
    return;
  }

  std::map<int64_t, std::set<GURL>> pages;
  sql::Statement mapping(
      db.GetUniqueStatement("SELECT icon_id, page_url FROM icon_mapping"));
  while (mapping.Step() && !cancelled()) {
    pages[mapping.ColumnInt64(0)].insert(GURL(mapping.ColumnStringView(1)));
  }

  favicon_base::FaviconUsageDataList favicons;
  sql::Statement icon(db.GetUniqueStatement(
      "SELECT f.url, fb.image_data FROM favicons f JOIN favicon_bitmaps fb "
      "ON f.id = fb.icon_id WHERE f.id = ?"));
  for (const auto& [id, urls] : pages) {
    if (cancelled()) {
      return;
    }
    icon.Reset(true);
    icon.BindInt64(0, id);
    if (!icon.Step()) {
      continue;
    }
    favicon_base::FaviconUsageData usage;
    usage.favicon_url = GURL(icon.ColumnStringView(0));
    std::optional<std::vector<uint8_t>> png =
        importer::ReencodeFavicon(icon.ColumnBlob(1));
    if (!usage.favicon_url.is_valid() || !png) {
      continue;
    }
    usage.png_data = std::move(*png);
    usage.urls = urls;
    favicons.push_back(std::move(usage));
  }
  if (!favicons.empty()) {
    bridge_->SetFavicons(favicons);
  }
}

}  // namespace ody
