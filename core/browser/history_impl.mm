// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#import <AppKit/AppKit.h>

#include <set>
#include <utility>

#include "base/functional/bind.h"
#include "base/no_destructor.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/bind_post_task.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/time/time.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#include "components/history/core/browser/history_backend.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/history/core/browser/url_database.h"
#include "components/keyed_service/core/service_access_type.h"
#include "ody/browser/profile_services.h"
#include "ody/public/history.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"

namespace ody {
namespace {

// Never destroyed: a query whose profile went away is dropped by its service.
base::CancelableTaskTracker& Tracker() {
  static base::NoDestructor<base::CancelableTaskTracker> tracker;
  return *tracker;
}

void AddNewPages(std::vector<HistoryEntry> pages,
                 base::OnceCallback<void(int)> done,
                 history::HistoryBackend* backend,
                 history::URLDatabase* db) {
  if (!db) {
    std::move(done).Run(-1);
    return;
  }
  history::URLRows rows;
  std::set<GURL> seen;
  for (const auto& page : pages) {
    GURL url(page.url);
    auto time = base::Time::FromSecondsSinceUnixEpoch(page.visit_time);
    // AddPagesWithDetails adds a visit even for a known URL. Check and write
    // on the same history sequence so a retry cannot duplicate that visit.
    if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS() || url.has_username() ||
        url.has_password() || time > base::Time::Now() ||
        backend->IsExpiredVisitTime(time) || !seen.insert(url).second ||
        db->GetRowForURL(url, nullptr)) {
      continue;
    }
    auto& row = rows.emplace_back(url);
    row.set_title(base::UTF8ToUTF16(page.title));
    row.set_last_visit(time);
    row.set_visit_count(page.visit_count);
    row.set_typed_count(page.typed_count);
  }
  if (!rows.empty()) {
    backend->AddPagesWithDetails(rows, history::SOURCE_OS_MIGRATION_IMPORTED);
    if (!db->GetRowForURL(rows.back().url(), nullptr)) {
      std::move(done).Run(-1);
      return;
    }
  }
  std::move(done).Run(static_cast<int>(rows.size()));
}

}  // namespace

void ImportHistory(const std::string& profile_id,
                   std::vector<HistoryEntry> pages,
                   std::function<void(int)> completion) {
  LoadBrowserProfile(
      profile_id,
      base::BindOnce(
          [](std::vector<HistoryEntry> pages,
             std::function<void(int)> completion, Profile* profile) {
            auto* service =
                profile ? HistoryServiceFactory::GetForProfile(
                              profile, ServiceAccessType::IMPLICIT_ACCESS)
                        : nullptr;
            if (!service) {
              completion(-1);
              return;
            }
            auto done = base::BindPostTaskToCurrentDefault(
                base::BindOnce([](std::function<void(int)> completion,
                                  int count) { completion(count); },
                               std::move(completion)));
            service->ScheduleDBTaskForUI(base::BindOnce(
                &AddNewPages, std::move(pages), std::move(done)));
          },
          std::move(pages), std::move(completion)));
}

void QueryHistory(const std::string& profile_id,
                  const std::string& search_text,
                  int max_results,
                  std::function<void(std::vector<HistoryEntry>)> completion) {
  LoadBrowserProfile(
      profile_id,
      base::BindOnce(
          [](const std::string& search_text, int max_results,
             std::function<void(std::vector<HistoryEntry>)> completion,
             Profile* profile) {
            history::HistoryService* service =
                profile ? HistoryServiceFactory::GetForProfile(
                              profile, ServiceAccessType::EXPLICIT_ACCESS)
                        : nullptr;
            if (!service) {
              completion({});
              return;
            }
            history::QueryOptions options;
            options.max_count = max_results;
            service->QueryHistory(
                base::UTF8ToUTF16(search_text), options,
                base::BindOnce(
                    [](std::function<void(std::vector<HistoryEntry>)>
                           completion,
                       history::QueryResults results) {
                      std::vector<HistoryEntry> entries;
                      for (const history::URLResult& result : results) {
                        entries.push_back(
                            {result.url().spec(),
                             base::UTF16ToUTF8(result.title()),
                             result.visit_time().InSecondsFSinceUnixEpoch()});
                      }
                      completion(std::move(entries));
                    },
                    std::move(completion)),
                &Tracker());
          },
          search_text, max_results, std::move(completion)));
}

void GetFaviconForPage(const std::string& profile_id,
                       const std::string& page_url,
                       std::function<void(void*)> completion) {
  LoadBrowserProfile(
      profile_id,
      base::BindOnce(
          [](const GURL& page_url, std::function<void(void*)> completion,
             Profile* profile) {
            favicon::FaviconService* service =
                profile ? FaviconServiceFactory::GetForProfile(
                              profile, ServiceAccessType::EXPLICIT_ACCESS)
                        : nullptr;
            if (!service || !page_url.is_valid()) {
              completion(nullptr);
              return;
            }
            service->GetFaviconImageForPageURL(
                page_url,
                base::BindOnce(
                    [](std::function<void(void*)> completion,
                       const favicon_base::FaviconImageResult& result) {
                      completion(
                          result.image.IsEmpty()
                              ? nullptr
                              : (__bridge void*)result.image.ToNSImage());
                    },
                    std::move(completion)),
                &Tracker());
          },
          GURL(page_url), std::move(completion)));
}

}  // namespace ody
