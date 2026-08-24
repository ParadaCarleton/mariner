/// Main window shell: header/toolbar, tab strip, sidebar, panes, operations
/// queue, command panel, keyboard shortcuts and all window actions —
/// mirroring `src/window.ts` + `src/toolbar.ts` + `src/accels.ts`.
library mariner.app_window;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/drives.dart' show mountedPartitions;
import '../core/format.dart' show resolveLocation;
import '../core/types.dart';
import '../services/archive_service.dart';
import '../services/custom_actions.dart';
import '../services/dir_size_service.dart';
import '../services/file_operations.dart';
import '../services/launcher.dart';
import '../services/places_service.dart';
import '../services/preferences.dart';
import '../services/recent_store.dart';
import '../services/search_service.dart' show SearchFilter;
import '../services/tags_service.dart';
import '../services/trash_service.dart';
import '../services/undo_service.dart';
import 'command_palette.dart';
import 'dialogs.dart';
import 'directory_view.dart';
import 'disk_usage.dart';
import 'pane_controller.dart';
import 'pathbar.dart';
import 'quick_look.dart';
import 'sidebar.dart';

/// One tab: a primary pane plus an optional split pane.
class _Category {
  const _Category(this.id, this.label);
  final String id;
  final String label;
}

class TabEntry {
  TabEntry(this.id, PaneController primary) : primaryPane = primary;

  final int id;
  PaneController primaryPane;
  PaneController? secondaryPane;
  int activePaneIndex = 0;

  bool get split => secondaryPane != null;

  PaneController get activePane =>
      activePaneIndex == 1 ? (secondaryPane ?? primaryPane) : primaryPane;

  void dispose() {
    primaryPane.dispose();
    secondaryPane?.dispose();
  }
}

class AppWindow extends StatefulWidget {
  const AppWindow({super.key, this.startPath});

  final String? startPath;

  @override
  State<AppWindow> createState() => AppWindowState();
}

class AppWindowState extends State<AppWindow> {
  late final PreferencesService prefs;
  late final TagService tags;
  late final RecentStore recent;
  late final DirSizeService dirSizes;
  late final UndoService undo;
  late final TrashService trash;
  late final FileOperations fileOps;
  late final ArchiveService archive;
  late final CustomActionsService customActions;
  late final AppServices services;

  final List<TabEntry> _tabs = [];
  int _activeTab = 0;
  int _tabCounter = 0;
  int _sidebarToken = 0;

  final FocusNode _rootFocus = FocusNode(debugLabel: 'mariner-root');

  bool _locationOpen = false;
  final TextEditingController _locationController = TextEditingController();
  final FocusNode _locationFocus = FocusNode();

  bool _searchOpen = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _searchDebounce;
  String _searchCategory = 'all';
  bool _searchContents = false;

  String _commandTitle = '';
  final List<String> _commandLines = [];
  final ScrollController _commandScroll = ScrollController();
  Process? _commandProcess;
  bool _commandOpen = false;

  bool _dialogOpen = false;

  TabEntry get activeTab => _tabs[_activeTab];

  @override
  void initState() {
    super.initState();
    prefs = PreferencesService();
    tags = TagService();
    recent = RecentStore();
    dirSizes = DirSizeService(prefs);
    undo = UndoService();
    trash = TrashService();
    fileOps = FileOperations(undo);
    archive = ArchiveService();
    customActions = CustomActionsService();
    services = AppServices(
      prefs: prefs,
      fileOps: fileOps,
      tags: tags,
      trash: trash,
      recent: recent,
      dirSizes: dirSizes,
      archive: archive,
      customActions: customActions,
      partitions: mountedPartitions,
    );
    services.openEntryOverride = (entry) => openWithDefault(entry.path);
    services.tagPaths = (tag) => tags.pathsForTag(tag);
    fileOps.addListener(() {
      if (mounted) setState(() {});
    });
    undo.addListener(() {
      if (mounted) setState(() {});
    });
    _newTab(startLocation: widget.startPath);
  }

  /// Pushes pane notifications up so the header/tab strip stay current.
  void _hookPane(PaneController pane) {
    pane.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _locationController.dispose();
    _searchController.dispose();
    _searchDebounce?.cancel();
    _commandProcess?.kill();
    for (final tab in _tabs) {
      tab.dispose();
    }
    super.dispose();
  }

  // --- Tabs ---------------------------------------------------------------

  void _newTab({String? startLocation}) {
    final pane = PaneController(services,
        startLocation:
            startLocation ?? (_tabs.isEmpty ? null : activePaneSafeLocation()));
    _hookPane(pane);
    final tab = TabEntry(_tabCounter++, pane);
    if (mounted) {
      setState(() {
        _tabs.add(tab);
        _activeTab = _tabs.length - 1;
      });
    } else {
      _tabs.add(tab);
      _activeTab = _tabs.length - 1;
    }
    _refocusRoot();
  }

  String activePaneSafeLocation() {
    final loc = activeTab.activePane.location;
    return (loc == null || loc.isEmpty) ? homePath() : loc;
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs[index];
    setState(() {
      _tabs.removeAt(index);
      tab.dispose();
      if (_tabs.isEmpty) {
        final pane = PaneController(services);
        _hookPane(pane);
        _tabs.add(TabEntry(_tabCounter++, pane));
        _activeTab = 0;
      } else {
        if (_activeTab >= _tabs.length) _activeTab = _tabs.length - 1;
        if (index < _activeTab) _activeTab--;
      }
    });
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    setState(() => _activeTab = index);
    _refocusRoot();
  }

  // --- Keyboard -----------------------------------------------------------

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final ctrl = pressed.contains(LogicalKeyboardKey.controlLeft) ||
        pressed.contains(LogicalKeyboardKey.controlRight);
    final meta = pressed.contains(LogicalKeyboardKey.metaLeft) ||
        pressed.contains(LogicalKeyboardKey.metaRight);
    final alt = pressed.contains(LogicalKeyboardKey.altLeft) ||
        pressed.contains(LogicalKeyboardKey.altRight);
    final shift = pressed.contains(LogicalKeyboardKey.shiftLeft) ||
        pressed.contains(LogicalKeyboardKey.shiftRight);

