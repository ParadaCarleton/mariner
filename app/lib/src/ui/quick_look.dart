//! Quick Look: an overlay panel previewing the selected entry (Space), with
//! left/right paging through the current folder.

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../backend/api_client.dart';
import '../core/formats.dart';
import '../core/mime_icons.dart';
import '../models.dart';
import '../state/app_state.dart';

class QuickLookPanel extends StatelessWidget {
  final AppState state;
  const QuickLookPanel({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final ql = state.quickLook;
    if (ql == null) return const SizedBox.shrink();
    final entry = ql.entry;
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceVariant,
      elevation: 8,
      child: Column(
        children: <Widget>[
          Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: scheme.surfaceVariant,
              border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: <Widget>[
                Icon(entry == null ? Icons.help_outline : iconForEntry(entry), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry?.name ?? 'Quick Look',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_left_rounded),
                  tooltip: 'Previous (←)',
                  onPressed: ql.canPrev ? state.quickLookPrev : null,
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right_rounded),
                  tooltip: 'Next (→)',
                  onPressed: ql.canNext ? state.quickLookNext : null,
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: 'Close (Space/Esc)',
                  onPressed: state.closeQuickLook,
                ),
              ],
            ),
          ),
          Expanded(
            child: entry == null
                ? const Center(child: Text('Nothing to preview'))
                : _PreviewBody(state: state, entry: entry),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surfaceVariant,
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  '${ql.index + 1} / ${ql.items.length}',
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
                const Spacer(),
                if (entry != null && !entry.isDir)
                  TextButton(
                    onPressed: () {
                      final open = state.activePane.onOpenFile;
                      if (open != null) open(entry);
                    },
                    child: const Text('Open'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewBody extends StatelessWidget {
  final AppState state;
  final FsEntry entry;
  const _PreviewBody({required this.state, required this.entry});

  @override
  Widget build(BuildContext context) {
    final mime = entry.mime;
    if (mime.startsWith('image/')) {
      return _ImagePreview(api: state.api, entry: entry);
    }
    if (_isText(mime)) {
      return _TextPreview(api: state.api, entry: entry);
    }
    return _MetadataPreview(entry: entry);
  }

  bool _isText(String mime) {
    return mime.startsWith('text/') ||
        mime.contains('json') ||
        mime.contains('xml') ||
        mime.contains('javascript') ||
        mime.contains('typescript') ||
        mime.contains('shellscript') ||
        mime.contains('yaml') ||
        mime.contains('toml') ||
        mime.contains('x-');
  }
}

class _ImagePreview extends StatelessWidget {
  final BackendClient api;
  final FsEntry entry;
  const _ImagePreview({required this.api, required this.entry});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: api.getBytes('/api/file', <String, String>{'path': entry.path, 'max': '52428800'}),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text('Cannot load image: ${snapshot.error}',
                style: const TextStyle(fontSize: 12)),
          );
        }
        return Center(
          child: InteractiveViewer(
            maxScale: 8,
            child: Image.memory(
              snapshot.data!,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stack) => const Center(
                child: Text('Unsupported image format'),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TextPreview extends StatelessWidget {
  final BackendClient api;
  final FsEntry entry;
  const _TextPreview({required this.api, required this.entry});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: api.getJson('/api/read', <String, String>{
        'path': entry.path,
        'max': '400000',
      }),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Cannot read file: ${snapshot.error}'));
        }
        final data = snapshot.data!;
        final text = data['text'] as String? ?? '';
        final truncated = data['truncated'] == true;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: SelectableText(
            truncated ? '$text\n… (preview truncated)' : text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
          ),
        );
      },
    );
  }
}

class _MetadataPreview extends StatelessWidget {
  final FsEntry entry;
  const _MetadataPreview({required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = <_MetaRow>[
      _MetaRow('Name', entry.name),
      _MetaRow('Type', typeLabel(entry.mime)),
      _MetaRow('Size', entry.isDir ? 'Folder' : formatSize(entry.size)),
      _MetaRow('Modified', formatDate(entry.mtime)),
      _MetaRow('Permissions', entry.mode),
      _MetaRow('Location', entry.parentPath),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Center(
          child: Icon(
            iconForEntry(entry),
            size: 72,
            color: entry.isDir
                ? folderColor(Theme.of(context).brightness)
                : scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 16),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 110,
                  child: Text(
                    row.label,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: Text(row.value, style: const TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _MetaRow {
  final String label;
  final String value;
  const _MetaRow(this.label, this.value);
}
