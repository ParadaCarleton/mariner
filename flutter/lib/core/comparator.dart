/// Folder-first entry comparator, mirroring `src/core/comparator.ts`.
library mariner.comparator;

import 'types.dart';

int _compareText(String a, String b) {
  final al = a.toLowerCase();
  final bl = b.toLowerCase();
  final c = al.compareTo(bl);
  if (c != 0) return c;
  return a.compareTo(b);
}

/// Compares two entries: folders always sort before files, then by [key].
/// When [desc] is true the key comparison is reversed (folders stay on top).
int compareEntries(FsEntry a, FsEntry b, SortKey key, bool desc) {
  if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
  int c;
  switch (key) {
    case SortKey.name:
      c = _compareText(a.name, b.name);
      break;
    case SortKey.size:
      // Folders use a directory-size lookup injected by the caller via
      // `dirSizes` (unknown values sort as -1); files use their own size.
      c = a.size.compareTo(b.size);
      break;
    case SortKey.type:
      c = _compareText(formatTypeForSort(a), formatTypeForSort(b));
      break;
    case SortKey.modified:
      final am = a.modified?.millisecondsSinceEpoch ?? 0;
      final bm = b.modified?.millisecondsSinceEpoch ?? 0;
      c = am.compareTo(bm);
      break;
  }
  if (c == 0) c = _compareText(a.name, b.name);
  return desc ? -c : c;
}

String formatTypeForSort(FsEntry e) {
  if (e.isDir) return 'folder';
  return e.isLink ? 'link' : e.contentType;
}

/// Sorts [entries] in place using [compareEntries].
void sortEntries(List<FsEntry> entries, SortKey key, bool desc) {
  entries.sort((a, b) => compareEntries(a, b, key, desc));
}

/// Finds the first index where [entry] should be inserted to keep a
/// name-sorted list ordered (binary search).
int sortedInsertIndex(List<FsEntry> entries, FsEntry entry, SortKey key, bool desc) {
  var lo = 0, hi = entries.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (compareEntries(entries[mid], entry, key, desc) <= 0) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  return lo;
}
