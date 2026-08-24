/// The pane's content view: grid/list file views, virtual views
/// (Computer/Trash), state pages (loading/empty/error), typeahead &
/// selection pills and cross-pane drag-and-drop.
library mariner.directory_view;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart' show formatBytes, formatDateTime, formatType;
import '../core/types.dart';
import 'icons.dart';
import 'pane_controller.dart';

/// Drag payload for cross-pane moves.
class DragPayload {
  const DragPayload(this.sourcePaneId, this.paths);
  final String sourcePaneId;
  final List<String> paths;
}

class DirectoryView extends StatelessWidget {
  const DirectoryView({
    super.key,
    required this.pane,
    required this.paneId,
    required this.onEntryMenu,
    required this.onBackgroundMenu,
    required this.onDrop,
  });

  final PaneController pane;
  final String paneId;
  final void Function(FsEntry entry, Offset position) onEntryMenu;
  final void Function(Offset position) onBackgroundMenu;
  final void Function(DragPayload payload) onDrop;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: pane,
      builder: (context, _) {
        return DragTarget<DragPayload>(
          onAcceptWithDetails: (details) => onDrop(details.data),
          builder: (context, candidate, _) {
            final hovering = candidate.isNotEmpty;
            return Container(
              color: hovering
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08)
                  : null,
              child: Stack(
                children: [
                  Positioned.fill(child: _content(context)),
                  Positioned(
                    right: 16,
                    bottom: 12,
                    child: _StatusPill(pane: pane),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _content(BuildContext context) {
    final state = pane.state;
    if (pane.kind == LocationKind.computer) {
      return _ComputerView(partitions: pane.partitions, pane: pane);
    }
    if (state == LoadState.loading && pane.entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state == LoadState.error) {
      return _ErrorPage(
        message: pane.error ?? 'Something went wrong',
        onRetry: () => pane.reload(),
      );
    }
    if (pane.entries.isEmpty) {
      return _EmptyPage(
        searching: pane.searching,
        onOpen: (pane.kind == LocationKind.recent ||
                pane.kind == LocationKind.tags)
            ? () => pane.navigate(homePath())
            : null,
      );
    }
    final prefs = pane.services.prefs.prefs;
    final list = pane.entries;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => pane.selectNone(),
      onSecondaryTapDown: (d) => onBackgroundMenu(d.globalPosition),
      child: prefs.viewMode == ViewMode.grid
          ? _GridBody(pane: pane, entries: list, paneId: paneId, onEntryMenu: onEntryMenu)
          : _ListBody(pane: pane, entries: list, paneId: paneId, onEntryMenu: onEntryMenu),
    );
  }
}

class _GridBody extends StatelessWidget {
  const _GridBody({
    required this.pane,
    required this.entries,
    required this.paneId,
    required this.onEntryMenu,
  });

  final PaneController pane;
  final List<FsEntry> entries;
  final String paneId;
  final void Function(FsEntry, Offset) onEntryMenu;

  @override
  Widget build(BuildContext context) {
    final size = pane.services.prefs.prefs.iconSize.toDouble();
    final maxExtent = (size * 4.5).clamp(120.0, 320.0).toDouble();
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxExtent,
        mainAxisExtent: size + 64,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        return _GridTile(
          entry: entry,
          pane: pane,
          paneId: paneId,
          thumbSize: size,
          onEntryMenu: onEntryMenu,
        );
      },
    );
  }
}

class _GridTile extends StatelessWidget {
  const _GridTile({
    required this.entry,
    required this.pane,
    required this.paneId,
    required this.thumbSize,
    required this.onEntryMenu,
  });

  final FsEntry entry;
  final PaneController pane;
  final String paneId;
  final double thumbSize;
  final void Function(FsEntry, Offset) onEntryMenu;

  @override
  Widget build(BuildContext context) {
    final selected = pane.selection.contains(entry.path);
    final scheme = Theme.of(context).colorScheme;
    return Draggable<DragPayload>(
      data: DragPayload(
        paneId,
        pane.selection.contains(entry.path)
            ? List.of(pane.selection)
            : [entry.path],
      ),
      maxSimultaneousDrags: 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragFeedback(entry: entry),
      childWhenDragging: Opacity(opacity: 0.35, child: _tile(context, selected, scheme)),
      child: _tile(context, selected, scheme),
    );
  }

  Widget _tile(BuildContext context, bool selected, ColorScheme scheme) {
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _handleTap(pane, entry),
        onDoubleTap: () => pane.activate(entry),
        onSecondaryTapDown: (d) => onEntryMenu(entry, d.globalPosition),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            children: [
              Expanded(child: _Thumb(entry: entry, size: thumbSize)),
              const SizedBox(height: 4),
              Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DragFeedback extends StatelessWidget {
  const _DragFeedback({required this.entry});
  final FsEntry entry;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      color: scheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(iconForEntry(entry), size: 20),
            const SizedBox(width: 6),
            Text(entry.name, style: const TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.entry, required this.size});
  final FsEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isImage = entry.contentType.startsWith('image/') &&
        !entry.isDir &&
        entry.size < 32 * 1024 * 1024 &&
        !entry.isHidden;
    if (isImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.file(
          File(entry.path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => _IconThumb(entry: entry, size: size),
        ),
      );
    }
    return _IconThumb(entry: entry, size: size);
  }
}

class _IconThumb extends StatelessWidget {
  const _IconThumb({required this.entry, required this.size});
  final FsEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = entry.isDir ? scheme.primary : scheme.onSurfaceVariant;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Icon(iconForEntry(entry),
            size: size * 0.75, color: color),
      ),
    );
  }
}

class _ListBody extends StatelessWidget {
  const _ListBody({
    required this.pane,
    required this.entries,
    required this.paneId,
    required this.onEntryMenu,
  });

