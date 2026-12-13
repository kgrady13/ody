// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#ifndef ODY_PUBLIC_IMPORTER_H_
#define ODY_PUBLIC_IMPORTER_H_

#include <functional>
#include <string>

// Importing another browser's data into a profile, as ADK reaches it through
// ArcCore's import call and its delegate. No Chromium headers here.

namespace ody {

// ArcCore's two history items, by the bits its importer takes. Chromium keeps
// 90 days of history, so the older one ends there.
enum ImportCategory {
  kImportRecentHistory = 1 << 9,      // The last 30 days.
  kImportNotRecentHistory = 1 << 10,  // What is older.
};

// The events ArcCore's import delegate gets. A category that ended with an
// empty `error` is in the profile and on disk.
struct ImportDelegate {
  std::function<void(int category)> category_started;
  std::function<void(int category, const std::string& error)> category_ended;
  std::function<void(const std::string& error)> ended;
};

// Imports `categories` from the Chromium-family profile folder `source_path`
// into the app profile `profile_id`. Chromium's importer host reads the source
// in a utility process and writes through its profile writer.
void ImportData(const std::string& profile_id,
                const std::string& source_path,
                int categories,
                ImportDelegate delegate);

}  // namespace ody

#endif  // ODY_PUBLIC_IMPORTER_H_
