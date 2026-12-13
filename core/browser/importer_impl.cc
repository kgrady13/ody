// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include <functional>
#include <string>
#include <utility>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/task/bind_post_task.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/importer/external_process_importer_host.h"
#include "chrome/browser/importer/importer_progress_observer.h"
#include "chrome/browser/importer/profile_writer.h"
#include "chrome/browser/profiles/profile.h"
#include "components/history/core/browser/history_service.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/user_data_importer/common/importer_data_types.h"
#include "components/user_data_importer/common/importer_type.h"
#include "ody/browser/profile_services.h"
#include "ody/public/importer.h"

namespace ody {
namespace {

// Owns itself until the host, which deletes itself too, reports the end.
class Import : public importer::ImporterProgressObserver {
 public:
  Import(Profile* profile,
         const std::string& source_path,
         int categories,
         ImportDelegate delegate)
      : history_(HistoryServiceFactory::GetForProfile(
            profile,
            ServiceAccessType::EXPLICIT_ACCESS)),
        remaining_(categories),
        delegate_(std::move(delegate)) {
    user_data_importer::SourceProfile source;
    source.importer_type = user_data_importer::TYPE_CHROME;
    source.source_path = base::FilePath(source_path);
    source.services_supported = categories;
    auto* host = new ExternalProcessImporterHost;
    host->set_headless();
    host->set_observer(this);
    host->StartImportSettings(source, profile, categories,
                              new ProfileWriter(profile));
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
    AfterHistoryWrites(base::BindOnce(
        [](std::function<void(int, const std::string&)> ended, int category,
           const std::string& error) { ended(category, error); },
        delegate_.category_ended, item, std::exchange(error_, {})));
  }

  void ImportEnded() override {
    AfterHistoryWrites(base::BindOnce(
        [](std::function<void(const std::string&)> ended,
           const std::string& error) { ended(error); },
        delegate_.ended,
        std::string(remaining_ ? "The importer stopped before it finished."
                               : "")));
    delete this;
  }

 private:
  // The writer hands rows to the history sequence, which commits imported
  // ones at once. A reply through that sequence comes after them, so the app
  // can quit on it.
  void AfterHistoryWrites(base::OnceClosure done) {
    history_->ScheduleDBTaskForUI(
        base::BindOnce([](base::OnceClosure done, history::HistoryBackend*,
                          history::URLDatabase*) { std::move(done).Run(); },
                       base::BindPostTaskToCurrentDefault(std::move(done))));
  }

  const raw_ptr<history::HistoryService> history_;
  int remaining_;
  std::string error_;
  ImportDelegate delegate_;
};

}  // namespace

void ImportData(const std::string& profile_id,
                const std::string& source_path,
                int categories,
                ImportDelegate delegate) {
  LoadBrowserProfile(profile_id,
                     base::BindOnce(
                         [](const std::string& source_path, int categories,
                            ImportDelegate delegate, Profile* profile) {
                           if (!profile) {
                             delegate.ended("The profile is unavailable.");
                             return;
                           }
                           new Import(profile, source_path, categories,
                                      std::move(delegate));
                         },
                         source_path, categories, std::move(delegate)));
}

}  // namespace ody