  final PaneController pane;
  final List<FsEntry> entries;
  final String paneId;
  final void Function(FsEntry, Offset) onEntryMenu;

  bool get _isTrash => pane.kind == LocationKind.trash;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final prefs = pane.services.prefs.prefs;
    return Column(
      children: [
        _ListHeader(
          pane: pane,
          isTrash: _isTrash,
          background: scheme.surfaceContainerHighest,
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return _ListRow(
                entry: entry,
                pane: pane,
                paneId: paneId,
                isTrash: _isTrash,
                onEntryMenu: onEntryMenu,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({
    required this.pane,
    required this.isTrash,
    required this.background,
  });

  final PaneController pane;
  final bool isTrash;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final prefs = pane.services.prefs.prefs;
    Widget cell(String label, SortKey key, double width) {
      final active = prefs.sortKey == key;
      return SizedBox(
        width: width,
        child: InkWell(
          onTap: () => pane.setSort(key),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: active
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (active)
                Icon(
                  prefs.sortDesc ? Icons.arrow_downward : Icons.arrow_upward,
                  size: 12,
                  color: Theme.of(context).colorScheme.primary,
                ),
            ],
          ),
        ),
      );
    }

    return Container(
      color: background,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Expanded(child: cell('Name', SortKey.name, double.infinity)),
          cell('Size', SortKey.size, 96),
          cell('Type', SortKey.type, 180),
          if (isTrash) cell('Original Location', SortKey.name, 200) else cell('Modified', SortKey.modified, 170),
        ],
      ),
    );
  }
}

class _ListRow extends StatelessWidget {
  const _ListRow({
    required this.entry,
    required this.pane,
    required this.paneId,
    required this.isTrash,
    required this.onEntryMenu,
  });

  final FsEntry entry;
  final PaneController pane;
  final String paneId;
  final bool isTrash;
  final void Function(FsEntry, Offset) onEntryMenu;

