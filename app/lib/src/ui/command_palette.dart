//! Command palette (Ctrl+P): fuzzy-ranked actions + recently visited folders
//! + places.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/fuzzy.dart';
import '../core/mime_icons.dart';
import '../models.dart';
import '../state/app_state.dart';

class _PaletteItem {
  final String label;
  final String? hint;
  final IconData icon;
  final VoidCallback run;

  const _PaletteItem(this.label, this.icon, this.run, {this.hint});
}

class _Scored {
  final double score;
  final _PaletteItem item;
  const _Scored(this.score, this.item);
}

class CommandPalette extends StatefulWidget {
  final AppState state;
  const CommandPalette({super.key, required this.state});

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  String _filter = '';
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<_PaletteItem> _buildItems() {
    final state = widget.state;
    final items = <_PaletteItem>[
      _PaletteItem('Open', Icons.open_in_new_rounded, () {
        state.closePalette();
        state.openSelected();
      }, hint: 'Enter'),
      _PaletteItem('New Folder…', Icons.create_new_folder_rounded, () {
        state.closePalette();
        state.onNewFolder?.call();
      }, hint: 'Ctrl+Shift+N'),
      _PaletteItem('Rename…', Icons.edit_rounded, () {
        state.closePalette();
        state.onRenameSelected?.call();
      }, hint: 'F2'),
      _PaletteItem('Move to Trash', Icons.delete_rounded, () {
        state.closePalette();
        state.trashSelected();
      }, hint: 'Delete'),
      _PaletteItem('Empty Trash…', Icons.delete_sweep_rounded, () {
        state.closePalette();
        state.emptyTrash();
      }),
      _PaletteItem('Copy', Icons.content_copy_rounded, () {
        state.closePalette();
        state.copySelection();
      }, hint: 'Ctrl+C'),
      _PaletteItem('Cut', Icons.content_cut_rounded, () {
        state.closePalette();
        state.cutSelection();
      }, hint: 'Ctrl+X'),
      _PaletteItem('Paste', Icons.content_paste_rounded, () {
        state.closePalette();
        state.paste();
      }, hint: 'Ctrl+V'),
      if (state.otherPane != null) ...[
        _PaletteItem('Copy to Other Pane', Icons.copy_all_rounded, () {
          state.closePalette();
          state.copyToOtherPane();
        }, hint: 'Ctrl+Shift+C'),
        _PaletteItem('Move to Other Pane', Icons.drive_file_move_rounded, () {
          state.closePalette();
          state.moveToOtherPane();
        }, hint: 'Ctrl+Shift+X'),
      ],
      _PaletteItem('Toggle Split View', Icons.view_column_rounded, () {
        state.closePalette();
        state.toggleSplit();
      }, hint: 'F3'),
      _PaletteItem('Focus Other Pane', Icons.alt_route_rounded, () {
        state.closePalette();
        state.focusOtherPane();
      }, hint: 'F6'),
      _PaletteItem('New Tab', Icons.tab_rounded, () {
        state.closePalette();
        state.newTab();
      }, hint: 'Ctrl+T'),
      _PaletteItem('Search Here…', Icons.search_rounded, () {
        state.closePalette();
        state.activePane.startSearch('');
      }, hint: 'Ctrl+F'),
      _PaletteItem('Show Hidden Files', Icons.visibility_off_rounded, () {
        state.closePalette();
        state.toggleHidden();
      }, hint: 'Ctrl+H'),
      _PaletteItem('Reload', Icons.refresh_rounded, () {
        state.closePalette();
        state.refreshActive();
      }, hint: 'Ctrl+R'),
      _PaletteItem('Undo', Icons.undo_rounded, () {
        state.closePalette();
        state.undo();
      }, hint: 'Ctrl+Z'),
      _PaletteItem('Redo', Icons.redo_rounded, () {
        state.closePalette();
        state.redo();
      }, hint: 'Ctrl+Shift+Z'),
      _PaletteItem('Analyze Disk Usage', Icons.donut_large_rounded, () {
        state.closePalette();
        state.analyzeDiskUsage();
      }),
      _PaletteItem('Properties', Icons.info_outline_rounded, () {
        state.closePalette();
        state.showProperties();
      }, hint: 'Ctrl+I'),
      _PaletteItem('Run Command…', Icons.terminal_rounded, () {
        state.closePalette();
        state.onShowCommandRunner?.call();
      }),
      _PaletteItem('Batch Rename…', Icons.drive_file_rename_outline_rounded, () {
        state.closePalette();
        state.onShowBatchRename?.call();
      }),
      _PaletteItem('Select Items Matching…', Icons.filter_alt_rounded, () {
        state.closePalette();
        state.onShowSelectMatching?.call();
      }, hint: 'Ctrl+S'),
      _PaletteItem('Preferences…', Icons.settings_rounded, () {
        state.closePalette();
        state.onOpenPreferences?.call();
      }, hint: 'Ctrl+,'),
      _PaletteItem('Keyboard Shortcuts', Icons.keyboard_rounded, () {
        state.closePalette();
        state.onShowShortcuts?.call();
      }, hint: 'Ctrl+/'),
      _PaletteItem('About Mariner', Icons.info_rounded, () {
        state.closePalette();
        state.onShowAbout?.call();
      }),
    ];

    // Recently visited folders (frecency-ranked).
    final sortedRecent = List<RecentFolder>.of(state.recent)
      ..sort((a, b) => b.score.compareTo(a.score));
    for (final r in sortedRecent.take(12)) {
      items.add(_PaletteItem(
        r.name,
        Icons.folder_rounded,
        () {
          state.closePalette();
          state.navigate(r.path);
        },
        hint: r.path,
      ));
    }

    // Places.
    for (final p in state.places) {
      items.add(_PaletteItem(
        p.name,
        iconForPlace(p),
        () {
          state.closePalette();
          state.navigate(p.path);
        },
        hint: p.path,
      ));
    }
    return items;
  }

