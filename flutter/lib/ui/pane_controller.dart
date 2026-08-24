/// Per-pane controller: binds services to state and drives navigation,
/// listing, search, selection, typeahead and view prefs. The UI layer only
/// renders what a pane exposes.
library mariner.pane_controller;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/format.dart' show contentTypeForName;
import '../core/fuzzy_match.dart';
import '../core/glob.dart';
import '../core/navigation.dart';
import '../core/types.dart';
import '../services/archive_service.dart';
import '../services/custom_actions.dart';
import '../services/directory_service.dart';
import '../services/dir_size_service.dart';
import '../services/file_operations.dart';
import '../services/preferences.dart';
import '../services/recent_store.dart';
import '../services/search_service.dart';
import '../services/tags_service.dart';
import '../services/trash_service.dart';

/// Everything a pane needs from the window.
class AppServices {
  AppServices({
    required this.prefs,
    required this.fileOps,
    required this.tags,
    required this.trash,
    required this.recent,
    required this.dirSizes,
    required this.archive,
    required this.customActions,
    required this.partitions,
  });

  final PreferencesService prefs;
  final FileOperations fileOps;
  final TagService tags;
  final TrashService trash;
  final RecentStore recent;
  final DirSizeService dirSizes;
  final ArchiveService archive;
  final CustomActionsService customActions;

  /// Lists mounted partitions (Computer view).
  final Future<List<Partition>> Function() partitions;

  /// Set by the window to implement "open this entry".
  void Function(FsEntry entry)? openEntryOverride;

  /// Resolves paths carrying [tag] (set by the window from TagService).
  List<String> Function(String tag) tagPaths = _noTagPaths;
}

List<String> _noTagPaths(String tag) => [];

class PaneController extends ChangeNotifier {
  PaneController(this.services, {String? startLocation})
      : history = History() {
    dir.onInvalidated = () => reload();
    // Forward listing batches/search updates to pane listeners (the view).
    dir.addListener(() {
      if (location == dir.current) notifyListeners();
    });
    searchService = SearchService();
    final initial = startLocation ?? homePath();
    navigate(initial);
  }

  final AppServices services;
  final History history;

  final DirectoryService dir = DirectoryService();
  late final SearchService searchService;

  SearchSession? searchSession;
  String searchQuery = '';
  SearchFilter searchFilter = const SearchFilter();

  String? location;
  LocationKind kind = LocationKind.directory;

  List<TrashEntry> _trashEntries = [];
  List<FsEntry> _virtualEntries = [];
  List<Partition> _partitions = [];

  final Set<String> selection = {};
  String? focusedPath;
  String typeahead = '';
  Timer? _typeaheadTimer;

  String get caption => locationNameSafe(location);

  LocationKind kindFor(String loc) {
    if (loc == trashUri) return LocationKind.trash;
    if (loc == computerUri) return LocationKind.computer;
    if (loc == recentUri) return LocationKind.recent;
    if (tagFromUri(loc) != null) return LocationKind.tags;
    return LocationKind.directory;
  }

  /// Entries currently shown by this pane.
  List<FsEntry> get entries {
    switch (kind) {
      case LocationKind.trash:
        return [for (final t in _trashEntries) t.toEntry()];
      case LocationKind.recent:
      case LocationKind.tags:
        return _virtualEntries;
      case LocationKind.computer:
        return const [];
      case LocationKind.search:
        return searchSession?.matches ?? const [];
      case LocationKind.directory:
        return searchSession != null
            ? (searchSession?.matches ?? const [])
            : dir.entries;
    }
  }

  LoadState get state {
    if (kind == LocationKind.search) {
      return searchSession?.state ?? LoadState.ready;
    }
    if (kind == LocationKind.computer) return LoadState.ready;
    if (kind == LocationKind.directory && searchSession != null) {
      return searchSession!.state;
    }
    return dir.state;
  }

  String? get error {
    if (kind != LocationKind.directory) return null;
    if (searchSession != null) return searchSession?.error;
    return dir.error;
  }

  bool get searching => searchSession != null;

  /// Current partitions (Computer view).
  List<Partition> get partitions => _partitions;

  /// Current trash entries (Trash view).
  List<TrashEntry> get trashEntries => _trashEntries;

  // --- Navigation ---------------------------------------------------------

  Future<void> navigate(String next) async {
    final prev = location;
    if (next == prev) {
      await reload();
      return;
    }
    history.visit(prev);
    location = next;
    kind = kindFor(next);
    searchSession = null;
    searchQuery = '';
    selection.clear();
    focusedPath = null;
    notifyListeners();
    if (kind == LocationKind.directory) {
      await _loadDirectory(next);
    } else {
      await _loadVirtual();
    }
    if (kind == LocationKind.directory) {
      services.recent.visit(next);
    }
  }

