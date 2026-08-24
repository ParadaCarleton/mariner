//! Per-pane state: current directory, entries, selection, history, type-ahead
//! and search. One [PaneState] per pane (a tab hosts 1–2 panes).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../backend/api_client.dart';
import '../core/fuzzy.dart';
import '../core/glob.dart';
import '../models.dart';
import 'history.dart';

typedef VisitedCallback = void Function(String path);

class PaneState extends ChangeNotifier {
  final BackendClient api;
  final VisitedCallback onVisited;

  PaneState({required this.api, required this.onVisited, String? initialPath})
      : cwd = initialPath ?? '/';

  // -- navigation -----------------------------------------------------------

  String cwd;
  final History history = History();

  // -- listing --------------------------------------------------------------

  List<FsEntry> entries = <FsEntry>[];
  bool loading = true;
  String? error;
  int freeBytes = 0;
  int totalBytes = 0;

  // -- sort / visibility ----------------------------------------------------

  String sortKey = 'name'; // name | size | type | modified
  bool sortAsc = true;
  bool showHidden = false;

  // -- selection ------------------------------------------------------------

  final Set<String> selection = <String>{};
  int? anchorIndex;

  // -- type-ahead -----------------------------------------------------------

  String typeaheadQuery = '';
  Timer? _typeaheadTimer;
  int _typeaheadIndex = -1;

  // -- search ---------------------------------------------------------------

  bool searching = false;
  String searchQuery = '';
  List<SearchMatch> searchResults = <SearchMatch>[];
  bool searchTruncated = false;
  bool searchContents = false;
  bool _searchingNow = false;
  int _searchGeneration = 0;
  Timer? _searchDebounce;

  // -- lifecycle ------------------------------------------------------------

  @override
  void dispose() {
    _typeaheadTimer?.cancel();
    _searchDebounce?.cancel();
    super.dispose();
  }

  // -- listing --------------------------------------------------------------

