//! Root application state: tabs, panes, preferences, clipboard, undo,
//! operations queue and Quick Look. The UI layer reads and calls this; the
//! state layer never imports widgets.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../backend/api_client.dart';
import '../models.dart';
import 'operations.dart';
import 'pane_state.dart';
import 'tab_state.dart';
import 'undo.dart';

/// The in-app clipboard (cut/copy state). Not the system clipboard.
class ClipboardData {
  final List<FsEntry> entries;
  final bool cut;
  ClipboardData(this.entries, this.cut);
}

/// Open Quick Look preview over a pane's entries.
class QuickLookState {
  final PaneState pane;
  int index;

  QuickLookState(this.pane, this.index);

  List<FsEntry> get items => pane.sortedEntries;

  FsEntry? get entry => items.isEmpty ? null : items[index.clamp(0, items.length - 1) as int];

  bool get canPrev => index > 0;
  bool get canNext => index < items.length - 1;

  void prev() {
    if (canPrev) index--;
  }

  void next() {
    if (canNext) index++;
  }
}

class AppState extends ChangeNotifier {
  final BackendClient api;

  late final OperationsQueue ops;
  final UndoStack undo = UndoStack();
  final List<TabState> tabs = <TabState>[];
  int activeTabIndex = 0;

  Prefs prefs = const Prefs();
  List<Place> places = <Place>[];
  List<RecentFolder> recent = <RecentFolder>[];
  String homePath = '/';

  bool paletteOpen = false;
  bool locationMode = false;
  QuickLookState? quickLook;
  ClipboardData? clipboard;

  // UI hooks — populated by the Shell so AppState stays widget-free.
  void Function(OpInfo op)? onOpConflict;
  void Function(OpInfo op)? onOpFinished;
  void Function(String message)? onToast;
  void Function(List<FsEntry> entries)? onShowProperties;
  void Function(FsEntry entry)? onAnalyzeDiskUsage;
  Future<bool> Function(List<FsEntry> entries, bool permanent)? onConfirmTrash;
  void Function()? onOpenPreferences;
  void Function()? onShowShortcuts;
  void Function()? onShowAbout;
  void Function()? onShowCommandRunner;
  void Function()? onShowBatchRename;
  void Function()? onShowSelectMatching;
  void Function()? onNewFolder;
  void Function()? onRenameSelected;
  void Function()? onShowOperations;

  Timer? _configDebounce;
  Timer? _windowDebounce;
  bool _configLoaded = false;

  AppState({required this.api, String? initialPath}) {
    ops = OperationsQueue(
      api: api,
      onConflict: (op) => onOpConflict?.call(op),
      onFinished: (op) => onOpFinished?.call(op),
    );
    final first = PaneState(
      api: api,
      onVisited: recordRecent,
      initialPath: initialPath ?? '/',
    );
    first.onOpenFile = _openWithDefault;
    tabs.add(TabState(id: 'tab-1', firstPane: first));
  }

  // -- accessors ------------------------------------------------------------

  TabState get activeTab => tabs[activeTabIndex];

  PaneState get activePane => activeTab.activePane;

  PaneState? get otherPane => activeTab.otherPane;

  bool get quickLookOpen => quickLook != null;

  // -- init -----------------------------------------------------------------

