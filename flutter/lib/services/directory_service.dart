/// Asynchronous, incremental directory listing with live refresh, mirroring
/// `src/services/directory-service.ts` on top of `dart:io`.
///
/// The list is filled in batches so large folders render progressively, and
/// a `Directory.watch` subscription (debounced) triggers reloads when the
/// folder changes on disk.
library mariner.directory_service;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/comparator.dart';
import '../core/format.dart' show contentTypeForName;
import '../core/types.dart';

const _batchSize = 64;

class DirectoryService extends ChangeNotifier {
  String? current;
  LoadState state = LoadState.idle;
  List<FsEntry> entries = [];
  String? error;

  /// Callback fired when the watched directory changed (the pane decides
  /// whether/how to reload — non-null only while a listing is active).
  void Function()? onInvalidated;

  bool _showHidden = false;
  SortKey _sortKey = SortKey.name;
  bool _sortDesc = false;
  int _generation = 0;
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _watchDebounce;
  bool _disposed = false;

  /// Loading [location] (a real directory path) with the given view prefs.
  Future<void> load(String location,
      {required bool showHidden,
      required SortKey sortKey,
      required bool sortDesc}) async {
    _showHidden = showHidden;
    _sortKey = sortKey;
    _sortDesc = sortDesc;
    _generation++;
    final gen = _generation;
    current = location;

    state = LoadState.loading;
    error = null;
    entries = [];
    notifyListeners();

    _startWatch(location, gen);

    try {
      final type = await FileSystemEntity.type(location, followLinks: false);
      if (type != FileSystemEntityType.directory) {
        _fail(gen, 'Not a directory: $location');
        return;
      }
      final collected = <FsEntry>[];
      final batch = <FsEntry>[];
      await for (final entity in Directory(location).list(followLinks: false)) {
        if (_stale(gen)) return;
        batch.add(await _entryFor(entity));
        if (batch.length >= _batchSize) {
          collected.addAll(batch);
          batch.clear();
          // Publish incrementally so huge folders appear progressively.
          _publish(collected);
        }
      }
      if (_stale(gen)) return;
      collected.addAll(batch);
      _sort(collected);
      entries = collected;
      state = LoadState.ready;
      notifyListeners();
    } on FileSystemException catch (e) {
      _fail(gen, e.osError?.message ?? e.message);
    } catch (e) {
      _fail(gen, e.toString());
    }
  }

  void refresh() {
    final loc = current;
    if (loc != null && loc.isNotEmpty) {
      load(loc, showHidden: _showHidden, sortKey: _sortKey, sortDesc: _sortDesc);
    }
  }

  Future<FsEntry> _entryFor(FileSystemEntity entity) async {
    var kind = EntryKind.file;
    if (entity is Directory) {
      kind = EntryKind.directory;
    } else if (entity is Link) {
      kind = EntryKind.symlink;
    }
    var entry = FsEntry(path: entity.path, name: _baseName(entity.path), kind: kind);
    try {
      final stat = await entity.stat();
      // Check the entity type first: stat() follows symlinks.
      if (entity is Link) {
        entry = entry.copyWith(kind: EntryKind.symlink);
      } else if (stat.type == FileSystemEntityType.directory) {
        entry = entry.copyWith(kind: EntryKind.directory);
      } else if (stat.type == FileSystemEntityType.file) {
        entry = entry.copyWith(kind: EntryKind.file);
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

  void _publish(List<FsEntry> collected) {
    final snapshot = List<FsEntry>.of(collected);
    _sort(snapshot);
    entries = snapshot;
    state = LoadState.loading;
    notifyListeners();
  }

  void _sort(List<FsEntry> list) {
    list.removeWhere((e) => !_showHidden && e.isHidden);
    sortEntries(list, _sortKey, _sortDesc);
  }

  void _fail(int gen, String message) {
    if (_stale(gen)) return;
    state = LoadState.error;
    error = message;
    entries = [];
    notifyListeners();
  }

  bool _stale(int gen) => _disposed || gen != _generation;

  void _startWatch(String location, int gen) {
    _watch?.cancel();
    _watchDebounce?.cancel();
    try {
      _watch = Directory(location).watch().listen((event) {
        _watchDebounce?.cancel();
        _watchDebounce = Timer(const Duration(milliseconds: 250), () {
          if (!_stale(gen)) onInvalidated?.call();
        });
      }, onError: (_) {});
    } catch (_) {
      // Watching may fail on some filesystems; listing still works.
    }
  }

  /// Applies changed view prefs without re-reading disk (keeps the current
  /// entries, just re-sorts/filters).
  void applyPrefs({required bool showHidden, required SortKey sortKey, required bool sortDesc}) {
    _showHidden = showHidden;
    _sortKey = sortKey;
    _sortDesc = sortDesc;
    final list = List<FsEntry>.of(entries);
    _sort(list);
    entries = list;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _watch?.cancel();
    _watchDebounce?.cancel();
    super.dispose();
  }
}

String _baseName(String path) {
  if (path == '/') return '/';
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String contentTypeOf(FsEntry entry) {
  if (entry.contentType.isNotEmpty) return entry.contentType;
  return contentTypeForName(entry.name);
}