    if (ctrl || meta) {
      return _runCtrlKey(key, shift, alt) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (alt) {
      return _runAltKey(key, shift) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (shift && key == LogicalKeyboardKey.delete) {
      _actionDeletePermanent();
      return KeyEventResult.handled;
    }
    switch (key) {
      case LogicalKeyboardKey.f2:
        _actionRename();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f3:
        _actionToggleSplit();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f5:
        _actionReload();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f6:
        _actionFocusOtherPane();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.delete:
        _actionTrash();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        return _actionEscape();
      case LogicalKeyboardKey.enter:
        final e = activePanePane().focusedEntry;
        if (e != null) activePanePane().activate(e);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        activePanePane().moveFocus(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        activePanePane().moveFocus(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.space:
        _actionQuickLook();
        return KeyEventResult.handled;
      default:
        break;
    }
    // Type-to-select: consume printable characters when no text field owns
    // the keyboard (TextFields handle their own keys before we see them).
    if (event is KeyDownEvent && !ctrl && !alt && !meta) {
      final ch = event.character;
      if (ch != null &&
          ch.isNotEmpty &&
          ch.trim().isNotEmpty &&
          ch.codeUnitAt(0) >= 32) {
        activePanePane().typeaheadAdd(ch);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  bool _runCtrlKey(LogicalKeyboardKey key, bool shift, bool alt) {
    if (key == LogicalKeyboardKey.keyL && !shift) {
      _openLocation();
    } else if (key == LogicalKeyboardKey.keyF && !shift) {
      _openSearch();
    } else if (key == LogicalKeyboardKey.keyB && !shift) {
      _openSearch();
    } else if (key == LogicalKeyboardKey.keyP && !shift) {
      _actionPalette();
    } else if (key == LogicalKeyboardKey.keyR && !shift) {
      _actionReload();
    } else if (key == LogicalKeyboardKey.keyA && !shift) {
      activePanePane().selectAll();
    } else if (key == LogicalKeyboardKey.keyS && !shift) {
      _actionSelectPattern();
    } else if (key == LogicalKeyboardKey.keyI && !shift) {
      _actionProperties();
    } else if (key == LogicalKeyboardKey.comma && !shift) {
      _actionPreferences();
    } else if (key == LogicalKeyboardKey.slash && !shift) {
      showShortcutsDialog(context);
    } else if (key == LogicalKeyboardKey.keyQ && !shift) {
      _actionQuit();
    } else if (key == LogicalKeyboardKey.keyT && !shift) {
      _newTab();
    } else if (key == LogicalKeyboardKey.keyN && shift) {
      _actionNewFolder();
    } else if (key == LogicalKeyboardKey.keyN && !shift) {
      _newTab();
    } else if (key == LogicalKeyboardKey.keyW && !shift) {
      _closeTab(_activeTab);
    } else if (key == LogicalKeyboardKey.keyC && shift) {
      _actionCopyToOtherPane();
    } else if (key == LogicalKeyboardKey.keyX && shift) {
      _actionMoveToOtherPane();
    } else if (key == LogicalKeyboardKey.keyC && !shift) {
      _actionCopy();
    } else if (key == LogicalKeyboardKey.keyX && !shift) {
      _actionCut();
    } else if (key == LogicalKeyboardKey.keyV && !shift) {
      _actionPaste();
    } else if (key == LogicalKeyboardKey.keyZ && shift) {
      _actionRedo();
    } else if (key == LogicalKeyboardKey.keyZ && !shift) {
      _actionUndo();
    } else if (key == LogicalKeyboardKey.keyH && !shift) {
      _actionToggleHidden();
    } else if (key == LogicalKeyboardKey.keyD && !shift) {
      _actionAddBookmark();
    } else if (key == LogicalKeyboardKey.keyM && !shift) {
      _actionCreateLink();
    } else if (key == LogicalKeyboardKey.digit1 && !shift) {
      _actionSetViewMode(ViewMode.grid);
    } else if (key == LogicalKeyboardKey.digit2 && !shift) {
      _actionSetViewMode(ViewMode.list);
    } else if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      _actionZoom(1);
    } else if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      _actionZoom(-1);
    } else if (key == LogicalKeyboardKey.digit0 && !shift) {
      _actionZoomReset();
    } else {
      return false;
    }
    return true;
  }

  bool _runAltKey(LogicalKeyboardKey key, bool shift) {
    switch (key) {
      case LogicalKeyboardKey.arrowLeft:
        activePanePane().goBack();
        return true;
      case LogicalKeyboardKey.arrowRight:
        activePanePane().goForward();
        return true;
      case LogicalKeyboardKey.arrowUp:
        activePanePane().goUp();
        return true;
      case LogicalKeyboardKey.keyU:
        activePanePane().goUp();
        return true;
      case LogicalKeyboardKey.home:
        activePanePane().goHome();
        return true;
      case LogicalKeyboardKey.keyW:
        _actionFocusOtherPane();
        return true;
      default:
        return false;
    }
  }

  KeyEventResult _actionEscape() {
    if (_commandOpen) {
      setState(() => _commandOpen = false);
      _commandProcess?.kill();
      return KeyEventResult.handled;
    }
    if (_searchOpen) {
      _closeSearch();
      return KeyEventResult.handled;
    }
    if (_locationOpen) {
      setState(() => _locationOpen = false);
      _refocusRoot();
      return KeyEventResult.handled;
    }
    if (activePanePane().selection.isNotEmpty) {
      activePanePane().selectNone();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  PaneController activePanePane() => activeTab.activePane;

  // --- Actions ------------------------------------------------------------

  void _actionReload() => activePanePane().reload();

  void _actionToggleSplit() {
    final tab = activeTab;
    setState(() {
      if (tab.secondaryPane == null) {
        final pane = PaneController(services,
            startLocation: tab.primaryPane.location ?? homePath());
        _hookPane(pane);
        tab.secondaryPane = pane;
        tab.activePaneIndex = 1;
      } else {
        tab.secondaryPane?.dispose();
        tab.secondaryPane = null;
        tab.activePaneIndex = 0;
      }
    });
    _refocusRoot();
  }

  void _actionFocusOtherPane() {
    final tab = activeTab;
    if (tab.secondaryPane == null) return;
    setState(() => tab.activePaneIndex = 1 - tab.activePaneIndex);
    _refocusRoot();
  }

  void _actionPalette() {
    if (_dialogOpen) return;
    _showDialog(() async {
      final result = await showCommandPalette(
        context,
        items: _paletteItems(),
        folders: recent.rankedFolders(),
      );
      if (result != null) _runPaletteItem(result);
    });
  }

  List<PaletteItem> _paletteItems() => [
        const PaletteItem(id: 'go-home', label: 'Go to Home', icon: Icons.home_outlined, hint: 'Alt+Home'),
        PaletteItem(id: 'navigate:${activePaneSafeLocation()}', label: 'Reload', icon: Icons.refresh, hint: 'Ctrl+R'),
        const PaletteItem(id: 'new-tab', label: 'New tab', icon: Icons.add, hint: 'Ctrl+T'),
        const PaletteItem(id: 'toggle-split', label: 'Toggle split view', icon: Icons.vertical_split, hint: 'F3'),
        const PaletteItem(id: 'focus-other-pane', label: 'Focus other pane', icon: Icons.swap_horiz, hint: 'F6'),
        const PaletteItem(id: 'search', label: 'Search…', icon: Icons.search, hint: 'Ctrl+F'),
        const PaletteItem(id: 'location', label: 'Go to location…', icon: Icons.edit_location_alt_outlined, hint: 'Ctrl+L'),
        const PaletteItem(id: 'new-folder', label: 'New folder', icon: Icons.create_new_folder_outlined, hint: 'Ctrl+Shift+N'),
        const PaletteItem(id: 'rename', label: 'Rename', icon: Icons.edit_outlined, hint: 'F2'),
        const PaletteItem(id: 'view-grid', label: 'Grid view', icon: Icons.grid_view, hint: 'Ctrl+1'),
        const PaletteItem(id: 'view-list', label: 'List view', icon: Icons.view_list, hint: 'Ctrl+2'),
        const PaletteItem(id: 'show-hidden', label: 'Toggle hidden files', icon: Icons.visibility_outlined, hint: 'Ctrl+H'),
        const PaletteItem(id: 'undo', label: 'Undo', icon: Icons.undo, hint: 'Ctrl+Z'),
        const PaletteItem(id: 'redo', label: 'Redo', icon: Icons.redo, hint: 'Ctrl+Shift+Z'),
        const PaletteItem(id: 'preferences', label: 'Preferences', icon: Icons.settings_outlined, hint: 'Ctrl+,'),
        const PaletteItem(id: 'shortcuts', label: 'Keyboard shortcuts', icon: Icons.keyboard_outlined, hint: 'Ctrl+?'),
        const PaletteItem(id: 'about', label: 'About Mariner', icon: Icons.info_outline),
      ];

  void _runPaletteItem(String id) {
    if (id == 'go-home') {
      activePanePane().goHome();
    } else if (id == 'new-tab') {
      _newTab();
    } else if (id == 'toggle-split') {
      _actionToggleSplit();
    } else if (id == 'focus-other-pane') {
      _actionFocusOtherPane();
    } else if (id == 'search') {
      _openSearch();
    } else if (id == 'location') {
      _openLocation();
    } else if (id.startsWith('folder:')) {
      activePanePane().navigate(id.substring(7));
    } else if (id.startsWith('navigate:')) {
      _actionReload();
    } else {
      switch (id) {
        case 'new-folder':
          _actionNewFolder();
        case 'rename':
          _actionRename();
        case 'view-grid':
          _actionSetViewMode(ViewMode.grid);
        case 'view-list':
          _actionSetViewMode(ViewMode.list);
        case 'show-hidden':
          _actionToggleHidden();
        case 'undo':
          _actionUndo();
        case 'redo':
          _actionRedo();
        case 'preferences':
          _actionPreferences();
        case 'shortcuts':
          showShortcutsDialog(context);
        case 'about':
          showAboutDialog(context);
        default:
          break;
      }
    }
  }

  void _openLocation() {
    setState(() {
      _locationOpen = true;
      _searchOpen = false;
      _locationController.text = activePanePane().location ?? '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _locationFocus.requestFocus();
      _locationController.selection = TextSelection(
          baseOffset: 0, extentOffset: _locationController.text.length);
    });
  }

  void _openSearch() {
    setState(() {
      _searchOpen = true;
      _locationOpen = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchFocus.requestFocus();
    });
    activePanePane().beginSearch();
  }

  void _closeSearch() {
    setState(() => _searchOpen = false);
    activePanePane().endSearch();
    _refocusRoot();
  }

  void _actionNewFolder() async {
    final pane = activePanePane();
    if (pane.kind != LocationKind.directory) return;
    final name = await promptText(context, title: 'New folder');
    if (name == null || name.trim().isEmpty) return;
    await fileOps.newFolder(pane.location!, name.trim());
    pane.reload();
  }

  void _actionRename() async {
    final pane = activePanePane();
    final selection = pane.selectedEntries();
    if (selection.isEmpty) return;
    if (selection.length > 1) {
      final names = await batchRenameDialog(context, selection);
      if (names == null) return;
      for (var i = 0; i < selection.length; i++) {
        await fileOps.rename(selection[i].path, names[i]);
      }
    } else {
      final name = await promptText(context,
          title: 'Rename', initial: selection.first.name);
      if (name == null || name.trim().isEmpty || name == selection.first.name) {
        return;
      }
      await fileOps.rename(selection.first.path, name.trim());
    }
    pane.reload();
  }

  void _actionTrash() {
    final pane = activePanePane();
    final selection = pane.selectedEntries();
    if (selection.isEmpty) return;
    fileOps.trashFiles([for (final e in selection) e.path]).then((_) {
      pane.reload();
    });
  }

  void _actionDeletePermanent() async {
    final pane = activePanePane();
    final selection = pane.selectedEntries();
    if (selection.isEmpty) return;
    final ok = await confirmDialog(context,
        title: 'Delete permanently',
        message: 'Delete ${selection.length == 1 ? '"${selection.first.name}"' : '${selection.length} items'} permanently? '
            'This cannot be undone.',
        confirmLabel: 'Delete',
        destructive: true);
    if (!ok) return;
    fileOps.deleteFiles([for (final e in selection) e.path]).then((_) {
      pane.reload();
    });
  }

  void _actionCopy() {
    final pane = activePanePane();
    final paths = [for (final e in pane.selectedEntries()) e.path];
    if (paths.isEmpty) return;
    _clipboardPaths = paths;
    _clipboardCut = false;
    Clipboard.setData(ClipboardData(
        text: paths.map((p) => Uri.file(p).toString()).join('\n')));
    _toast('Copied ${paths.length} item${paths.length == 1 ? '' : 's'}');
  }

  void _actionCut() {
    final pane = activePanePane();
    final paths = [for (final e in pane.selectedEntries()) e.path];
    if (paths.isEmpty) return;
    _clipboardPaths = paths;
    _clipboardCut = true;
    Clipboard.setData(ClipboardData(
        text: paths.map((p) => Uri.file(p).toString()).join('\n')));
    _toast('Cut ${paths.length} item${paths.length == 1 ? '' : 's'}');
  }

  Future<void> _actionPaste() async {
    final pane = activePanePane();
    if (pane.kind != LocationKind.directory) return;
    var paths = _clipboardPaths;
    if (paths.isEmpty) {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text ?? '';
      paths = [
        for (final line in text.split('\n'))
          if (line.startsWith('file://')) Uri.decodeFull(line.substring(7))
      ];
    }
    if (paths.isEmpty) return;
    final cut = _clipboardCut;
    await fileOps.copyFiles(paths, pane.location!, cut: cut);
    if (cut) _clipboardPaths = [];
    pane.reload();
  }

  List<String> _clipboardPaths = [];
  bool _clipboardCut = false;

  void _actionCopyToOtherPane() {
    final tab = activeTab;
    final other = tab.activePaneIndex == 0 ? tab.secondaryPane : tab.primaryPane;
    final source = tab.activePane;
    if (other == null || other.kind != LocationKind.directory) return;
    final paths = [for (final e in source.selectedEntries()) e.path];
    if (paths.isEmpty) return;
    fileOps.copyFiles(paths, other.location!);
    other.reload();
  }

  void _actionMoveToOtherPane() {
    final tab = activeTab;
    final other = tab.activePaneIndex == 0 ? tab.secondaryPane : tab.primaryPane;
    final source = tab.activePane;
    if (other == null || other.kind != LocationKind.directory) return;
    final paths = [for (final e in source.selectedEntries()) e.path];
    if (paths.isEmpty) return;
    fileOps.copyFiles(paths, other.location!, cut: true);
    source.reload();
    other.reload();
  }

  void _actionUndo() async {
    await undo.undo();
    _reloadPanes();
    _toast('Undo');
  }

  void _actionRedo() async {
    await undo.redo();
    _reloadPanes();
    _toast('Redo');
  }

  void _actionToggleHidden() {
    prefs.update((p) => p.showHidden = !p.showHidden);
    _applyPrefsToPanes();
  }

  void _actionSetViewMode(ViewMode mode) {
    prefs.update((p) => p.viewMode = mode);
    _applyPrefsToPanes();
  }

  void _actionZoom(int delta) {
    prefs.update((p) {
      p.iconSize = (p.iconSize + delta * 16).clamp(32, 128).toInt();
    });
    _applyPrefsToPanes();
  }

  void _actionZoomReset() {
    prefs.update((p) => p.iconSize = 64);
    _applyPrefsToPanes();
  }

  void _actionProperties() {
    final selection = activePanePane().selectedEntries();
    if (selection.isEmpty) return;
    showProperties(context, selection, services);
  }

  void _actionPreferences() async {
    await showPreferences(context, services,
        onChanged: () => _applyPrefsToPanes());
    setState(() => _sidebarToken++);
  }

  void _actionQuit() => SystemNavigator.pop();

  void _actionAddBookmark() {
    final loc = activePanePane().location;
    if (loc == null || loc.isEmpty) return;
    if (addBookmark(loc)) {
      setState(() => _sidebarToken++);
      _toast('Bookmark added');
    }
  }

  void _actionCreateLink() {
    final pane = activePanePane();
    if (pane.kind != LocationKind.directory) return;
    final paths = [for (final e in pane.selectedEntries()) e.path];
    if (paths.isEmpty) return;
    fileOps.createLink(paths, pane.location!).then((_) => pane.reload());
  }

  void _actionSelectPattern() async {
    final pattern = await promptText(context,
        title: 'Select items matching',
        message: 'Glob pattern, e.g. *.png or *2014*');
    if (pattern == null || pattern.trim().isEmpty) return;
    activePanePane().selectByGlob(pattern.trim());
  }

  void _actionQuickLook() {
    final pane = activePanePane();
    final entries = pane.entries;
    if (entries.isEmpty || _dialogOpen) return;
    final focused = pane.focusedEntry;
    final index = focused == null ? 0 : entries.indexOf(focused);
    _showDialog(() => showQuickLook(context, entries, index < 0 ? 0 : index));
  }

  void _actionAnalyzeDiskUsage(FsEntry entry) {
    _showDialog(() => showDiskUsage(context, entry.path));
  }

  void _actionCompress(List<FsEntry> selection) async {
    final pane = activePanePane();
    if (selection.isEmpty || pane.kind != LocationKind.directory) return;
    final result = await compressDialog(context, selection);
    if (result == null) return;
    final archivePath =
        '${pane.location}/${result.name}.${result.format}';
    await archive.compress(
        [for (final e in selection) e.path], archivePath, fileOps);
    pane.reload();
  }

  void _actionExtract(FsEntry archiveEntry) {
    final pane = activePanePane();
    if (pane.kind != LocationKind.directory) return;
    archive.extract(archiveEntry.path, pane.location!, fileOps).then((_) {
      pane.reload();
    });
  }

  void _runCustomAction(CustomAction action, List<FsEntry> selection) {
    final pane = activePanePane();
    final names = <String>[];
    setState(() {
      _commandOpen = true;
      _commandTitle = action.label;
      _commandLines.clear();
    });
    customActions.run(action, selection, pane.location ?? '/',
        onOutput: (line) async {
      if (!mounted) return;
      setState(() {
        names.add(line);
        if (_commandLines.length > 500) _commandLines.removeAt(0);
        _commandLines.add(line);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_commandScroll.hasClients) {
          _commandScroll.jumpTo(_commandScroll.position.maxScrollExtent);
        }
      });
    }, onExit: (code) {
      if (mounted) {
        setState(() => _commandTitle =
            '${action.label} — exited with code $code');
      }
      pane.reload();
    });
  }

  void _submitLocation(String text) {
    setState(() => _locationOpen = false);
    _refocusRoot();
    final pane = activePanePane();
    final cwd = pane.location ?? homePath();
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (trimmed.startsWith('!!')) {
      final cmd = trimmed.substring(2).trim();
      if (cmd.isEmpty) {
        openTerminal(cwd, prefs.prefs.terminal);
      } else {
        runInTerminal(cwd, cmd, prefs.prefs.terminal);
      }
      return;
    }
    if (trimmed.startsWith('!')) {
      _runShellCommand(trimmed.substring(1).trim(), cwd);
      return;
    }
    pane.navigate(resolveLocation(trimmed, cwd));
  }

  void _runShellCommand(String command, String cwd) {
    if (command.isEmpty) return;
    setState(() {
      _commandOpen = true;
      _commandTitle = command;
      _commandLines.clear();
    });
    launcherRunShell(command, cwd, (line) {
      if (!mounted) return;
      setState(() {
        if (_commandLines.length > 500) _commandLines.removeAt(0);
        _commandLines.add(line);
      });
    }).then((process) {
      _commandProcess = process;
      process.exitCode.then((code) {
        if (mounted) {
          setState(() => _commandTitle = '$command — exited with code $code');
        }
        activePanePane().reload();
      });
    }).catchError((e) {
      if (mounted) {
        setState(() => _commandLines.add('Error: $e'));
      }
    });
  }

  void _openLocationBar() => _openLocation();

  void _applyPrefsToPanes() {
    for (final tab in _tabs) {
      tab.primaryPane.applyPrefs();
      tab.secondaryPane?.applyPrefs();
    }
    setState(() {});
  }

  void _reloadPanes() {
    for (final tab in _tabs) {
      tab.primaryPane.reload();
      tab.secondaryPane?.reload();
    }
  }

  void _refocusRoot() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _rootFocus.requestFocus();
    });
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ));
  }