  Future<void> _loadDirectory(String path) async {
    await dir.load(path,
        showHidden: services.prefs.prefs.showHidden,
        sortKey: services.prefs.prefs.sortKey,
        sortDesc: services.prefs.prefs.sortDesc);
    if (location == path) notifyListeners();
  }

  Future<void> _loadVirtual() async {
    switch (kind) {
      case LocationKind.trash:
        _trashEntries = await services.trash.list();
        _virtualEntries = [for (final t in _trashEntries) t.toEntry()];
        break;
      case LocationKind.recent:
        _virtualEntries = services.recent.recentFileEntries();
        break;
      case LocationKind.tags:
        final tag = tagFromUri(location!);
        if (tag != null) {
          _virtualEntries = _entriesForPaths(services.tagPaths(tag));
        }
        break;
      case LocationKind.computer:
        _partitions = await services.partitions();
        break;
      default:
        break;
    }
    notifyListeners();
  }

  Future<void> reload() async {
    if (kind == LocationKind.directory && searchSession != null) {
      await restartSearch();
      return;
    }
    await _loadVirtual();
    if (kind == LocationKind.directory) {
      await _loadDirectory(location!);
    }
  }

  bool goBack() {
    final next = history.goBack(location ?? '');
    if (next == null) return false;
    navigate(next);
    return true;
  }

  bool goForward() {
    final next = history.goForward(location ?? '');
    if (next == null) return false;
    navigate(next);
    return true;
  }

  bool goUp() {
    if (kind != LocationKind.directory) return false;
    final parent = _parent(location!);
    if (parent == location!) return false;
    navigate(parent);
    return true;
  }

  void goHome() => navigate(homePath());

  /// Applies changed view prefs without re-reading disk.
  void applyPrefs() {
    final p = services.prefs.prefs;
    dir.applyPrefs(
        showHidden: p.showHidden, sortKey: p.sortKey, sortDesc: p.sortDesc);
    notifyListeners();
  }

  void setSort(SortKey key) {
    final p = services.prefs.prefs;
    if (p.sortKey == key) {
      p.sortDesc = !p.sortDesc;
    } else {
      p.sortKey = key;
      p.sortDesc = false;
    }
    services.prefs.save();
    applyPrefs();
  }

  // --- Search -------------------------------------------------------------

  void beginSearch() {
    if (kind != LocationKind.directory) return;
    searchQuery = '';
    _startSearch('');
  }

  void updateSearch(String query) {
    searchQuery = query;
    _startSearch(query);
  }

  void endSearch() {
    searchSession = null;
    searchQuery = '';
    notifyListeners();
  }

  void setSearchFilter(SearchFilter filter) {
    searchFilter = filter;
    _startSearch(searchQuery);
  }

  void _startSearch(String query) {
    searchService.cancel();
    final session = searchService.start(
      root: location ?? homePath(),
      query: query,
      showHidden: services.prefs.prefs.showHidden,
      filter: SearchFilter(
        category: searchFilter.category,
        since: searchFilter.since,
        contents: searchFilter.contents,
      ),
    );
    searchSession = session;
    session.addListener(() {
      if (searchSession == session) notifyListeners();
    });
    notifyListeners();
  }

  Future<void> restartSearch() async {
    if (kind == LocationKind.directory) {
      _startSearch(searchQuery);
    }
  }

  // --- Selection & keyboard nav -------------------------------------------

  void selectOnly(FsEntry entry) {
    _selectAction(entry, additive: false, range: false);
  }

  void toggleSelect(FsEntry entry) {
    _selectAction(entry, additive: true, range: false);
  }

  void rangeSelect(FsEntry entry) {
    _selectAction(entry, additive: true, range: true);
  }

  void _selectAction(FsEntry entry, {required bool additive, required bool range}) {
    if (range) {
      final list = entries;
      final anchor = entries.where((e) => e.path == focusedPath).firstOrNull;
      final anchorIdx = anchor == null ? 0 : list.indexOf(anchor);
      final idx = list.indexOf(entry);
      if (anchorIdx < 0 || idx < 0) return;
      selection.clear();
      final lo = anchorIdx < idx ? anchorIdx : idx;
      final hi = anchorIdx < idx ? idx : anchorIdx;
      for (var i = lo; i <= hi; i++) {
        selection.add(list[i].path);
      }
    } else if (additive) {
      if (selection.contains(entry.path)) {
        selection.remove(entry.path);
      } else {
        selection.add(entry.path);
      }
    } else {
      selection.clear();
      selection.add(entry.path);
    }
    focusedPath = entry.path;
    notifyListeners();
  }

