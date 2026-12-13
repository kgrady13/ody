// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#ifndef ODY_UTILITY_IMPORTER_SAFARI_IMPORTER_H_
#define ODY_UTILITY_IMPORTER_SAFARI_IMPORTER_H_

#include <string>

#include "base/files/file_path.h"
#include "base/types/expected.h"
#include "chrome/utility/importer/importer.h"
#include "components/user_data_importer/common/importer_data_types.h"

namespace ody {

// Reads Safari's history and bookmarks in Chromium's import utility process,
// as ArcCore's SafariImporter. Chromium's own reads bookmarks only.
class SafariImporter : public Importer {
 public:
  explicit SafariImporter(const base::FilePath& library_dir);

  void StartImport(const user_data_importer::SourceProfile& source_profile,
                   uint16_t items,
                   ImporterBridge* bridge) override;

 private:
  ~SafariImporter() override;

  base::expected<void, std::string> ImportBookmarks();
  base::expected<void, std::string> ImportHistory(
      user_data_importer::ImportItem item);

  const base::FilePath safari_dir_;
};

}  // namespace ody

#endif  // ODY_UTILITY_IMPORTER_SAFARI_IMPORTER_H_