  @override
  Widget build(BuildContext context) {
    final selected = pane.selection.contains(entry.path);
    final scheme = Theme.of(context).colorScheme;
    final dirSize = pane.services.dirSizes.cachedSize(entry.path);
    final dirPending = pane.services.dirSizes.isLoading(entry.path);
    Widget cell(String text, double width) => SizedBox(
          width: width,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              color: scheme.onSurfaceVariant,
            ),
          ),
        );

    return Draggable<DragPayload>(
      data: DragPayload(
        paneId,
        pane.selection.contains(entry.path)
            ? List.of(pane.selection)
            : [entry.path],
      ),
      maxSimultaneousDrags: 1,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: _DragFeedback(entry: entry),
      childWhenDragging: Opacity(opacity: 0.35, child: _row(context, selected, scheme, dirSize, dirPending, cell)),
      child: _row(context, selected, scheme, dirSize, dirPending, cell),
    );
  }

  Widget _row(BuildContext context, bool selected, ColorScheme scheme,
      int? dirSize, bool dirPending, Widget Function(String, double) cell) {
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      child: InkWell(
        onTap: () => _handleTap(pane, entry),
        onDoubleTap: () => pane.activate(entry),
        onSecondaryTapDown: (d) => onEntryMenu(entry, d.globalPosition),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Icon(iconForEntry(entry),
                    size: 18, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              cell(_sizeText(dirSize, dirPending), 96),
              cell(formatType(entry), 180),
              if (isTrash)
                cell(
                  entry.originalPath == null ? '' : _tilde(entry.originalPath!),
                  200,
                )
              else
                cell(formatDateTime(entry.modified), 170),
            ],
          ),
        ),
      ),
    );
  }

  String _sizeText(int? dirSize, bool dirPending) {
    if (dirSize != null) return formatBytes(dirSize);
    if (dirPending) return '…';
    return formatBytes(entry.size);
  }

  String _tilde(String path) {
    const home = '/home';
    if (path.startsWith('$home/')) return '~${path.substring(home.length)}';
    return path;
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.pane});
  final PaneController pane;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String? text;
    if (pane.typeahead.isNotEmpty) {
      text = pane.typeahead;
    } else if (pane.selection.isNotEmpty) {
      final n = pane.selection.length;
      final bytes = pane.selectedBytes;
      text = n == 1
          ? '1 selected'
          : '$n selected${bytes > 0 ? ' (${formatBytes(bytes)})' : ''}';
    } else if (pane.searching) {
      text = pane.searchSession?.state == LoadState.ready
          ? '${pane.entries.length} results'
          : 'Searching…';
    }
    if (text == null) return const SizedBox.shrink();
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(16),
      color: scheme.inverseSurface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: scheme.onInverseSurface),
        ),
      ),
    );
  }
}

class _ErrorPage extends StatelessWidget {
  const _ErrorPage({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline,
              size: 48, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _EmptyPage extends StatelessWidget {
  const _EmptyPage({required this.searching, required this.onOpen});
  final bool searching;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            searching ? Icons.search_off : Icons.folder_open_outlined,
            size: 56,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            searching ? 'Nothing matched' : 'This folder is empty',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          if (onOpen != null) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: onOpen, child: const Text('Go up')),
          ],
        ],
      ),
    );
  }
}

class _ComputerView extends StatelessWidget {
  const _ComputerView({required this.partitions, required this.pane});
  final List<Partition> partitions;
  final PaneController pane;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (partitions.isEmpty) {
      return const Center(child: Text('No mounted filesystems found'));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final p in partitions)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 6),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.storage_outlined,
                      size: 36, color: scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.mountPoint,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${p.fsType} · ${formatBytes(p.usedBytes)} of ${formatBytes(p.totalBytes)} free: ${formatBytes(p.availableBytes)}',
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: p.fraction),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open',
                    icon: const Icon(Icons.open_in_new),
                    onPressed: () => pane.navigate(p.mountPoint),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

void _handleTap(PaneController pane, FsEntry entry) {
  final pressed = HardwareKeyboard.instance.logicalKeysPressed;
  final ctrl = pressed.contains(LogicalKeyboardKey.controlLeft) ||
      pressed.contains(LogicalKeyboardKey.controlRight) ||
      pressed.contains(LogicalKeyboardKey.metaLeft) ||
      pressed.contains(LogicalKeyboardKey.metaRight);
  final shift = pressed.contains(LogicalKeyboardKey.shiftLeft) ||
      pressed.contains(LogicalKeyboardKey.shiftRight);
  if (ctrl && shift) {
    pane.rangeSelect(entry);
  } else if (ctrl) {
    pane.toggleSelect(entry);
  } else if (shift) {
    pane.rangeSelect(entry);
  } else {
    pane.selectOnly(entry);
  }
}
