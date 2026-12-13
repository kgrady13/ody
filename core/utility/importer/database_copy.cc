// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#include "ody/utility/importer/database_copy.h"

#include <utility>
#include <vector>

#include "base/files/file.h"
#include "base/files/file_path.h"
#include "base/files/file_util.h"
#include "base/time/time.h"

namespace ody {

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

}  // namespace ody
