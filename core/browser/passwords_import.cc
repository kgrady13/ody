// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include <algorithm>
#include <functional>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/types/expected.h"
#include "chrome/browser/affiliations/affiliation_service_factory.h"
#include "chrome/browser/password_manager/factories/account_password_store_factory.h"
#include "chrome/browser/password_manager/factories/profile_password_store_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/password_manager/core/browser/import/import_results.h"
#include "components/password_manager/core/browser/import/password_importer.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/browser/password_store/password_store_backend_error.h"
#include "components/password_manager/core/browser/password_store/password_store_consumer.h"
#include "components/password_manager/core/browser/password_store/password_store_interface.h"
#include "components/password_manager/core/browser/password_store/stored_credential.h"
#include "components/password_manager/core/browser/ui/saved_passwords_presenter.h"
#include "ody/browser/profile_services.h"
#include "ody/public/importer.h"

namespace ody {
namespace {

// Chromium's importer over the profile's stores, as its
// StartupPasswordsImporter builds it. Owns itself until the end is reported.
//
// Ody's own: the importer tells neither a failed read of the saved logins nor
// a failed write from a success. The store's logins are counted before the
// import and, where the importer sent it new ones, after it too.
class PasswordsImport : public password_manager::PasswordStoreConsumer {
 public:
  PasswordsImport(Profile* profile,
                  scoped_refptr<password_manager::PasswordStoreInterface> store,
                  const base::FilePath& path,
                  std::function<void(PasswordsImportResult)> done)
      : store_(std::move(store)),
        presenter_(AffiliationServiceFactory::GetForProfile(profile),
                   store_,
                   AccountPasswordStoreFactory::GetForProfile(
                       profile,
                       ServiceAccessType::EXPLICIT_ACCESS)),
        importer_(presenter_),
        path_(path),
        done_(std::move(done)) {
    // Unlike the startup importer, which never loads the saved logins: the
    // importer then sees no conflict, and the store can replace a saved
    // password with the file's.
    presenter_.Init(
        base::BindOnce(&PasswordsImport::Count, base::Unretained(this)));
  }

 private:
  void Count() { store_->GetAllLogins(weak_factory_.GetWeakPtr()); }

  void OnGetPasswordStoreResultsOrErrorFrom(
      password_manager::PasswordStoreInterface* store,
      base::expected<std::vector<password_manager::StoredCredential>,
                     password_manager::PasswordStoreBackendError> logins)
      override {
    if (!logins.has_value()) {
      End(PasswordsImportResult::kProfileUnavailable);
      return;
    }
    // Without the "never save" entries: the store puts a login that has no
    // username in the place of its site's.
    const size_t saved = std::ranges::count_if(
        *logins, [](const auto& login) { return !login.blocked_by_user; });
    if (added_) {
      End(saved >= saved_ + *added_ ? PasswordsImportResult::kImported
          : saved > saved_ ? PasswordsImportResult::kPartlyImported
                           : PasswordsImportResult::kProfileUnavailable);
      return;
    }
    // The presenter ends its load the same way after a failed read, with
    // nothing to find a conflict in.
    if (!logins->empty() && presenter_.GetSavedCredentials().empty()) {
      End(PasswordsImportResult::kProfileUnavailable);
      return;
    }
    saved_ = saved;
    importer_.Import(
        path_, password_manager::PasswordForm::Store::kProfileStore,
        base::BindOnce(&PasswordsImport::Ended, base::Unretained(this)));
  }

  void Ended(const password_manager::ImportResults& results) {
    using Status = password_manager::ImportResults::Status;
    if (results.status == Status::CONFLICTS) {
      // Ody's own: none chosen for replacing, so the saved passwords stay and
      // the rows without a conflict come. ArcCore never answers, which by its
      // code leaves the whole file out.
      importer_.ContinueImport(
          {}, base::BindOnce(&PasswordsImport::Ended, base::Unretained(this)));
      return;
    }
    PasswordsImportResult result;
    switch (results.status) {
      case Status::SUCCESS:
        if (!results.number_imported) {
          result = PasswordsImportResult::kNothingImported;
          break;
        }
        if (results.number_added) {
          added_ = results.number_added;
          Count();
          return;
        }
        result = PasswordsImportResult::kImported;
        break;
      case Status::BAD_FORMAT:
        result = PasswordsImportResult::kNotPasswords;
        break;
      case Status::MAX_FILE_SIZE:
        result = PasswordsImportResult::kTooLarge;
        break;
      case Status::NUM_PASSWORDS_EXCEEDED:
        result = PasswordsImportResult::kTooMany;
        break;
      default:
        result = PasswordsImportResult::kUnreadable;
    }
    End(result);
  }

  void End(PasswordsImportResult result) {
    done_(result);
    delete this;
  }

  scoped_refptr<password_manager::PasswordStoreInterface> store_;
  password_manager::SavedPasswordsPresenter presenter_;
  password_manager::PasswordImporter importer_;
  const base::FilePath path_;
  std::function<void(PasswordsImportResult)> done_;
  size_t saved_ = 0;
  // Set once the importer has sent the store its new logins.
  std::optional<size_t> added_;
  base::WeakPtrFactory<PasswordsImport> weak_factory_{this};
};

}  // namespace

void ImportPasswords(const std::string& profile_id,
                     const std::string& path,
                     std::function<void(PasswordsImportResult)> done) {
  LoadBrowserProfile(
      profile_id,
      base::BindOnce(
          [](const std::string& path,
             std::function<void(PasswordsImportResult)> done,
             Profile* profile) {
            scoped_refptr<password_manager::PasswordStoreInterface> store =
                profile ? ProfilePasswordStoreFactory::GetForProfile(
                              profile, ServiceAccessType::EXPLICIT_ACCESS)
                        : nullptr;
            if (!store) {
              done(PasswordsImportResult::kProfileUnavailable);
              return;
            }
            new PasswordsImport(profile, std::move(store), base::FilePath(path),
                                std::move(done));
          },
          path, std::move(done)));
}

}  // namespace ody