  List<FsEntry> get sortedEntries {
    final list = List<FsEntry>.of(entries);
    list.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      int cmp;
      switch (sortKey) {
        case 'size':
          cmp = a.size.compareTo(b.size);
        case 'type':
          cmp = a.mime.compareTo(b.mime);
          if (cmp == 0) cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case 'modified':
          cmp = a.mtime.compareTo(b.mtime);
        default:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return sortAsc ? cmp : -cmp;
    });
    return list;
  }

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final j = await api.getJson('/api/list', {
        'path': cwd,
        'hidden': showHidden ? '1' : '0',
        'sort': sortKey,
        'asc': sortAsc ? '1' : '0',
      });
      entries = (j['entries'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(FsEntry.fromJson)
          .toList();
      freeBytes = j['freeBytes'] is num ? (j['freeBytes'] as num).toInt() : 0;
      totalBytes = j['totalBytes'] is num ? (j['totalBytes'] as num).toInt() : 0;
      // Prune selection of entries that no longer exist.
      final paths = entries.map((e) => e.path).toSet();
      selection.removeWhere((p) => !paths.contains(p));
      if (selection.isNotEmpty && anchorIndex != null) {
        anchorIndex = entries.indexWhere((e) => e.path == selection.first);
      }
    } on ApiException catch (e) {
      error = e.message;
      entries = <FsEntry>[];
    } catch (e) {
      error = e.toString();
      entries = <FsEntry>[];
    }
    loading = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    if (searching) {
      await runSearch(searchQuery);
    } else {
      await load();
    }
  }

  // -- navigation -----------------------------------------------------------

  Future<void> navigateTo(String path, {bool pushHistory = true}) async {
    if (path == cwd) return;
    if (pushHistory) {
      history.push(cwd);
      history.clearForward();
    }
    cwd = path;
    selection.clear();
    anchorIndex = null;
    typeaheadClear();
    searching = false;
    searchQuery = '';
    searchResults = <SearchMatch>[];
    onVisited(path);
    await load();
  }

  void goBack() {
    final prev = history.back();
    if (prev == null) return;
    selection.clear();
    cwd = prev;
    onVisited(prev);
    load();
  }

  void goForward() {
    final next = history.forward();
    if (next == null) return;
    selection.clear();
    cwd = next;
    onVisited(next);
    load();
  }

  bool get canGoBack => history.canGoBack;
  bool get canGoForward => history.canGoForward;

  Future<void> goUp() async {
    final parent = _parentOf(cwd);
    if (parent == cwd) return;
    await navigateTo(parent);
  }

  static String _parentOf(String path) {
    var p = path;
    while (p.endsWith('/') && p.length > 1) {
      p = p.substring(0, p.length - 1);
    }
    final i = p.lastIndexOf('/');
    if (i <= 0) return '/';
    return p.substring(0, i);
  }

  // -- sort / hidden --------------------------------------------------------

  void setSort(String key) {
    if (sortKey == key) {
      sortAsc = !sortAsc;
    } else {
      sortKey = key;
      sortAsc = true;
    }
    notifyListeners();
  }

  void toggleHidden() {
    showHidden = !showHidden;
    notifyListeners();
    load();
  }

  // -- selection ------------------------------------------------------------

  bool isSelected(String path) => selection.contains(path);

  List<FsEntry> get selectedEntries {
    final sorted = sortedEntries;
    return sorted.where((e) => selection.contains(e.path)).toList();
  }

  int get selectionCount => selection.length;

  int? get selectedIndex {
    final sorted = sortedEntries;
    for (var i = 0; i < sorted.length; i++) {
      if (selection.contains(sorted[i].path)) return i;
    }
    return null;
  }

  void selectOnly(String path, {int? index}) {
    selection.clear();
    selection.add(path);
    anchorIndex = index ?? sortedEntries.indexWhere((e) => e.path == path);
    typeaheadClear();
    notifyListeners();
  }

  void toggleSelect(String path, {int? index}) {
    if (!selection.remove(path)) {
      selection.add(path);
    }
    anchorIndex = index ?? sortedEntries.indexWhere((e) => e.path == path);
    typeaheadClear();
    notifyListeners();
  }

  /// Select a contiguous range from [anchorIndex] to [index] (shift+click).
  void selectRange(int index) {
    final sorted = sortedEntries;
    if (anchorIndex == null || sorted.isEmpty) return;
    final from = anchorIndex!.clamp(0, sorted.length - 1) as int;
    final to = index.clamp(0, sorted.length - 1) as int;
    selection.clear();
    for (var i = from; i <= to; i++) {
      selection.add(sorted[i].path);
    }
    notifyListeners();
  }

  void selectAll() {
    selection
      ..clear()
      ..addAll(sortedEntries.map((e) => e.path));
    notifyListeners();
  }

  void invertSelection() {
    final all = sortedEntries.map((e) => e.path).toSet();
    final keep = all.difference(selection);
    selection
      ..clear()
      ..addAll(keep);
    notifyListeners();
  }

  /// Select entries whose name matches a glob pattern.
  void selectMatching(String pattern) {
    selection.clear();
    for (final e in sortedEntries) {
      if (globMatch(pattern, e.name)) {
        selection.add(e.path);
      }
    }
    notifyListeners();
  }

  void clearSelection() {
    if (selection.isEmpty) return;
    selection.clear();
    anchorIndex = null;
    notifyListeners();
  }

  /// Keyboard-driven selection move (arrows). Returns the new index or null.
  int? moveSelection(int delta, {int? gridColumns}) {
    final sorted = sortedEntries;
    if (sorted.isEmpty) return null;
    final current = selectedIndex ?? -1;
    var next = current < 0 ? 0 : current + delta;
    if (gridColumns != null && gridColumns > 1) {
      // Keep the same column when moving up/down.
      final col = current < 0 ? 0 : current % gridColumns;
      if (delta.abs() == gridColumns) {
        next = current + delta;
      } else if (delta == 1) {
        next = ((current ~/ gridColumns) + 1) * gridColumns + col;
      } else if (delta == -1) {
        next = ((current ~/ gridColumns) - 1) * gridColumns + col;
      }
    }
    next = next.clamp(0, sorted.length - 1) as int;
    selection
      ..clear()
      ..add(sorted[next].path);
    anchorIndex = next;
    typeaheadClear();
    notifyListeners();
    return next;
  }

  // -- type-ahead -----------------------------------------------------------

  FsEntry? get typeaheadMatch {
    if (typeaheadQuery.isEmpty || _typeaheadIndex < 0) return null;
    final sorted = sortedEntries;
    if (_typeaheadIndex >= sorted.length) return null;
    return sorted[_typeaheadIndex];
  }

  void typeaheadChar(String ch) {
    typeaheadQuery += ch;
    _typeaheadTimer?.cancel();
    _typeaheadTimer = Timer(const Duration(milliseconds: 1500), typeaheadClear);
    _rankTypeahead();
    notifyListeners();
  }

  void typeaheadClear() {
    if (typeaheadQuery.isEmpty && _typeaheadIndex < 0) return;
    typeaheadQuery = '';
    _typeaheadIndex = -1;
    _typeaheadTimer?.cancel();
    notifyListeners();
  }

  void _rankTypeahead() {
    final sorted = sortedEntries;
    var best = -1;
    var bestScore = 0.0;
    for (var i = 0; i < sorted.length; i++) {
      final score = fuzzyScore(typeaheadQuery, sorted[i].name);
      if (score > bestScore) {
        bestScore = score;
        best = i;
      }
    }
    _typeaheadIndex = best;
  }

  /// Open the type-ahead match (Enter). Returns the entry or null.
  FsEntry? openTypeahead() {
    final match = typeaheadMatch;
    typeaheadClear();
    return match;
  }

  // -- search ---------------------------------------------------------------

  void startSearch(String q) {
    searching = true;
    searchQuery = q;
    selection.clear();
    notifyListeners();
    _debounceSearch();
  }

  void toggleSearchContents() {
    searchContents = !searchContents;
    _debounceSearch();
  }

  void cancelSearch() {
    _searchDebounce?.cancel();
    _searchGeneration++;
    searching = false;
    searchQuery = '';
    searchResults = <SearchMatch>[];
    searchTruncated = false;
    notifyListeners();
    load();
  }

  void _debounceSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      runSearch(searchQuery);
    });
  }

  Future<void> runSearch(String q) async {
    searchQuery = q;
    if (!searching) {
      searching = true;
      notifyListeners();
    }
    if (q.trim().isEmpty) {
      searchResults = <SearchMatch>[];
      searchTruncated = false;
      _searchingNow = false;
      notifyListeners();
      return;
    }
    _searchingNow = true;
    notifyListeners();
    final gen = ++_searchGeneration;
    try {
      final j = await api.getJson('/api/search', {
        'path': cwd,
        'q': q,
        'contents': searchContents ? '1' : '0',
        'hidden': showHidden ? '1' : '0',
        'limit': '500',
      });
      if (gen != _searchGeneration) return; // stale
      searchResults = (j['matches'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(SearchMatch.fromJson)
          .toList();
      searchTruncated = j['truncated'] == true;
    } on ApiException catch (e) {
      if (gen != _searchGeneration) return;
      error = e.message;
    } catch (e) {
      if (gen != _searchGeneration) return;
      error = e.toString();
    }
    _searchingNow = false;
    notifyListeners();
  }

  bool get searchingNow => _searchingNow;

  void openSearchResult(SearchMatch m) {
    if (m.entry.isDir) {
      navigateTo(m.entry.path);
    } else {
      onOpenFile(m.entry);
    }
  }

  // -- file opening ---------------------------------------------------------

  /// Hook set by AppState: open a file with the default app.
  Future<void> Function(FsEntry entry)? onOpenFile;

  Future<void> openEntry(FsEntry e) async {
    if (e.isDir) {
      await navigateTo(e.path);
    } else {
      final open = onOpenFile;
      if (open != null) await open(e);
    }
  }
}
