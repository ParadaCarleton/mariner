/// Visited-folder frecency store and recently-opened files, mirroring
/// `src/services/recent-folders.ts`. Both are persisted as JSON under the
/// app data dir and feed the command palette and the Recent sidebar view.
library mariner.recent_store;

import 'dart:io';

import '../core/format.dart' show homeDir;
import '../core/types.dart';
import 'config.dart';

class RecentFolder {
  RecentFolder(this.path, this.visits, this.last);

  final String path;
  int visits;
  DateTime last;

  /// Frecency: visits weighted by recency halves (see the original).
  double score(DateTime now) {
    final days = now.difference(last).inDays;
    final weight = days <= 1
        ? 1.0
        : days <= 7
            ? 0.8
            : days <= 30
                ? 0.5
                : 0.2;
    return visits * weight;
  }
}

class RecentStore {
  static const _fileName = 'recent.json';

  final List<RecentFolder> folders = [];
  final List<String> recentFiles = [];

  RecentStore() {
    final json = loadJson(_fileName, data: true);
    if (json == null) return;
    final now = DateTime.now();
    for (final f in (json['folders'] as List<dynamic>? ?? [])) {
      if (f is! Map) continue;
      try {
        folders.add(RecentFolder(
          f['path'] as String,
          f['visits'] as int? ?? 1,
          DateTime.tryParse(f['last'] as String? ?? '') ?? now,
        ));
      } catch (_) {}
    }
    for (final p in (json['files'] as List<dynamic>? ?? [])) {
      if (p is String && p.isNotEmpty) recentFiles.add(p);
    }
  }

  void _save() {
    saveJson(
      _fileName,
      {
        'folders': [
          for (final f in folders)
            {
              'path': f.path,
              'visits': f.visits,
              'last': f.last.toIso8601String(),
            },
        ],
        'files': recentFiles,
      },
      data: true,
    );
  }

  /// Records a visit to [path] (a directory).
  void visit(String path) {
    final now = DateTime.now();
    final existing = folders.where((f) => f.path == path).firstOrNull;
    if (existing != null) {
      existing.visits++;
      existing.last = now;
    } else {
      folders.add(RecentFolder(path, 1, now));
    }
    folders.sort((a, b) => b.score(now).compareTo(a.score(now)));
    if (folders.length > 200) folders.removeRange(200, folders.length);
    _save();
  }

  /// Records that [path] was opened (a file).
  void openFile(String path) {
    recentFiles.remove(path);
    recentFiles.insert(0, path);
    if (recentFiles.length > 200) recentFiles.removeRange(200, recentFiles.length);
    _save();
  }

  /// Folders ranked by frecency (best first).
  List<RecentFolder> rankedFolders() {
    final list = List<RecentFolder>.of(folders);
    list.sort((a, b) => b.score(DateTime.now()).compareTo(a.score(DateTime.now())));
    return list;
  }

  /// Exists-only recent files, newest first.
  List<FsEntry> recentFileEntries() {
    final out = <FsEntry>[];
    for (final path in recentFiles) {
      try {
        final type = FileSystemEntity.typeSync(path, followLinks: false);
        if (type == FileSystemEntityType.notFound) continue;
        final stat = FileStat.statSync(path);
        out.add(FsEntry(
          path: path,
          name: _baseName(path),
          kind: type == FileSystemEntityType.directory
              ? EntryKind.directory
              : type == FileSystemEntityType.link
                  ? EntryKind.symlink
                  : EntryKind.file,
          size: stat.size,
          modified: stat.modified,
          mode: stat.mode,
          originalPath: directoryOf(path),
        ));
      } catch (_) {}
      if (out.length >= 50) break;
    }
    return out;
  }
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String directoryOf(String path) {
  if (path == homeDir) return path;
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? '/' : path.substring(0, idx);
}
