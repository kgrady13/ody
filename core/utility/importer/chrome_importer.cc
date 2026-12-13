// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include "ody/utility/importer/chrome_importer.h"

#include <utility>
#include <vector>

#include "base/files/file.h"
#include "base/files/file_util.h"
#include "base/files/scoped_temp_dir.h"
#include "base/time/time.h"
#include "chrome/common/importer/importer_bridge.h"
#include "components/user_data_importer/common/importer_url_row.h"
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

}  // namespace ody
