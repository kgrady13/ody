// Copyright 2026 The Ody Authors
// Use of this source code is governed by the license in the LICENSE file.

#ifndef ODY_UTILITY_IMPORTER_DATABASE_COPY_H_
#define ODY_UTILITY_IMPORTER_DATABASE_COPY_H_

namespace base {
class FilePath;
}

namespace ody {

// Copies a source browser's SQLite database to `copy` for an importer to
// read. Ody's own: a running or crashed source keeps what it has not settled
// in the journal or write-ahead log beside it, so those come along, and a
// copy taken while any of them changed is refused. ArcCore copies a Chromium
// database alone and opens Safari's in place.
bool CopyDatabase(const base::FilePath& source, const base::FilePath& copy);

}  // namespace ody

#endif  // ODY_UTILITY_IMPORTER_DATABASE_COPY_H_
