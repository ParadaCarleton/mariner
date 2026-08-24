//! The file view: grid or list rendering with selection, keyboard
//! navigation, type-ahead, drag & drop and context menus.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/formats.dart';
import '../core/mime_icons.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../state/pane_state.dart';
import 'context_menu.dart';

class FileView extends StatefulWidget {
  final AppState state;
  final PaneState pane;
  const FileView({super.key, required this.state, required this.pane});

  @override
  State<FileView> createState() => _FileViewState();
}

class _FileViewState extends State<FileView> {
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  int _gridColumns = 1;
  double _tileExtent = 110;
  String _lastCwd = '';

  PaneState get pane => widget.pane;
  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _lastCwd = pane.cwd;
    // Grab keyboard focus when navigation lands somewhere new (type-ahead
    // and arrow keys work without clicking first, like Nautilus).
    pane.addListener(_onPaneChanged);
  }

  void _onPaneChanged() {
    if (pane.cwd != _lastCwd) {
      _lastCwd = pane.cwd;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !pane.searching) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    pane.removeListener(_onPaneChanged);
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // -- key handling ---------------------------------------------------------

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final isAlt = HardwareKeyboard.instance.isAltPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    final isMeta = HardwareKeyboard.instance.isMetaPressed;

    // Type-ahead: printable characters without modifiers (Space is Quick Look).
    if (!isCtrl && !isAlt && !isMeta && event.character != null) {
      final ch = event.character!;
      if (ch.isNotEmpty && ch != ' ' && ch.codeUnitAt(0) >= 32) {
        pane.typeaheadChar(ch);
        _scrollToMatch();
        return KeyEventResult.handled;
      }
    }

    if (isCtrl || isAlt || isMeta) {
      return KeyEventResult.ignored; // let shell shortcuts handle these
    }

    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        final idx = pane.moveSelection(-1, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        final idx = pane.moveSelection(1, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        final idx = pane.moveSelection(-1, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        final idx = pane.moveSelection(1, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageUp:
        final perPage = (MediaQuery.of(context).size.height / 90).floor().clamp(1, 100) as int;
        final idx = pane.moveSelection(-perPage, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageDown:
        final perPage = (MediaQuery.of(context).size.height / 90).floor().clamp(1, 100) as int;
        final idx = pane.moveSelection(perPage, gridColumns: _gridColumns);
        if (idx != null) _scrollToIndex(idx);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
        final ta = pane.openTypeahead();
        if (ta != null) {
          pane.openEntry(ta);
        } else {
          state.openSelected();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.space:
        state.toggleQuickLook();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.backspace:
        state.goUp();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        if (pane.typeaheadQuery.isNotEmpty) {
          pane.typeaheadClear();
          return KeyEventResult.handled;
        }
        if (pane.searching) {
          pane.cancelSearch();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      default:
        return KeyEventResult.ignored;
    }
  }

  void _scrollToMatch() {
    final sorted = pane.sortedEntries;
    final match = pane.typeaheadMatch;
    if (match == null) return;
    final idx = sorted.indexWhere((e) => e.path == match.path);
    if (idx >= 0) _scrollToIndex(idx);
  }

  void _scrollToIndex(int index) {
    if (!_scroll.hasClients) return;
    final target = state.prefs.viewMode == 'grid'
        ? (index ~/ _gridColumns) * (_tileExtent * 0.95 + 4)
        : index * 42.0;
    final maxExtent = _scroll.position.maxScrollExtent;
    _scroll.animateTo(
      target.clamp(0.0, maxExtent).toDouble(),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
    );
  }

  // -- views -----------------------------------------------------------------

  Widget _buildGrid(BuildContext context, BoxConstraints constraints) {
    final entries = pane.sortedEntries;
    final extent = _tileExtent;
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.all(8),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: extent,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
        childAspectRatio: 0.82,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) => _GridTile(
        entry: entries[index],
        index: index,
        selected: pane.isSelected(entries[index].path),
        typeahead: pane.typeaheadMatch?.path == entries[index].path,
        onTap: _handleTileTap,
        onOpen: () => pane.openEntry(entries[index]),
        onContextMenu: _showEntryMenu,
        onDrop: (target, entry) => _dropOn(entry, target),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    final entries = pane.sortedEntries;
    _gridColumns = 1;
    final scheme = Theme.of(context).colorScheme;
    final showSize = state.prefs.showSizeColumn;
    final showType = state.prefs.showTypeColumn;
    final showModified = state.prefs.showModifiedColumn;

    return Column(
      children: <Widget>[
        // Column headers (click to sort).
        Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: scheme.surfaceVariant,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: <Widget>[
              _header(context, 'Name', 'name', flex: 4),
              if (showSize) _header(context, 'Size', 'size', flex: 1),
              if (showType) _header(context, 'Type', 'type', flex: 2),
              if (showModified) _header(context, 'Modified', 'modified', flex: 2),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemCount: entries.length,
            itemBuilder: (context, index) => _ListRow(
              entry: entries[index],
              index: index,
              selected: pane.isSelected(entries[index].path),
              typeahead: pane.typeaheadMatch?.path == entries[index].path,
              showSize: showSize,
              showType: showType,
              showModified: showModified,
              onTap: _handleTileTap,
              onOpen: () => pane.openEntry(entries[index]),
              onContextMenu: _showEntryMenu,
              onDrop: (target, entry) => _dropOn(entry, target),
            ),
          ),
        ),
      ],
    );
  }

  Widget _header(BuildContext context, String label, String key, {required int flex}) {
    final scheme = Theme.of(context).colorScheme;
    final active = state.prefs.sortKey == key;
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: () => state.sortBy(key),
        child: Row(
          children: <Widget>[
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            if (active)
              Icon(
                state.prefs.sortAsc
                    ? Icons.arrow_drop_up_rounded
                    : Icons.arrow_drop_down_rounded,
                size: 16,
                color: scheme.primary,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    final results = pane.searchResults;
    if (results.isEmpty) {
      return Center(
        child: Text(
          pane.searchQuery.trim().isEmpty
              ? 'Type to search this folder and its subfolders'
              : 'No matches for “${pane.searchQuery}”',
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
          child: Text(
            '${results.length} match${results.length == 1 ? '' : 'es'}'
            '${pane.searchTruncated ? ' (truncated)' : ''}'
            ' for “${pane.searchQuery}”',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 2),
            itemCount: results.length,
            itemBuilder: (context, index) {
              final m = results[index];
              return _SearchRow(
                match: m,
                onOpen: () => pane.openSearchResult(m),
                onContextMenu: (pos) => _showEntryMenu(pos, m.entry),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.folder_open_rounded,
            size: 56,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          const SizedBox(height: 8),
          Text(
            'This folder is empty',
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            size: 48,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              pane.error ?? 'Error',
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => pane.load(),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }

  // -- interaction -----------------------------------------------------------

  void _handleTileTap(FsEntry entry, int index) {
    final isCtrl = HardwareKeyboard.instance.isControlPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;
    if (isShift) {
      pane.selectRange(index);
    } else if (isCtrl) {
      pane.toggleSelect(entry.path, index: index);
    } else {
      pane.selectOnly(entry.path, index: index);
    }
    _focus.requestFocus();
  }

  void _showEntryMenu(Offset globalPos, FsEntry entry) {
    showEntryContextMenu(context, state, entry, globalPos);
  }

  void _dropOn(FsEntry targetDir, FsEntry dragged) {
    if (targetDir.isDir && targetDir.path != dragged.path) {
      state.toast('Copying “${dragged.name}” into “${targetDir.name}”…');
      state
          .paste(destDir: targetDir.path)
          .then((_) {})
          .catchError((_) {});
    }
  }

  // -- background context menu ----------------------------------------------

  void _showBackgroundMenu(Offset pos) {
    showBackgroundContextMenu(context, state, pos);
  }

  // Wire background menu + drag targets via the pane's empty area.
  Widget _wrapBackground(Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        if (!HardwareKeyboard.instance.isControlPressed &&
            !HardwareKeyboard.instance.isShiftPressed) {
          pane.clearSelection();
          _focus.requestFocus();
        }
      },
      onSecondaryTapDown: (details) => _showBackgroundMenu(details.globalPosition),
      child: DragTarget<FsEntry>(
        onWillAcceptWithDetails: (d) => d.data.isDir,
        onAcceptWithDetails: (d) => _dropOn(d.data, d.data),
        builder: (context, candidates, rejected) => child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: _handleKey,
      child: ListenableBuilder(
        listenable: pane,
        builder: (context, _) => _wrapBackground(_content(context)),
      ),
    );
  }

  Widget _content(BuildContext context) {
    if (pane.searching) return _buildSearchResults(context);
    if (pane.loading && pane.entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (pane.error != null) return _buildError(context);
    if (pane.entries.isEmpty) return _buildEmpty(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final extent = (110.0 * state.prefs.zoom).clamp(70.0, 220.0).toDouble();
        _tileExtent = extent;
        _gridColumns = (constraints.maxWidth / extent).floor().clamp(1, 100) as int;
        if (state.prefs.viewMode == 'grid') {
          return _buildGrid(context, constraints);
        }
        return _buildList(context);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Tiles / rows
// ---------------------------------------------------------------------------

class _GridTile extends StatelessWidget {
  final FsEntry entry;
  final int index;
  final bool selected;
  final bool typeahead;
  final void Function(FsEntry entry, int index) onTap;
  final VoidCallback onOpen;
  final void Function(Offset pos, FsEntry entry) onContextMenu;
  final void Function(FsEntry targetDir, FsEntry dragged) onDrop;

  const _GridTile({
    required this.entry,
    required this.index,
    required this.selected,
    required this.typeahead,
    required this.onTap,
    required this.onOpen,
    required this.onContextMenu,
    required this.onDrop,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected
        ? scheme.primaryContainer
        : typeahead
            ? scheme.secondaryContainer.withOpacity(0.55)
            : Colors.transparent;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurface;

    final tile = Material(
      color: bg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onTap(entry, index),
        onDoubleTap: onOpen,
        onSecondaryTapDown: (d) => onContextMenu(d.globalPosition, entry),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                iconForEntry(entry),
                size: 40,
                color: entry.isDir ? folderColor(Theme.of(context).brightness) : fg,
              ),
              const SizedBox(height: 6),
              Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: fg),
              ),
            ],
          ),
        ),
      ),
    );

    return DragTarget<FsEntry>(
      onWillAcceptWithDetails: (d) => entry.isDir && d.data.path != entry.path,
      onAcceptWithDetails: (d) => onDrop(entry, d.data),
      builder: (context, candidates, rejected) {
        return Draggable<FsEntry>(
          data: entry,
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.inverseSurface.withOpacity(0.9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(iconForEntry(entry), size: 16, color: scheme.onInverseSurface),
                  const SizedBox(width: 6),
                  Text(
                    entry.name,
                    style: TextStyle(fontSize: 12, color: scheme.onInverseSurface),
                  ),
                ],
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: tile),
          child: tile,
        );
      },
    );
  }
}

class _ListRow extends StatelessWidget {
  final FsEntry entry;
  final int index;
  final bool selected;
  final bool typeahead;
  final bool showSize;
  final bool showType;
  final bool showModified;
  final void Function(FsEntry entry, int index) onTap;
  final VoidCallback onOpen;
  final void Function(Offset pos, FsEntry entry) onContextMenu;
  final void Function(FsEntry targetDir, FsEntry dragged) onDrop;

  const _ListRow({
    required this.entry,
    required this.index,
    required this.selected,
    required this.typeahead,
    required this.showSize,
    required this.showType,
    required this.showModified,
    required this.onTap,
    required this.onOpen,
    required this.onContextMenu,
    required this.onDrop,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = selected
        ? scheme.primaryContainer
        : typeahead
            ? scheme.secondaryContainer.withOpacity(0.55)
            : Colors.transparent;
    final fg = selected ? scheme.onPrimaryContainer : scheme.onSurface;

    final row = Material(
      color: bg,
      child: InkWell(
        onTap: () => onTap(entry, index),
        onDoubleTap: onOpen,
        onSecondaryTapDown: (d) => onContextMenu(d.globalPosition, entry),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 22,
                child: Icon(
                  iconForEntry(entry),
                  size: 18,
                  color: entry.isDir ? folderColor(Theme.of(context).brightness) : fg,
                ),
              ),
              Expanded(
                flex: 4,
                child: Text(
                  entry.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: fg),
                ),
              ),
              if (showSize)
                SizedBox(
                  width: 90,
                  child: Text(
                    entry.isDir ? '—' : formatSize(entry.size),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12.5, color: fg.withOpacity(0.85)),
                  ),
                ),
              if (showType)
                Expanded(
                  flex: 2,
                  child: Text(
                    typeLabel(entry.mime),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: fg.withOpacity(0.85)),
                  ),
                ),
              if (showModified)
                SizedBox(
                  width: 150,
                  child: Text(
                    formatDate(entry.mtime),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12.5, color: fg.withOpacity(0.85)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    return DragTarget<FsEntry>(
      onWillAcceptWithDetails: (d) => entry.isDir && d.data.path != entry.path,
      onAcceptWithDetails: (d) => onDrop(entry, d.data),
      builder: (context, candidates, rejected) {
        return Draggable<FsEntry>(
          data: entry,
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.inverseSurface.withOpacity(0.9),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(iconForEntry(entry), size: 16, color: scheme.onInverseSurface),
                  const SizedBox(width: 6),
                  Text(
                    entry.name,
                    style: TextStyle(fontSize: 12, color: scheme.onInverseSurface),
                  ),
                ],
              ),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: row),
          child: row,
        );
      },
    );
  }
}

class _SearchRow extends StatelessWidget {
  final SearchMatch match;
  final VoidCallback onOpen;
  final void Function(Offset pos, FsEntry entry) onContextMenu;

  const _SearchRow({
    required this.match,
    required this.onOpen,
    required this.onContextMenu,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entry = match.entry;
    return InkWell(
      onTap: onOpen,
      onDoubleTap: onOpen,
      onSecondaryTapDown: (d) => onContextMenu(d.globalPosition, entry),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 22,
              child: Icon(
                iconForEntry(entry),
                size: 18,
                color: entry.isDir
                    ? folderColor(Theme.of(context).brightness)
                    : scheme.onSurfaceVariant,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                entry.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                entry.parentPath,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
            SizedBox(
              width: 80,
              child: Text(
                match.kind == 'contents' ? 'contents' : 'name',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