  Future<void> init() async {
    try {
      final j = await api.getJson('/api/config');
      final config = ConfigData.fromJson(j);
      prefs = config.prefs;
      recent = config.recent;
      _configLoaded = true;
      _applyPrefsToPanes();
    } on ApiException {
      // Backend without a config yet: keep defaults.
    }
    try {
      final j = await api.getJson('/api/places');
      places = (j['places'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(Place.fromJson)
          .toList();
      for (final p in places) {
        if (p.id == 'home') homePath = p.path;
      }
    } on ApiException {
      // Places unavailable: keep defaults.
    }
    // Start at home if we're still at the root.
    if (homePath != '/' && activePane.cwd == '/') {
      await activePane.navigateTo(homePath, pushHistory: false);
    } else {
      await activePane.load();
    }
    notifyListeners();
  }

  // -- tabs -----------------------------------------------------------------

  void newTab({String? path}) {
    final pane = PaneState(
      api: api,
      onVisited: recordRecent,
      initialPath: path ?? activePane.cwd,
    );
    pane.onOpenFile = _openWithDefault;
    pane.showHidden = prefs.showHidden;
    pane.sortKey = prefs.sortKey;
    pane.sortAsc = prefs.sortAsc;
    tabs.add(TabState(id: 'tab-${tabs.length + 1}', firstPane: pane));
    activeTabIndex = tabs.length - 1;
    pane.load();
    notifyListeners();
  }

  void closeTab(int index) {
    if (tabs.length <= 1) return;
    final tab = tabs.removeAt(index);
    tab.dispose();
    if (activeTabIndex >= tabs.length) activeTabIndex = tabs.length - 1;
    notifyListeners();
  }

  void selectTab(int index) {
    if (index < 0 || index >= tabs.length || index == activeTabIndex) return;
    activeTabIndex = index;
    notifyListeners();
  }

  void toggleSplit() {
    activeTab.toggleSplit();
    notifyListeners();
  }

  void focusOtherPane() {
    activeTab.focusOtherPane();
    notifyListeners();
  }

  // -- navigation -----------------------------------------------------------

  void navigate(String path) {
    activePane.navigateTo(path);
  }

  void goBack() => activePane.goBack();

  void goForward() => activePane.goForward();

  void goUp() => activePane.goUp();

  void goHome() {
    if (activePane.cwd != homePath) activePane.navigateTo(homePath);
  }

  void refreshAll() {
    for (final tab in tabs) {
      for (final pane in tab.panes) {
        pane.refresh();
      }
    }
  }

  void refreshActive() => activePane.refresh();

  // -- location bar ---------------------------------------------------------

  void toggleLocationMode() {
    locationMode = !locationMode;
    notifyListeners();
  }

  // -- quick look -----------------------------------------------------------

  void openQuickLook(PaneState pane, int index) {
    quickLook = QuickLookState(pane, index);
    notifyListeners();
  }

  void quickLookPrev() {
    quickLook?.prev();
    notifyListeners();
  }

  void quickLookNext() {
    quickLook?.next();
    notifyListeners();
  }

  void closeQuickLook() {
    quickLook = null;
    notifyListeners();
  }

  void toggleQuickLook() {
    if (quickLookOpen) {
      closeQuickLook();
    } else {
      final pane = activePane;
      final idx = pane.selectedIndex;
      if (idx != null && pane.selectionCount == 1) {
        openQuickLook(pane, idx);
      } else if (pane.entries.isNotEmpty) {
        openQuickLook(pane, 0);
      }
    }
  }

  // -- palette --------------------------------------------------------------

  void openPalette() {
    paletteOpen = true;
    notifyListeners();
  }

  void closePalette() {
    paletteOpen = false;
    notifyListeners();
  }

  // -- prefs ----------------------------------------------------------------

  void updatePrefs(Prefs next) {
    prefs = next;
    _applyPrefsToPanes();
    notifyListeners();
    _scheduleConfigSave();
  }

  void _applyPrefsToPanes() {
    for (final tab in tabs) {
      for (final pane in tab.panes) {
        pane.showHidden = prefs.showHidden;
        pane.sortKey = prefs.sortKey;
        pane.sortAsc = prefs.sortAsc;
      }
    }
  }

  void toggleHidden() {
    updatePrefs(prefs.copyWith(showHidden: !prefs.showHidden));
    refreshAll();
  }

  void toggleViewMode() {
    updatePrefs(prefs.copyWith(
      viewMode: prefs.viewMode == 'grid' ? 'list' : 'grid',
    ));
  }

  void sortBy(String key) {
    updatePrefs(prefs.copyWith(sortKey: key, sortAsc: activePane.sortAsc));
    activePane.setSort(key);
  }

  void zoomIn() => updatePrefs(prefs.copyWith(zoom: (prefs.zoom + 0.25).clamp(0.5, 2.0).toDouble()));

  void zoomOut() => updatePrefs(prefs.copyWith(zoom: (prefs.zoom - 0.25).clamp(0.5, 2.0).toDouble()));

  void zoomReset() => updatePrefs(prefs.copyWith(zoom: 1.0));

  // -- selection shortcuts --------------------------------------------------

  void selectAll() => activePane.selectAll();

  void invertSelection() => activePane.invertSelection();

  // -- file actions ---------------------------------------------------------

  Future<void> openSelected() async {
    final entries = activePane.selectedEntries;
    if (entries.isEmpty) return;
    if (entries.length == 1) {
      await activePane.openEntry(entries.first);
    } else {
      for (final e in entries) {
        if (!e.isDir) _openWithDefault(e);
      }
    }
  }

  void openInNewTab() {
    final entries = activePane.selectedEntries;
    if (entries.isNotEmpty && entries.first.isDir) {
      newTab(path: entries.first.path);
    } else {
      newTab(path: activePane.cwd);
    }
  }

  Future<void> newFolder(String name) async {
    final path = '${activePane.cwd}/${name}';
    try {
      await api.postJson('/api/mkdir', <String, dynamic>{'path': path});
      undo.push(UndoEntry(kind: 'mkdir', dest: path));
      refreshAll();
      toast('Created folder "$name"');
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> renameEntry(FsEntry entry, String newName) async {
    final from = entry.path;
    final to = '${entry.parentPath}/${newName}';
    if (to == from) return;
    try {
      await api.postJson('/api/rename', <String, dynamic>{'from': from, 'to': to});
      undo.push(UndoEntry(kind: 'rename', from: from, to: to));
      refreshAll();
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> trashSelected({bool permanent = false}) async {
    final entries = activePane.selectedEntries;
    if (entries.isEmpty) return;
    final confirm = onConfirmTrash;
    if (confirm != null) {
      final ok = await confirm(entries, permanent);
      if (!ok) return;
    }
    await _deleteEntries(entries, permanent);
  }

  Future<void> _deleteEntries(List<FsEntry> entries, bool permanent) async {
    final sources = entries.map((e) => e.path).toList();
    if (!permanent) {
      undo.push(UndoEntry(kind: 'trash', sources: sources));
    }
    try {
      await ops.start('/api/delete', <String, dynamic>{
        'paths': sources,
        'trash': !permanent,
      });
      activePane.selection.clear();
      activePane.notifyListeners();
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> emptyTrash() async {
    try {
      await ops.start('/api/trash/empty', <String, dynamic>{});
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  // -- clipboard ------------------------------------------------------------

  void copySelection() {
    final entries = activePane.selectedEntries;
    if (entries.isEmpty) return;
    clipboard = ClipboardData(entries, false);
    notifyListeners();
    toast('Copied ${entries.length} item(s)');
  }

  void cutSelection() {
    final entries = activePane.selectedEntries;
    if (entries.isEmpty) return;
    clipboard = ClipboardData(entries, true);
    notifyListeners();
    toast('Cut ${entries.length} item(s)');
  }

  Future<void> paste({String? destDir}) async {
    final clip = clipboard;
    if (clip == null) return;
    final dest = destDir ?? activePane.cwd;
    final sources = clip.entries.map((e) => e.path).toList();
    final names = clip.entries.map((e) => e.name).toList();
    final policy = prefs.conflictPolicy;
    if (clip.cut) {
      undo.push(UndoEntry(kind: 'move', sources: sources, dest: dest, names: names));
      try {
        await ops.start('/api/move', <String, dynamic>{
          'sources': sources,
          'dest': dest,
          'conflict': policy,
        });
      } on ApiException catch (e) {
        toast(e.message);
        return;
      }
      clipboard = null;
    } else {
      undo.push(UndoEntry(kind: 'copy', sources: sources, dest: dest, names: names));
      try {
        await ops.start('/api/copy', <String, dynamic>{
          'sources': sources,
          'dest': dest,
          'conflict': policy,
        });
      } on ApiException catch (e) {
        toast(e.message);
        return;
      }
    }
    notifyListeners();
  }

  /// Copy specific entries into a folder (used by drag & drop).
  Future<void> copyEntriesTo(List<FsEntry> entries, String destDir) async {
    if (entries.isEmpty) return;
    final sources = entries.map((e) => e.path).toList();
    final names = entries.map((e) => e.name).toList();
    undo.push(UndoEntry(kind: 'copy', sources: sources, dest: destDir, names: names));
    try {
      await ops.start('/api/copy', <String, dynamic>{
        'sources': sources,
        'dest': destDir,
        'conflict': prefs.conflictPolicy,
      });
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> copyToOtherPane() async {
    final other = otherPane;
    final entries = activePane.selectedEntries;
    if (other == null || entries.isEmpty) return;
    final dest = other.cwd;
    final sources = entries.map((e) => e.path).toList();
    final names = entries.map((e) => e.name).toList();
    undo.push(UndoEntry(kind: 'copy', sources: sources, dest: dest, names: names));
    try {
      await ops.start('/api/copy', <String, dynamic>{
        'sources': sources,
        'dest': dest,
        'conflict': prefs.conflictPolicy,
      });
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> moveToOtherPane() async {
    final other = otherPane;
    final entries = activePane.selectedEntries;
    if (other == null || entries.isEmpty) return;
    final dest = other.cwd;
    final sources = entries.map((e) => e.path).toList();
    final names = entries.map((e) => e.name).toList();
    undo.push(UndoEntry(kind: 'move', sources: sources, dest: dest, names: names));
    try {
      await ops.start('/api/move', <String, dynamic>{
        'sources': sources,
        'dest': dest,
        'conflict': prefs.conflictPolicy,
      });
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  Future<void> createLink() async {
    final entries = activePane.selectedEntries;
    if (entries.isEmpty) return;
    try {
      await api.postJson('/api/link', <String, dynamic>{
        'path': entries.first.path,
        'destDir': activePane.cwd,
      });
      refreshAll();
    } on ApiException catch (e) {
      toast(e.message);
    }
  }

  // -- undo / redo ----------------------------------------------------------

  Future<void> undo() async {
    final entry = undo.pop();
    if (entry == null) return;
    final ok = await _applyInverse(entry);
    if (ok) {
      undo.pushRedo(entry);
      refreshAll();
    } else {
      undo.push(entry); // failed: put it back
    }
  }

  Future<void> redo() async {
    final entry = undo.popRedo();
    if (entry == null) return;
    final ok = await _applyOriginal(entry);
    if (ok) {
      undo.push(entry);
      refreshAll();
    } else {
      undo.pushRedo(entry);
    }
  }

  Future<bool> _applyInverse(UndoEntry e) async {
    try {
      switch (e.kind) {
        case 'rename':
          await api.postJson('/api/rename', <String, dynamic>{
            'from': e.to,
            'to': e.from,
          });
          return true;
        case 'mkdir':
          await api.postJson('/api/delete', <String, dynamic>{
            'paths': <String>[e.dest],
            'trash': false,
          });
          return true;
        case 'trash':
          await api.postJson('/api/trash/restore', <String, dynamic>{
            'paths': e.sources,
          });
          return true;
        case 'copy':
          await api.postJson('/api/delete', <String, dynamic>{
            'paths': _destPaths(e),
            'trash': false,
          });
          return true;
        case 'move':
          for (var i = 0; i < e.names.length && i < e.sources.length; i++) {
            await api.postJson('/api/rename', <String, dynamic>{
              'from': '${e.dest}/${e.names[i]}',
              'to': e.sources[i],
            });
          }
          return true;
        default:
          return false;
      }
    } on ApiException {
      return false;
    }
  }

  Future<bool> _applyOriginal(UndoEntry e) async {
    try {
      switch (e.kind) {
        case 'rename':
          await api.postJson('/api/rename', <String, dynamic>{
            'from': e.from,
            'to': e.to,
          });
          return true;
        case 'mkdir':
          await api.postJson('/api/mkdir', <String, dynamic>{'path': e.dest});
          return true;
        case 'trash':
          await ops.start('/api/delete', <String, dynamic>{
            'paths': e.sources,
            'trash': true,
          });
          return true;
        case 'copy':
          await ops.start('/api/copy', <String, dynamic>{
            'sources': e.sources,
            'dest': e.dest,
            'conflict': 'skip',
          });
          return true;
        case 'move':
          await ops.start('/api/move', <String, dynamic>{
            'sources': e.sources,
            'dest': e.dest,
            'conflict': 'skip',
          });
          return true;
        default:
          return false;
      }
    } on ApiException {
      return false;
    }
  }

  List<String> _destPaths(UndoEntry e) {
    if (e.names.isNotEmpty) {
      return e.names.map((n) => '${e.dest}/$n').toList();
    }
    return e.sources.map((s) => '${e.dest}/${s.split('/').last}').toList();
  }

  // -- disk usage -----------------------------------------------------------

  void analyzeDiskUsage() {
    final entries = activePane.selectedEntries;
    if (entries.isNotEmpty && entries.first.isDir) {
      onAnalyzeDiskUsage?.call(entries.first);
    } else {
      onAnalyzeDiskUsage?.call(FsEntry(
        name: activePane.cwd.split('/').last,
        path: activePane.cwd,
        isDir: true,
        isSymlink: false,
        size: 0,
        mtime: 0,
        mode: '',
        mime: 'inode/directory',
        hidden: false,
      ));
    }
  }

  void showProperties() {
    final entries = activePane.selectedEntries;
    if (entries.isNotEmpty) onShowProperties?.call(entries);
  }

  // -- misc -----------------------------------------------------------------

  void toast(String message) => onToast?.call(message);

  Future<void> _openWithDefault(FsEntry e) async {
    try {
      await api.postJson('/api/open', <String, dynamic>{'path': e.path});
    } on ApiException catch (err) {
      toast('Cannot open "${e.name}": ${err.message}');
    }
  }

  // -- persistence ----------------------------------------------------------

  void recordRecent(String path) {
    final name = pathLabel(path, homePath);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final existing = recent.indexWhere((r) => r.path == path);
    if (existing >= 0) {
      final r = recent[existing];
      recent[existing] = RecentFolder(
        path: r.path,
        name: r.name,
        visits: r.visits + 1,
        lastVisited: now,
      );
    } else {
      recent.insert(0, RecentFolder(path: path, name: name, visits: 1, lastVisited: now));
      if (recent.length > 60) recent = recent.sublist(0, 60);
    }
    _scheduleConfigSave();
  }

  void recordWindowSize(int width, int height) {
    _windowDebounce?.cancel();
    _windowDebounce = Timer(const Duration(milliseconds: 800), () {
      windowWidth = width;
      windowHeight = height;
      _scheduleConfigSave();
    });
  }

  int? windowWidth;
  int? windowHeight;

  void _scheduleConfigSave() {
    _configDebounce?.cancel();
    _configDebounce = Timer(const Duration(seconds: 1), saveConfig);
  }

  Future<void> saveConfig() async {
    if (!_configLoaded) return;
    try {
      await api.postJson('/api/config', <String, dynamic>{
        'prefs': prefs.toJson(),
        'recent': recent.map((r) => r.toJson()).toList(),
        'window': <String, dynamic>{
          'width': windowWidth,
          'height': windowHeight,
        },
      });
    } on ApiException {
      // Non-fatal.
    }
  }

  String pathLabel(String path, String home) {
    if (path == home) return 'Home';
    if (path == '/') return 'Root';
    var p = path;
    if (p.endsWith('/')) p = p.substring(0, p.length - 1);
    return p.substring(p.lastIndexOf('/') + 1);
  }

  @override
  void dispose() {
    _configDebounce?.cancel();
    _windowDebounce?.cancel();
    ops.dispose();
    for (final tab in tabs) {
      tab.dispose();
    }
    super.dispose();
  }
}
