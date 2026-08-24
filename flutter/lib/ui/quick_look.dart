/// Quick Look preview (Space): a floating dialog paging the pane's entries.
/// Images render inline, text/code is read in a bounded way and audio/video
/// show a metadata card with "open player" — mirroring `src/ui/preview.ts`
/// plus `preview-renderers.ts`.
library mariner.quick_look;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/format.dart' show formatBytes, formatDateTime, formatType;
import '../core/types.dart';
import '../services/launcher.dart';
import 'icons.dart';

/// Opens the Quick Look dialog over [entries] starting at [index].
/// Returns the index the user navigated to (or -1).
Future<int?> showQuickLook(
    BuildContext context, List<FsEntry> entries, int index) {
  if (entries.isEmpty) return Future.value(-1);
  return showDialog<int>(
    context: context,
    barrierColor: Colors.black54,
    builder: (context) => QuickLookDialog(entries: entries, initialIndex: index),
  );
}

class QuickLookDialog extends StatefulWidget {
  const QuickLookDialog(
      {super.key, required this.entries, required this.initialIndex});

  final List<FsEntry> entries;
  final int initialIndex;

  @override
  State<QuickLookDialog> createState() => _QuickLookDialogState();
}

class _QuickLookDialogState extends State<QuickLookDialog> {
  late int _index = widget.initialIndex.clamp(0, widget.entries.length - 1);

  FsEntry get _entry => widget.entries[_index];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.escape ||
            event.logicalKey == LogicalKeyboardKey.space) {
          Navigator.of(context).pop(_index);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
            event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _step(1);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
            event.logicalKey == LogicalKeyboardKey.arrowUp) {
          _step(-1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(48),
        backgroundColor: scheme.surfaceContainerHigh,
        child: SizedBox(
          width: 760,
          height: 560,
          child: Column(
            children: [
              _header(scheme),
              const Divider(height: 1),
              Expanded(child: _body(scheme)),
            ],
          ),
        ),
      ),
    );
  }

  void _step(int delta) {
    final next = _index + delta;
    if (next >= 0 && next < widget.entries.length) {
      setState(() => _index = next);
    } else {
      Navigator.of(context).pop(_index);
    }
  }

  Widget _header(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(iconForEntry(_entry), size: 20, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '${_index + 1} / ${widget.entries.length}',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          IconButton(
            tooltip: 'Open',
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: () => openWithDefault(_entry.path),
          ),
          IconButton(
            tooltip: 'Close (Esc)',
            icon: const Icon(Icons.close, size: 18),
            onPressed: () => Navigator.of(context).pop(_index),
          ),
        ],
      ),
    );
  }

  Widget _body(ColorScheme scheme) {
    final e = _entry;
    if (e.contentType.startsWith('image/') && !e.isDir) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: Image.file(File(e.path),
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) =>
                  _metadataCard(scheme, 'Image preview unavailable')),
        ),
      );
    }
    if (e.contentType.startsWith('text/') || _isCode(e)) {
      return FutureBuilder<String>(
        future: _readText(e.path),
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Padding(
            padding: const EdgeInsets.all(12),
            child: SingleChildScrollView(
              child: SelectableText(
                snapshot.data!,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              ),
            ),
          );
        },
      );
    }
    if (e.contentType.startsWith('audio/') ||
        e.contentType.startsWith('video/')) {
      return _metadataCard(scheme, null, playButton: true);
    }
    return _metadataCard(scheme, null);
  }

  bool _isCode(FsEntry e) {
    final ct = e.contentType;
    return ct.startsWith('application/') &&
        !['application/zip', 'application/x-tar', 'application/x-7z-compressed',
                'application/x-rar-compressed', 'application/pdf']
            .contains(ct);
  }

  Future<String> _readText(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return '';
      if (await file.length() > 512 * 1024) {
        return '[Preview truncated: file is larger than 512 KB]';
      }
      return await file.readAsString();
    } catch (e) {
      return 'Cannot read file: $e';
    }
  }

  Widget _metadataCard(ColorScheme scheme, String? message, {bool playButton = false}) {
    final e = _entry;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(iconForEntry(e), size: 96, color: scheme.primary),
          const SizedBox(height: 16),
          Text(e.name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(formatType(e),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          Text(
            message ?? [
              if (e.size > 0) formatBytes(e.size),
              if (e.modified != null) formatDateTime(e.modified),
            ].join(' · '),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          if (playButton) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: const Text('Open with player'),
              onPressed: () => openWithDefault(e.path),
            ),
          ],
        ],
      ),
    );
  }
}