  /// Runs [body] guarding against overlapping dialogs.
  Future<void> _showDialog(Future<void> Function() body) async {
    if (_dialogOpen) return;
    _dialogOpen = true;
    try {
      await body();
    } finally {
      _dialogOpen = false;
      _refocusRoot();
    }
  }

  // --- Menus --------------------------------------------------------------

  void _showEntryMenu(FsEntry entry, Offset position) {
    final pane = activePanePane();
    final selection = pane.selectedEntries();
    final entries = selection.contains(entry.path) && selection.isNotEmpty
        ? selection
        : [entry];
    final isDir = entries.length == 1 && entries.first.isDir;
    final isArchive =
        entries.length == 1 && isArchiveName(entries.first.name);
    final isImage = entries.length == 1 &&
        entries.first.contentType.startsWith('image/');
    final inTrash = pane.kind == LocationKind.trash;

    final items = <PopupMenuEntry<String>>[
      const PopupMenuItem(value: 'open', child: _menuRow(Icons.open_in_new, 'Open')),
      PopupMenuItem(
          value: 'open-with',
          child: _menuRow(Icons.apps_outlined, 'Open With…')),
      if (isDir)
        const PopupMenuItem(
            value: 'open-new-tab',
            child: _menuRow(Icons.add, 'Open in New Tab')),
      const PopupMenuDivider(),
      const PopupMenuItem(value: 'cut', child: _menuRow(Icons.content_cut, 'Cut')),
      const PopupMenuItem(
          value: 'copy', child: _menuRow(Icons.content_copy, 'Copy')),
      if (!inTrash)
        const PopupMenuItem(
            value: 'paste', child: _menuRow(Icons.content_paste, 'Paste')),
      const PopupMenuDivider(),
      const PopupMenuItem(
          value: 'rename', child: _menuRow(Icons.edit_outlined, 'Rename…')),
      if (!inTrash && entries.length > 1)
        const PopupMenuItem(
            value: 'batch-rename',
            child: _menuRow(Icons.drive_file_rename_outline, 'Batch Rename…')),
      if (!inTrash)
        const PopupMenuItem(
            value: 'compress',
            child: _menuRow(Icons.archive_outlined, 'Compress…')),
      if (isArchive)
        const PopupMenuItem(
            value: 'extract',
            child: _menuRow(Icons.unarchive_outlined, 'Extract Here')),
      if (isDir)
        const PopupMenuItem(
            value: 'analyze',
            child: _menuRow(Icons.data_usage, 'Analyze Disk Usage')),
      if (!inTrash)
        const PopupMenuItem(
            value: 'create-link',
            child: _menuRow(Icons.link, 'Create Link')),
      if (isImage)
        const PopupMenuItem(
            value: 'wallpaper',
            child: _menuRow(Icons.wallpaper, 'Set as Wallpaper')),
      if (isDir)
        const PopupMenuItem(
            value: 'terminal',
            child: _menuRow(Icons.terminal, 'Open in Terminal')),
      if (pane.kind == LocationKind.directory && prefs.prefs.tagsEnabled)
        const PopupMenuItem(
            value: 'tags', child: _menuRow(Icons.label_outline, 'Tags')),
      for (final action in customActions.load())
        if (action.appliesTo(entries))
          PopupMenuItem(
            value: 'custom:${action.label}',
            child: _menuRow(Icons.bolt_outlined, action.label),
          ),
      const PopupMenuDivider(),
      const PopupMenuItem(
          value: 'properties',
          child: _menuRow(Icons.info_outline, 'Properties')),
      if (inTrash) ...[
        const PopupMenuItem(
            value: 'restore',
            child: _menuRow(Icons.restore, 'Restore')),
        const PopupMenuItem(
            value: 'delete-forever',
            child: _menuRow(Icons.delete_forever_outlined, 'Delete Permanently')),
      ] else ...[
        const PopupMenuItem(
            value: 'trash', child: _menuRow(Icons.delete_outline, 'Move to Trash')),
        const PopupMenuItem(
            value: 'delete',
            child: _menuRow(Icons.delete_forever_outlined, 'Delete…')),
      ],
    ];

    _showMenu(context, position, items, (value) async {
      if (value == null) return;
      if (value.startsWith('custom:')) {
        final action = customActions
            .load()
            .where((a) => a.label == value.substring(7))
            .firstOrNull;
        if (action != null) _runCustomAction(action, entries);
        return;
      }
      switch (value) {
        case 'open':
          pane.activate(entries.first);
        case 'open-with':
          _actionOpenWith(entries.first);
        case 'open-new-tab':
          _newTab(startLocation: entries.first.path);
        case 'cut':
          _actionCut();
        case 'copy':
          _actionCopy();
        case 'paste':
          _actionPaste();
        case 'rename':
          _actionRename();
        case 'batch-rename':
          _actionRename();
        case 'compress':
          _actionCompress(entries);
        case 'extract':
          _actionExtract(entries.first);
        case 'analyze':
          _actionAnalyzeDiskUsage(entries.first);
        case 'create-link':
          _actionCreateLink();
        case 'wallpaper':
          setWallpaper(entries.first.path);
        case 'terminal':
          openTerminal(entries.first.path, prefs.prefs.terminal);
        case 'tags':
          _showTagMenu(entries, position);
        case 'properties':
          _actionProperties();
        case 'restore':
          final trashEntry = _trashEntryFor(entries.first);
          if (trashEntry != null) {
            fileOps.restoreTrash(trashEntry).then((_) => pane.reload());
          }
        case 'delete-forever':
          _actionDeletePermanent();
        case 'trash':
          _actionTrash();
        case 'delete':
          _actionDeletePermanent();
        default:
          break;
      }
    });
  }