  void selectAll() {
    selection.clear();
    selection.addAll([for (final e in entries) e.path]);
    notifyListeners();
  }

  void selectNone() {
    selection.clear();
    notifyListeners();
  }

  void invertSelection() {
    final all = {for (final e in entries) e.path};
    final inverted = all.difference(selection);
    selection
      ..clear()
      ..addAll(inverted);
    notifyListeners();
  }

  void selectByGlob(String pattern) {
    final matcher = globMatcher(pattern);
    selection.clear();
    selection.addAll([for (final e in entries) if (matcher(e.name)) e.path]);
    notifyListeners();
  }

  void moveFocus(int delta) {
    final list = entries;
    if (list.isEmpty) return;
    var idx = list.indexWhere((e) => e.path == focusedPath);
    idx = idx < 0 ? 0 : (idx + delta).clamp(0, list.length - 1).toInt();
    focusedPath = list[idx].path;
    if (selection.isEmpty) selection.add(list[idx].path);
    notifyListeners();
  }

  /// Entry for focusedPath (keyboard cursor).
  FsEntry? get focusedEntry {
    for (final e in entries) {
      if (e.path == focusedPath) return e;
    }
    return null;
  }

  /// Open [entry] (double-click / Enter): folders navigate, files launch.
  void activate(FsEntry entry) {
    if (entry.isDir) {
      navigate(entry.path);
    } else {
      final open = services.openEntryOverride;
      if (open != null) {
        open(entry);
      }
      services.recent.openFile(entry.path);
    }
  }

  List<FsEntry> selectedEntries() =>
      [for (final e in entries) if (selection.contains(e.path)) e];

  // --- Typeahead ----------------------------------------------------------

  /// Feeds one character to type-to-select (fuzzy, typo-tolerant). Returns
  /// true when the char was consumed.
  bool typeaheadAdd(String ch) {
    final query = '$typeahead$ch';
    typeahead = query;
    _selectBestFuzzy(query);
    _typeaheadTimer?.cancel();
    _typeaheadTimer = Timer(const Duration(seconds: 1), () {
      typeahead = '';
      notifyListeners();
    });
    notifyListeners();
    return true;
  }

  void _selectBestFuzzy(String query) {
    FuzzyMatch? best;
    FsEntry? bestEntry;
    for (final e in entries) {
      final m = fuzzyMatch(query, e.name,
          const FuzzyOptions(maxTypos: 1, ignoreTail: true));
      if (m != null && (best == null || m.score > best.score)) {
        best = m;
        bestEntry = e;
      }
    }
    if (bestEntry != null) {
      selection
        ..clear()
        ..add(bestEntry.path);
      focusedPath = bestEntry.path;
    }
  }

  // --- Misc ---------------------------------------------------------------

  /// Stats a set of paths into entries (tag view).
  List<FsEntry> _entriesForPaths(List<String> paths) {
    final out = <FsEntry>[];
    for (final path in paths) {
      try {
        final type = FileSystemEntity.typeSync(path, followLinks: false);
        if (type == FileSystemEntityType.notFound) continue;
        final stat = FileStat.statSync(path);
        out.add(FsEntry(
          path: path,
          name: _baseNameOf(path),
          kind: type == FileSystemEntityType.directory
              ? EntryKind.directory
              : type == FileSystemEntityType.link
                  ? EntryKind.symlink
                  : EntryKind.file,
          size: stat.size,
          modified: stat.modified,
          mode: stat.mode,
          contentType: contentTypeForName(path),
        ));
      } catch (_) {}
    }
    return out;
  }

  /// Selection summary bytes (files only).
  int get selectedBytes {
    var total = 0;
    for (final e in entries) {
      if (selection.contains(e.path) && !e.isDir) total += e.size;
    }
    return total;
  }

  @override
  void dispose() {
    _typeaheadTimer?.cancel();
    searchService.cancel();
    dir.dispose();
    super.dispose();
  }
}

String homePath() => Platform.environment['HOME'] ??
    (Platform.isWindows
        ? Platform.environment['USERPROFILE'] ?? ''
        : Directory.current.path);

String _baseNameOf(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}



String locationNameSafe(String? location) {
  if (location == null) return '';
  if (location == trashUri) return 'Trash';
  if (location == computerUri) return 'Computer';
  if (location == recentUri) return 'Recent';
  final tag = tagFromUri(location);
  if (tag != null) return tag;
  final idx = location.lastIndexOf(Platform.pathSeparator);
  return idx < 0 || idx == location.length - 1 ? location : location.substring(idx + 1);
}

String _parent(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? path : path.substring(0, idx);
}
