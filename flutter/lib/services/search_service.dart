/// Recursive search (name or ripgrep contents), mirroring
/// `src/services/search-service.ts` and `src/workers/search-worker.ts`.
///
/// Name search walks breadth-first off the UI thread through async IO and
/// streams matches in batches; contents search shells out to `rg` (ripgrep)
/// when available.
library mariner.search_service;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/types.dart';
import 'directory_service.dart' show contentTypeOf;

/// A filter applied to search matches (mirrors `SearchFilter`).
class SearchFilter {
  const SearchFilter({
    this.category = 'all',
    this.since = 0,
    this.contents = false,
  });

  final String category; // all | folder | document | image | audio | video
  final int since; // unix seconds floor
  final bool contents;
}

class SearchSession extends ChangeNotifier {
  LoadState state = LoadState.loading;
  final List<FsEntry> matches = [];
  int scanned = 0;
  String? error;
  bool get done => state == LoadState.ready || state == LoadState.error;

  void _begin() {
    state = LoadState.loading;
    notifyListeners();
  }

  void _addBatch(List<FsEntry> batch) {
    if (batch.isEmpty) return;
    matches.addAll(batch);
    notifyListeners();
  }
}

class SearchService {
  SearchSession? _session;
  bool _cancelled = false;

  bool get active => _session != null;

  /// Starts (or restarts) a search. [root] must be a real directory path.
  SearchSession start({
    required String root,
    required String query,
    required bool showHidden,
    SearchFilter filter = const SearchFilter(),
  }) {
    cancel();
    _cancelled = false;
    final session = SearchSession();
    _session = session;
    session._begin();
    if (filter.contents && query.isNotEmpty) {
      _runRipgrep(session, root, query, showHidden, filter);
    } else {
      _runNameSearch(session, root, query, showHidden, filter);
    }
    return session;
  }

  void cancel() {
    _cancelled = true;
    _session?.dispose();
    _session = null;
  }

  // --- Name search (BFS, batched) -----------------------------------------

  Future<void> _runNameSearch(SearchSession session, String root,
      String query, bool showHidden, SearchFilter filter) async {
    final needle = query.toLowerCase();
    final queue = <String>[root];
    var head = 0;
    try {
      while (head < queue.length) {
        if (_cancelled || session.state == LoadState.error) return;
        final dir = queue[head++];
        final batch = <FsEntry>[];
        try {
          await for (final entity
              in Directory(dir).list(followLinks: false)) {
            if (_cancelled) return;
            session.scanned++;
            final name = _baseName(entity.path);
            if (!showHidden && name.startsWith('.')) continue;
            final matched = needle.isEmpty || name.toLowerCase().contains(needle);
            if (matched) {
              final entry = await _entryFor(entity);
              if (_matchesFilter(entry, filter)) batch.add(entry);
            }
            if (entity is Directory) queue.add(entity.path);
            if (batch.length >= 64) {
              session._addBatch(batch);
              batch.clear();
              await Future<void>.delayed(Duration.zero);
            }
          }
        } catch (_) {
          // Unreadable directory: keep going.
        }
        session._addBatch(batch);
      }
      if (!_cancelled) {
        session.state = LoadState.ready;
        session.notifyListeners();
      }
    } catch (e) {
      if (!_cancelled) {
        session.state = LoadState.error;
        session.error = e.toString();
        session.notifyListeners();
      }
    }
  }

  // --- Contents search via ripgrep ----------------------------------------

  Future<void> _runRipgrep(
      SearchSession session, String root, String query, bool showHidden, SearchFilter filter) async {
    try {
      final args = [
        '-l', '--no-messages', '--line-buffered',
        if (showHidden) '--hidden',
        '--', query, root,
      ];
      final proc = await Process.start('rg', args);
      final batch = <FsEntry>[];
      final subscription = proc.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) async {
        // Line-by-line; each line is a matching file path.
        session.scanned++;
        try {
          final entity = File(line.trim());
          final entry = await _entryFor(entity);
          if (_matchesFilter(entry, filter)) {
            batch.add(entry);
            if (batch.length >= 64) {
              session._addBatch(batch);
              batch.clear();
            }
          }
        } catch (_) {}
      });
      await proc.exitCode;
      await subscription.asFuture<void>();
      session._addBatch(batch);
      if (!_cancelled) {
        session.state = LoadState.ready;
        session.notifyListeners();
      }
    } catch (e) {
      if (!_cancelled) {
        session.state = LoadState.error;
        session.error = 'ripgrep (rg) not available: $e';
        session.notifyListeners();
      }
    }
  }

  bool _matchesFilter(FsEntry e, SearchFilter filter) {
    if (filter.category == 'all') return true;
    switch (filter.category) {
      case 'folder':
        return e.isDir;
      case 'image':
        return e.contentType.startsWith('image/');
      case 'audio':
        return e.contentType.startsWith('audio/');
      case 'video':
        return e.contentType.startsWith('video/');
      case 'document':
        final ct = e.contentType;
        return e.isDir ||
            ct.startsWith('text/') ||
            ct.startsWith('application/') ||
            ct.startsWith('image/');
      default:
        return true;
    }
    // `since` filtering is applied by the caller on resolved dates.
  }

  Future<FsEntry> _entryFor(FileSystemEntity entity) async {
    var kind = EntryKind.file;
    if (entity is Directory) kind = EntryKind.directory;
    if (entity is Link) kind = EntryKind.symlink;
    var entry = FsEntry(path: entity.path, name: _baseName(entity.path), kind: kind);
    try {
      final stat = await entity.stat();
      if (stat.type == FileSystemEntityType.directory) {
        entry = entry.copyWith(kind: EntryKind.directory);
      } else if (entity is Link) {
        entry = entry.copyWith(kind: EntryKind.symlink);
      }
      entry = entry.copyWith(
        size: stat.size,
        modified: stat.modified,
        accessed: stat.accessed,
        created: stat.changed,
        mode: stat.mode,
        contentType: contentTypeOf(entry),
      );
    } catch (_) {
      entry = entry.copyWith(contentType: contentTypeOf(entry));
    }
    return entry;
  }
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}