  void _showBackgroundMenu(Offset position) {
    final pane = activePanePane();
    final inTrash = pane.kind == LocationKind.trash;
    final items = <PopupMenuEntry<String>>[
      if (pane.kind == LocationKind.directory) ...[
        const PopupMenuItem(
            value: 'new-folder',
            child: _menuRow(Icons.create_new_folder_outlined, 'New Folder…')),
        const PopupMenuItem(
            value: 'paste',
            child: _menuRow(Icons.content_paste, 'Paste')),
        const PopupMenuItem(
            value: 'bookmark',
            child: _menuRow(Icons.bookmark_add_outlined, 'Add to Bookmarks')),
        const PopupMenuItem(
            value: 'terminal',
            child: _menuRow(Icons.terminal, 'Open in Terminal')),
      ],
      if (inTrash)
        const PopupMenuItem(
            value: 'empty-trash',
            child: _menuRow(Icons.delete_sweep_outlined, 'Empty Trash')),
      if (pane.kind == LocationKind.directory) ...[
        const PopupMenuDivider(),
        const PopupMenuItem(
            value: 'reload',
            child: _menuRow(Icons.refresh, 'Reload')),
        const PopupMenuItem(
            value: 'properties',
            child: _menuRow(Icons.info_outline, 'Properties')),
      ],
    ];
    if (items.isEmpty) return;
    _showMenu(context, position, items, (value) async {
      switch (value) {
        case 'new-folder':
          _actionNewFolder();
        case 'paste':
          _actionPaste();
        case 'bookmark':
          _actionAddBookmark();
        case 'terminal':
          openTerminal(pane.location ?? homePath(), prefs.prefs.terminal);
        case 'empty-trash':
          if (await confirmDialog(context,
              title: 'Empty trash',
              message: 'Permanently delete all items in the trash?',
              confirmLabel: 'Empty',
              destructive: true)) {
            fileOps.emptyTrash().then((_) => pane.reload());
          }
        case 'reload':
          _actionReload();
        case 'properties':
          showProperties(context, [], services);
        default:
          break;
      }
    });
  }

