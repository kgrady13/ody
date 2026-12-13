// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#ifndef ODY_UTILITY_IMPORTER_CHROME_IMPORTER_H_
#define ODY_UTILITY_IMPORTER_CHROME_IMPORTER_H_

#include <string>

#include "base/files/file_path.h"
#include "base/types/expected.h"
#include "chrome/utility/importer/importer.h"
#include "components/user_data_importer/common/importer_data_types.h"

namespace ody {

// Reads a Chromium-family browser's profile in Chromium's import utility
// process, as ArcCore's ChromeImporter.
class ChromeImporter : public Importer {
 public:
  ChromeImporter();

  void StartImport(const user_data_importer::SourceProfile& source_profile,
                   uint16_t items,
                   ImporterBridge* bridge) override;

 private:
  ~ChromeImporter() override;

  base::expected<void, std::string> ImportHistory(
      user_data_importer::ImportItem item);
  base::expected<void, std::string> ImportBookmarks(
      const std::u16string& folder_name);
  void ImportFavicons();

  base::FilePath source_path_;
};

}  // namespace ody

#endif  // ODY_UTILITY_IMPORTER_CHROME_IMPORTER_H_