  KeyEventResult _handlePaletteKey(FocusNode node, KeyEvent event, int itemCount) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        if (itemCount > 0) {
          setState(() => _selected = (_selected + 1) % itemCount);
          _ensureVisible();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        if (itemCount > 0) {
          setState(() => _selected = (_selected - 1 + itemCount) % itemCount);
          _ensureVisible();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        widget.state.closePalette();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  void _ensureVisible() {
    final height = 34.0;
    final target = _selected * height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      if (target < position.pixels) {
        _scroll.animateTo(target,
            duration: const Duration(milliseconds: 100), curve: Curves.easeOut);
      } else if (target + height > position.pixels + position.viewportDimension) {
        _scroll.animateTo(target + height - position.viewportDimension,
            duration: const Duration(milliseconds: 100), curve: Curves.easeOut);
      }
    });
  }

  List<_PaletteItem> _filtered(List<_PaletteItem> items) {
    final q = _filter.trim().toLowerCase();
    if (q.isEmpty) return items;
    final scored = <_Scored>[];
    for (final item in items) {
      final labelScore = fuzzyScore(q, item.label);
      final hintScore = item.hint == null ? 0.0 : fuzzyScore(q, item.hint!);
      final score = labelScore > hintScore ? labelScore : hintScore;
      if (score > 0) scored.add(_Scored(score, item));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.map((s) => s.item).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = _filtered(_buildItems());
    if (_selected >= items.length) _selected = items.isEmpty ? 0 : items.length - 1;

    return GestureDetector(
      onTap: () => widget.state.closePalette(),
      child: Container(
        color: Colors.black.withOpacity(0.35),
        alignment: Alignment.topCenter,
        padding: const EdgeInsets.only(top: 70),
        child: Material(
          elevation: 6,
          borderRadius: BorderRadius.circular(12),
          color: scheme.surfaceVariant,
          child: SizedBox(
            width: 620,
            height: 420,
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.search_rounded, size: 18, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Focus(
                          onKeyEvent: (node, event) =>
                              _handlePaletteKey(event, items.length),
                          child: TextField(
                            controller: _query,
                            focusNode: _focus,
                            autofocus: true,
                            style: const TextStyle(fontSize: 14),
                            decoration: const InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: 'Type a command or folder…',
                            ),
                            onChanged: (value) {
                              setState(() {
                                _filter = value;
                                _selected = 0;
                              });
                              _scroll.jumpTo(0);
                            },
                            onSubmitted: (_) {
                              if (items.isNotEmpty) items[_selected].run();
                            },
                          ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => widget.state.closePalette(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            'No matches',
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        )
                      : ListView.builder(
                          controller: _scroll,
                          itemCount: items.length,
                          itemBuilder: (context, index) {
                            final item = items[index];
                            final selected = index == _selected;
                            return Material(
                              color: selected ? scheme.primaryContainer : Colors.transparent,
                              child: InkWell(
                                onTap: () => item.run(),
                                onHover: (_) {
                                  if (_selected != index) {
                                    setState(() => _selected = index);
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        item.icon,
                                        size: 17,
                                        color: selected
                                            ? scheme.onPrimaryContainer
                                            : scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          item.label,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color: selected
                                                ? scheme.onPrimaryContainer
                                                : scheme.onSurface,
                                          ),
                                        ),
                                      ),
                                      if (item.hint != null)
                                        Text(
                                          item.hint!,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: selected
                                                ? scheme.onPrimaryContainer.withOpacity(0.8)
                                                : scheme.onSurfaceVariant,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