  void _showSidebarMenu(Place place, Offset position) {
    final items = <PopupMenuEntry<String>>[
      if (place.location == trashUri)
        const PopupMenuItem(
            value: 'empty-trash',
            child: _menuRow(Icons.delete_sweep_outlined, 'Empty Trash')),
      if (place.bookmark)
        const PopupMenuItem(
            value: 'remove-bookmark',
            child: _menuRow(Icons.bookmark_remove_outlined, 'Remove Bookmark')),
      const PopupMenuItem(
          value: 'open-new-tab',
          child: _menuRow(Icons.add, 'Open in New Tab')),
    ];
    _showMenu(context, position, items, (value) {
      switch (value) {
        case 'empty-trash':
          fileOps.emptyTrash().then((_) {
            _reloadPanes();
          });
        case 'remove-bookmark':
          removeBookmark(place.location);
          setState(() => _sidebarToken++);
        case 'open-new-tab':
          _newTab(startLocation: place.location);
        default:
          break;
      }
    });
  }

  void _showTagMenu(List<FsEntry> entries, Offset position) {
    final tags = tags.allTags();
    final items = <PopupMenuEntry<String>>[
      for (final tag in tags)
        PopupMenuItem(
          value: 'tag:$tag',
          child: _menuRow(Icons.label_outline,
              tags.tagsFor(entries.first.path).contains(tag)
                  ? '✓ $tag'
                  : tag),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem(
          value: 'new-tag', child: _menuRow(Icons.add, 'New Tag…')),
      const PopupMenuItem(
          value: 'clear-tags', child: _menuRow(Icons.label_off_outlined, 'Remove Tags')),
    ];
    _showMenu(context, position, items, (value) async {
      if (value == null) return;
      if (value == 'new-tag') {
        final name = await promptText(context,
            title: 'New tag',
            message: 'Tag name (shown in the sidebar and context menus)');
        if (name == null || name.trim().isEmpty) return;
        for (final e in entries) {
          tags.setTag(e.path, name.trim());
        }
      } else if (value == 'clear-tags') {
        for (final e in entries) {
          tags.removeAllTags(e.path);
        }
      } else if (value.startsWith('tag:')) {
        final tag = value.substring(4);
        for (final e in entries) {
          if (tags.tagsFor(e.path).contains(tag)) {
            tags.removeTag(e.path, tag);
          } else {
            tags.setTag(e.path, tag);
          }
        }
      }
      setState(() => _sidebarToken++);
    });
  }

  void _actionOpenWith(FsEntry entry) {
    showOpenWithDialog(context, entry.path);
  }

  TrashEntry? _trashEntryFor(FsEntry entry) {
    for (final t in activePanePane().trashEntries) {
      if (t.trashPath == entry.path) return t;
    }
    return null;
  }

  // --- Header / toolbar ---------------------------------------------------

  Widget _header(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pane = activePanePane();
    return Material(
      color: scheme.surfaceContainerLow,
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Back (Alt+Left)',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => pane.goBack(),
            ),
            IconButton(
              tooltip: 'Forward (Alt+Right)',
              icon: const Icon(Icons.arrow_forward),
              onPressed: () => pane.goForward(),
            ),
            IconButton(
              tooltip: 'Up (Alt+Up)',
              icon: const Icon(Icons.arrow_upward),
              onPressed: () => pane.goUp(),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _locationOpen
                  ? TextField(
                      focusNode: _locationFocus,
                      controller: _locationController,
                      decoration: const InputDecoration(
                        hintText: 'Path — or !command',
                        border: InputBorder.none,
                        isDense: true,
                      ),
                      onSubmitted: _submitLocation,
                      onTap: () {
                        // no-op: keep focus
                      },
                    )
                  : PathBar(
                      pane: pane,
                      onNavigate: (loc) => pane.navigate(loc),
                    ),
            ),
            if (_searchOpen)
              SizedBox(
                width: 260,
                child: TextField(
                  focusNode: _searchFocus,
                  controller: _searchController,
                  decoration: const InputDecoration(
                    hintText: 'Search…',
                    border: InputBorder.none,
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                  onChanged: (v) {
                    _searchDebounce?.cancel();
                    _searchDebounce = Timer(
                        const Duration(milliseconds: 250),
                        () => activePanePane().updateSearch(v));
                  },
                ),
              ),
            if (_searchOpen)
              IconButton(
                tooltip: 'Search options',
                icon: const Icon(Icons.tune, size: 18),
                onPressed: () => _showSearchFilterMenu(context),
              ),
            if (_searchOpen)
              IconButton(
                tooltip: 'Close search (Esc)',
                icon: const Icon(Icons.close, size: 18),
                onPressed: _closeSearch,
              )
            else
              IconButton(
                tooltip: 'Search (Ctrl+F)',
                icon: const Icon(Icons.search, size: 18),
                onPressed: _openSearch,
              ),
            IconButton(
              tooltip: 'Split view (F3)',
              icon: Icon(
                activeTab.split ? Icons.vertical_split : Icons.splitscreen,
                size: 18,
              ),
              onPressed: _actionToggleSplit,
            ),
            IconButton(
              tooltip: 'View options',
              icon: const Icon(Icons.view_agenda_outlined, size: 18),
              onPressed: () => _showViewMenu(context),
            ),
            IconButton(
              tooltip: 'Menu',
              icon: const Icon(Icons.more_vert, size: 18),
              onPressed: () => _showOverflowMenu(context),
            ),
          ],
        ),
      ),
    );
  }

  void _showSearchFilterMenu(BuildContext context) {
    final categories = <_Category>[
      _Category('all', 'Everything'),
      _Category('folder', 'Folders'),
      _Category('document', 'Documents'),
      _Category('image', 'Images'),
      _Category('audio', 'Audio'),
      _Category('video', 'Video'),
    ];
    final items = <PopupMenuEntry<String>>[
      PopupMenuItem(
        value: 'contents:on',
        child: _menuRow(Icons.text_fields,
            'Content search (ripgrep)${_searchContents ? ' — on' : ''}'),
      ),
      const PopupMenuDivider(),
      for (final category in categories)
        PopupMenuItem(
          value: 'cat:${category.id}',
          child: _menuRow(
            Icons.filter_alt_outlined,
            category.label +
                (_searchCategory == category.id ? ' — selected' : ''),
          ),
        ),
    ];
    _showMenu(context, _menuButtonPosition(context), items, (value) {
      if (value == null) return;
      if (value == 'contents:on') {
        _searchContents = !_searchContents;
      } else if (value.startsWith('cat:')) {
        _searchCategory = value.substring(4);
      }
      activePanePane().setSearchFilter(SearchFilter(
        category: _searchCategory,
        since: 0,
        contents: _searchContents,
      ));
    });
  }

  void _showViewMenu(BuildContext context) {
    final p = prefs.prefs;
    final items = <PopupMenuEntry<String>>[
      PopupMenuItem(
        value: 'view:grid',
        child: _menuRow(Icons.grid_view,
            'Grid${p.viewMode == ViewMode.grid ? ' ✓' : ''}'),
      ),
      PopupMenuItem(
        value: 'view:list',
        child: _menuRow(Icons.view_list,
            'List${p.viewMode == ViewMode.list ? ' ✓' : ''}'),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'sort:name',
        child: _menuRow(Icons.sort_by_alpha, 'Sort by Name'),
      ),
      PopupMenuItem(
        value: 'sort:size',
        child: _menuRow(Icons.sort, 'Sort by Size'),
      ),
      PopupMenuItem(
        value: 'sort:type',
        child: _menuRow(Icons.sort, 'Sort by Type'),
      ),
      PopupMenuItem(
        value: 'sort:modified',
        child: _menuRow(Icons.update, 'Sort by Modified'),
      ),
      PopupMenuItem(
        value: 'sort:desc',
        child: _menuRow(p.sortDesc ? Icons.arrow_downward : Icons.arrow_upward,
            p.sortDesc ? 'Descending ✓' : 'Descending'),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'hidden',
        child: _menuRow(Icons.visibility_outlined,
            'Show Hidden${p.showHidden ? ' ✓' : ''}'),
      ),
      const PopupMenuItem(
          value: 'zoom-in', child: _menuRow(Icons.zoom_in, 'Zoom In')),
      const PopupMenuItem(
          value: 'zoom-out', child: _menuRow(Icons.zoom_out, 'Zoom Out')),
      const PopupMenuItem(
          value: 'zoom-reset', child: _menuRow(Icons.crop_original, 'Reset Zoom')),
    ];
    _showMenu(context, _menuButtonPosition(context), items, (value) {
      switch (value) {
        case 'view:grid':
          _actionSetViewMode(ViewMode.grid);
        case 'view:list':
          _actionSetViewMode(ViewMode.list);
        case 'sort:name':
          activePanePane().setSort(SortKey.name);
        case 'sort:size':
          activePanePane().setSort(SortKey.size);
        case 'sort:type':
          activePanePane().setSort(SortKey.type);
        case 'sort:modified':
          activePanePane().setSort(SortKey.modified);
        case 'sort:desc':
          prefs.update((p) => p.sortDesc = !p.sortDesc);
          _applyPrefsToPanes();
        case 'hidden':
          _actionToggleHidden();
        case 'zoom-in':
          _actionZoom(1);
        case 'zoom-out':
          _actionZoom(-1);
        case 'zoom-reset':
          _actionZoomReset();
        default:
          break;
      }
    });
  }

  void _showOverflowMenu(BuildContext context) {
    final items = <PopupMenuEntry<String>>[
      const PopupMenuItem(
          value: 'preferences', child: _menuRow(Icons.settings_outlined, 'Preferences')),
      const PopupMenuItem(
          value: 'shortcuts', child: _menuRow(Icons.keyboard_outlined, 'Keyboard Shortcuts')),
      const PopupMenuItem(
          value: 'about', child: _menuRow(Icons.info_outline, 'About Mariner')),
    ];
    _showMenu(context, _menuButtonPosition(context), items, (value) {
      switch (value) {
        case 'preferences':
          _actionPreferences();
        case 'shortcuts':
          showShortcutsDialog(context);
        case 'about':
          showAboutDialog(context);
        default:
          break;
      }
    });
  }

  Offset _menuButtonPosition(BuildContext context) {
    final box = context.findRenderObject();
    final screen = MediaQuery.sizeOf(context);
    if (box is RenderBox) {
      return box.localToGlobal(Offset(screen.width - 40, 20));
    }
    return const Offset(100, 40);
  }

  void _showMenu(BuildContext context, Offset position, List<PopupMenuEntry<String>> items,
      void Function(String?) onSelected) {
    showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(position.dx, position.dy, 0, 0),
        Offset.zero & MediaQuery.sizeOf(context),
      ),
      items: items,
    ).then(onSelected);
  }

  Widget _menuRow(IconData icon, String label) {
    return Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
      ],
    );
  }

  // --- Layout -------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      focusNode: _rootFocus,
      autofocus: true,
      onKeyEvent: _onKeyEvent,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Column(
          children: [
            _header(context),
            _tabStrip(scheme),
            const Divider(height: 1),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Sidebar(
                    services: services,
                    currentLocation: activePanePane().location,
                    onNavigate: (loc) => activePanePane().navigate(loc),
                    onContext: _showSidebarMenu,
                    reloadToken: _sidebarToken,
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: _panes(scheme)),
                ],
              ),
            ),
            if (_commandOpen) _commandPanel(scheme),
            _operationsBar(scheme),
          ],
        ),
      ),
    );
  }

  Widget _tabStrip(ColorScheme scheme) {
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < _tabs.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Material(
                      color: i == _activeTab
                          ? scheme.secondaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => _selectTab(i),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 10, right: 4),
                          child: Row(
                            children: [
                              Text(
                                _tabTitle(_tabs[i]),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: i == _activeTab
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 14,
                                icon: const Icon(Icons.close),
                                onPressed: () => _closeTab(i),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            iconSize: 16,
            tooltip: 'New tab (Ctrl+T)',
            icon: const Icon(Icons.add),
            onPressed: _newTab,
          ),
        ],
      ),
    );
  }

  String _tabTitle(TabEntry tab) {
    final base = locationNameSafeFor(tab.primaryPane.location);
    return tab.split ? '$base ⊞' : base;
  }

  Widget _panes(ColorScheme scheme) {
    final tab = activeTab;
    final primary = DirectoryView(
      key: ValueKey('pane-${tab.id}-0'),
      pane: tab.primaryPane,
      paneId: '${tab.id}-0',
      onEntryMenu: _showEntryMenu,
      onBackgroundMenu: _showBackgroundMenu,
      onDrop: (payload) => _onDrop(payload, tab.primaryPane),
    );
    if (tab.split && tab.secondaryPane != null) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  right: BorderSide(
                    color: tab.activePaneIndex == 0
                        ? scheme.primary
                        : Colors.transparent,
                    width: 2,
                  ),
                ),
              ),
              child: primary,
            ),
          ),
          Expanded(
            child: DirectoryView(
              key: ValueKey('pane-${tab.id}-1'),
              pane: tab.secondaryPane!,
              paneId: '${tab.id}-1',
              onEntryMenu: (e, p) {
                setState(() => tab.activePaneIndex = 1);
                _showEntryMenu(e, p);
              },
              onBackgroundMenu: (p) {
                setState(() => tab.activePaneIndex = 1);
                _showBackgroundMenu(p);
              },
              onDrop: (payload) => _onDrop(payload, tab.secondaryPane!),
            ),
          ),
        ],
      );
    }
    return primary;
  }

  void _onDrop(DragPayload payload, PaneController target) {
    final source = payload.sourcePaneId;
    final currentId = '${activeTab.id}-${activeTab.activePaneIndex}';
    // Ignore drops from the same pane.
    if (source == currentId && identical(target, activePanePane())) return;
    if (source == currentId) {
      // Same tab, other pane: move.
      if (target.kind != LocationKind.directory) return;
      fileOps.copyFiles(payload.paths, target.location!, cut: true).then((_) {
        activePanePane().reload();
        target.reload();
      });
      return;
    }
    final srcPane = _paneForId(source);
    if (srcPane != null) {
      // Cross-tab drop: copy.
      if (target.kind != LocationKind.directory) return;
      fileOps.copyFiles(payload.paths, target.location!).then((_) {
        target.reload();
        _toast('Copied ${payload.paths.length} item(s)');
      });
    }
  }

  PaneController? _paneForId(String id) {
    for (final tab in _tabs) {
      if ('${tab.id}-0' == id) return tab.primaryPane;
      if (tab.secondaryPane != null && '${tab.id}-1' == id) {
        return tab.secondaryPane;
      }
    }
    return null;
  }

  Widget _commandPanel(ColorScheme scheme) {
    return Container(
      height: 180,
      color: scheme.surfaceContainerLow,
      child: Column(
        children: [
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: scheme.surfaceContainerHighest,
            child: Row(
              children: [
                Expanded(
                  child: Text(_commandTitle,
                      style: const TextStyle(fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  tooltip: 'Kill',
                  icon: const Icon(Icons.stop_circle_outlined),
                  onPressed: () {
                    _commandProcess?.kill();
                  },
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 14,
                  tooltip: 'Close (Esc)',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _commandProcess?.kill();
                    setState(() => _commandOpen = false);
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _commandScroll,
              padding: const EdgeInsets.all(8),
              itemCount: _commandLines.length,
              itemBuilder: (context, index) => Text(
                _commandLines[index],
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _operationsBar(ColorScheme scheme) {
    final visible = fileOps.ops.where((op) => op.status != OpStatus.done).toList();
    if (visible.isEmpty && fileOps.ops.isEmpty) return const SizedBox.shrink();
    return Container(
      height: 56,
      color: scheme.surfaceContainerLow,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final op in fileOps.ops)
                  Container(
                    width: 260,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(op.title,
                                  style: const TextStyle(fontSize: 11),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 4),
                              _opProgress(op),
                            ],
                          ),
                        ),
                        if (op.status == OpStatus.running)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 14,
                            tooltip: 'Cancel',
                            icon: const Icon(Icons.close),
                            onPressed: op.cancel,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: fileOps.clearFinished,
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Widget _opProgress(FileOp op) {
    if (op.status == OpStatus.error) {
      return Text(op.error ?? 'Error',
          style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.error));
    }
    if (op.status == OpStatus.cancelled) {
      return const Text('Cancelled', style: TextStyle(fontSize: 10));
    }
    return SizedBox(
      height: 4,
      child: op.progress == null
          ? const LinearProgressIndicator()
          : LinearProgressIndicator(value: op.progress),
    );
  }
}

/// Utility wrappers (kept in this file so imports stay local).
String locationNameSafeFor(String? location) {
  if (location == null) return '';
  if (location == trashUri) return 'Trash';
  if (location == computerUri) return 'Computer';
  if (location == recentUri) return 'Recent';
  final tag = tagFromUri(location);
  if (tag != null) return tag;
  final idx = location.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? location : location.substring(idx + 1);
}

bool isArchiveName(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.zip') ||
      lower.endsWith('.tar') ||
      lower.endsWith('.tar.gz') ||
      lower.endsWith('.tgz') ||
      lower.endsWith('.7z') ||
      lower.endsWith('.rar') ||
      lower.endsWith('.gz');
}

Future<Process> launcherRunShell(
    String command, String cwd, void Function(String) onOutput) {
  return runShell(command, cwd, onOutput: onOutput);
}
