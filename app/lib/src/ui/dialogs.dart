//! Dialogs: name/rename, delete confirm, properties, preferences, shortcuts,
//! about, select-matching, batch rename, conflict resolution, command runner
//! and the disk-usage analyzer.

import 'dart:async';

import 'package:flutter/material.dart';

import '../backend/api_client.dart';
import '../core/formats.dart';
import '../core/mime_icons.dart';
import '../models.dart';
import '../state/app_state.dart';
import 'disk_usage_view.dart';
import 'shortcuts.dart';

// ---------------------------------------------------------------------------
// Simple name input
// ---------------------------------------------------------------------------

Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String initial,
  String confirmText = 'OK',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onSubmitted: (value) => Navigator.of(context).pop(value),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text(confirmText),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Delete confirmation
// ---------------------------------------------------------------------------

Future<bool?> showDeleteConfirmDialog(
  BuildContext context,
  List<FsEntry> entries, {
  bool permanent = false,
}) {
  final names = entries.take(5).map((e) => e.name).join(', ');
  final more = entries.length > 5 ? ' and ${entries.length - 5} more' : '';
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(permanent ? 'Delete permanently?' : 'Move to trash?'),
      content: Text(
        '${entries.length} item${entries.length == 1 ? '' : 's'}: $names$more',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(permanent ? 'Delete' : 'Move to Trash'),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Properties
// ---------------------------------------------------------------------------

Future<void> showPropertiesDialog(
  BuildContext context,
  AppState state,
  List<FsEntry> entries,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PropertiesDialog(state: state, entries: entries),
  );
}

class _PropertiesDialog extends StatefulWidget {
  final AppState state;
  final List<FsEntry> entries;
  const _PropertiesDialog({required this.state, required this.entries});

  @override
  State<_PropertiesDialog> createState() => _PropertiesDialogState();
}

class _PropertiesDialogState extends State<_PropertiesDialog> {
  final Map<String, Future<int>> _sizes = <String, Future<int>>{};

  @override
  void initState() {
    super.initState();
    for (final e in widget.entries) {
      if (e.isDir) {
        _sizes[e.path] = _folderSize(e.path);
      }
    }
  }

  Future<int> _folderSize(String path) async {
    try {
      final j = await widget.state.api.getJson('/api/du', <String, String>{'path': path});
      return j['total'] is num ? (j['total'] as num).toInt() : 0;
    } on ApiException {
      return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Properties'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final e in widget.entries) ...[
              Row(
                children: <Widget>[
                  Icon(
                    iconForEntry(e),
                    size: 40,
                    color: e.isDir
                        ? folderColor(Theme.of(context).brightness)
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      e.name,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const Divider(),
              _row('Type', Text(typeLabel(e.mime))),
              _row('Size', e.isDir ? _dirSizeLine(e.path) : Text(formatSize(e.size))),
              _row('Modified', Text(formatDate(e.mtime))),
              _row('Location', Text(e.parentPath)),
              _row('Permissions', Text(e.mode)),
              _row('MIME type', Text(e.mime)),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _dirSizeLine(String path) {
    final future = _sizes[path];
    if (future == null) return const Text('—');
    return FutureBuilder<int>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Text('Calculating…');
        }
        return Text(formatSize(snapshot.data ?? 0));
      },
    );
  }

  Widget _row(String label, Widget value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 100,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Preferences
// ---------------------------------------------------------------------------

Future<void> showPreferencesDialog(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PreferencesDialog(state: state),
  );
}

class _PreferencesDialog extends StatefulWidget {
  final AppState state;
  const _PreferencesDialog({required this.state});

  @override
  State<_PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<_PreferencesDialog> {
  late Prefs _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.state.prefs;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Preferences'),
      content: SizedBox(
        width: 440,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            const _PrefHeader('View'),
            RadioListTile<String>(
              value: 'grid',
              groupValue: _draft.viewMode,
              title: const Text('Grid view'),
              onChanged: (v) => setState(() => _draft = _draft.copyWith(viewMode: v)),
            ),
            RadioListTile<String>(
              value: 'list',
              groupValue: _draft.viewMode,
              title: const Text('List view'),
              onChanged: (v) => setState(() => _draft = _draft.copyWith(viewMode: v)),
            ),
            ListTile(
              title: const Text('Icon size'),
              subtitle: Text('${(_draft.zoom * 100).round()}%'),
              trailing: SizedBox(
                width: 160,
                child: Slider(
                  value: _draft.zoom,
                  min: 0.5,
                  max: 2.0,
                  divisions: 6,
                  onChanged: (v) => setState(() => _draft = _draft.copyWith(zoom: v)),
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('Show hidden files'),
              value: _draft.showHidden,
              onChanged: (v) => setState(() => _draft = _draft.copyWith(showHidden: v)),
            ),
            const _PrefHeader('Sort'),
            DropdownButtonFormField<String>(
              value: _draft.sortKey,
              decoration: const InputDecoration(labelText: 'Sort by'),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: 'name', child: Text('Name')),
                DropdownMenuItem(value: 'size', child: Text('Size')),
                DropdownMenuItem(value: 'type', child: Text('Type')),
                DropdownMenuItem(value: 'modified', child: Text('Modified')),
              ],
              onChanged: (v) => setState(() => _draft = _draft.copyWith(sortKey: v)),
            ),
            RadioListTile<bool>(
              value: true,
              groupValue: _draft.sortAsc,
              title: const Text('Ascending'),
              onChanged: (v) => setState(() => _draft = _draft.copyWith(sortAsc: v)),
            ),
            RadioListTile<bool>(
              value: false,
              groupValue: _draft.sortAsc,
              title: const Text('Descending'),
              onChanged: (v) => setState(() => _draft = _draft.copyWith(sortAsc: v)),
            ),
            const _PrefHeader('List columns'),
            SwitchListTile(
              title: const Text('Size column'),
              value: _draft.showSizeColumn,
              onChanged: (v) => setState(() => _draft = _draft.copyWith(showSizeColumn: v)),
            ),
            SwitchListTile(
              title: const Text('Type column'),
              value: _draft.showTypeColumn,
              onChanged: (v) => setState(() => _draft = _draft.copyWith(showTypeColumn: v)),
            ),
            SwitchListTile(
              title: const Text('Modified column'),
              value: _draft.showModifiedColumn,
              onChanged: (v) => setState(() => _draft = _draft.copyWith(showModifiedColumn: v)),
            ),
            const _PrefHeader('Behaviour'),
            SwitchListTile(
              title: const Text('Confirm before moving to trash'),
              value: _draft.confirmDelete,
              onChanged: (v) => setState(() => _draft = _draft.copyWith(confirmDelete: v)),
            ),
            DropdownButtonFormField<String>(
              value: _draft.conflictPolicy,
              decoration: const InputDecoration(labelText: 'On file conflict'),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: 'ask', child: Text('Ask me')),
                DropdownMenuItem(value: 'replace', child: Text('Replace')),
                DropdownMenuItem(value: 'skip', child: Text('Skip')),
                DropdownMenuItem(value: 'keep-both', child: Text('Keep both')),
              ],
              onChanged: (v) => setState(() => _draft = _draft.copyWith(conflictPolicy: v)),
            ),
            const _PrefHeader('Appearance'),
            DropdownButtonFormField<String>(
              value: _draft.themeMode,
              decoration: const InputDecoration(labelText: 'Theme'),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem(value: 'system', child: Text('System')),
                DropdownMenuItem(value: 'light', child: Text('Light')),
                DropdownMenuItem(value: 'dark', child: Text('Dark')),
              ],
              onChanged: (v) => setState(() => _draft = _draft.copyWith(themeMode: v)),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            widget.state.updatePrefs(_draft);
            Navigator.of(context).pop();
          },
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

class _PrefHeader extends StatelessWidget {
  final String text;
  const _PrefHeader(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 0.8,
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shortcuts / About
// ---------------------------------------------------------------------------

Future<void> showShortcutsDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Keyboard Shortcuts'),
      content: SizedBox(
        width: 460,
        height: 420,
        child: ListView.builder(
          itemCount: kShortcuts.length,
          itemBuilder: (context, index) {
            final s = kShortcuts[index];
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  Expanded(child: Text(s.action, style: const TextStyle(fontSize: 13))),
                  Text(
                    s.keys,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

Future<void> showAboutDialog(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Mariner'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.explore_rounded,
                  size: 44,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 12),
                const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Mariner',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    Text('Version 0.1.0', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'A file manager built with Flutter and a Rust backend. '
              'GNOME Files, plus everything the issue tracker rejected: '
              'type-ahead selection, dual-pane split view, Quick Look, '
              'command palette, full-text search and a disk usage analyzer.',
              style: TextStyle(fontSize: 12.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            Text(
              'Backend: mariner-backend · GPL-3.0-or-later',
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Select items matching
// ---------------------------------------------------------------------------

Future<void> showSelectMatchingDialog(BuildContext context, AppState state) {
  final controller = TextEditingController(text: '*');
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Select Items Matching'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: 'Pattern (* and ? wildcards)',
          helperText: 'Example: *.dart or report?.pdf',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            state.activePane.selectMatching(controller.text.trim());
            Navigator.of(context).pop();
          },
          child: const Text('Select'),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Batch rename
// ---------------------------------------------------------------------------

Future<void> showBatchRenameDialog(BuildContext context, AppState state) {
  final entries = state.activePane.selectedEntries;
  if (entries.length < 2) {
    state.toast('Select at least two items to batch rename');
    return Future.value();
  }
  return showDialog<void>(
    context: context,
    builder: (context) => _BatchRenameDialog(state: state, entries: entries),
  );
}

class _BatchRenameDialog extends StatefulWidget {
  final AppState state;
  final List<FsEntry> entries;
  const _BatchRenameDialog({required this.state, required this.entries});

  @override
  State<_BatchRenameDialog> createState() => _BatchRenameDialogState();
}

class _BatchRenameDialogState extends State<_BatchRenameDialog> {
  final TextEditingController _find = TextEditingController();
  final TextEditingController _replace = TextEditingController();
  bool _numbered = false;

  List<String> get _preview {
    if (_numbered) {
      final digits = widget.entries.length.toString().length;
      return [
        for (var i = 0; i < widget.entries.length; i++)
          _withExt(widget.entries[i], '${_replace.text} ${(i + 1).toString().padLeft(digits, '0')}'),
      ];
    }
    final find = _find.text;
    return [
      for (final e in widget.entries)
        find.isEmpty ? e.name : e.name.replaceAll(find, _replace.text),
    ];
  }

  String _withExt(FsEntry e, String base) {
    final dot = e.name.lastIndexOf('.');
    if (dot <= 0) return base;
    return '$base${e.name.substring(dot)}';
  }

  @override
  void dispose() {
    _find.dispose();
    _replace.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return AlertDialog(
      title: const Text('Batch Rename'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _find,
                    decoration: const InputDecoration(labelText: 'Find'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _replace,
                    decoration: const InputDecoration(labelText: 'Replace with'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Numbered names'),
              value: _numbered,
              onChanged: (v) => setState(() => _numbered = v),
            ),
            const Divider(),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: preview.length,
                itemBuilder: (context, i) {
                  final e = widget.entries[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            e.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                        const Icon(Icons.arrow_forward_rounded, size: 14),
                        Expanded(
                          child: Text(
                            preview[i],
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            for (var i = 0; i < widget.entries.length; i++) {
              final e = widget.entries[i];
              if (preview[i] != e.name) {
                await widget.state.renameEntry(e, preview[i]);
              }
            }
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Rename'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Conflict resolution
// ---------------------------------------------------------------------------

Future<void> showConflictDialog(BuildContext context, AppState state, OpInfo op) {
  return showDialog<void>(
    context: context,
    builder: (context) => _ConflictDialog(state: state, op: op),
  );
}

class _ConflictDialog extends StatefulWidget {
  final AppState state;
  final OpInfo op;
  const _ConflictDialog({required this.state, required this.op});

  @override
  State<_ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends State<_ConflictDialog> {
  String _policy = 'keep-both';
  bool _applyToAll = true;

  @override
  Widget build(BuildContext context) {
    final op = widget.op;
    return AlertDialog(
      title: const Text('File conflict'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '${op.conflicts.length} item(s) already exist in the destination.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 140),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: op.conflicts.length,
                itemBuilder: (context, i) {
                  final c = op.conflicts[i];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          c.isDir ? Icons.folder_rounded : Icons.insert_drive_file_rounded,
                          size: 15,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            c.src.split('/').last,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(),
            RadioListTile<String>(
              value: 'replace',
              groupValue: _policy,
              title: const Text('Replace'),
              onChanged: (v) => setState(() => _policy = v!),
            ),
            RadioListTile<String>(
              value: 'skip',
              groupValue: _policy,
              title: const Text('Skip'),
              onChanged: (v) => setState(() => _policy = v!),
            ),
            RadioListTile<String>(
              value: 'keep-both',
              groupValue: _policy,
              title: const Text('Keep both'),
              onChanged: (v) => setState(() => _policy = v!),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Apply to all remaining conflicts'),
              value: _applyToAll,
              onChanged: (v) => setState(() => _applyToAll = v ?? true),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () {
            widget.state.ops.cancel(op.id);
            Navigator.of(context).pop();
          },
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            widget.state.ops.resolve(op.id, _policy, _applyToAll);
            Navigator.of(context).pop();
          },
          child: const Text('Continue'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Command runner
// ---------------------------------------------------------------------------

Future<void> showCommandRunnerDialog(BuildContext context, AppState state) {
  return showDialog<void>(
    context: context,
    builder: (context) => _CommandRunnerDialog(state: state),
  );
}

class _CommandRunnerDialog extends StatefulWidget {
  final AppState state;
  const _CommandRunnerDialog({required this.state});

  @override
  State<_CommandRunnerDialog> createState() => _CommandRunnerDialogState();
}

class _CommandRunnerDialogState extends State<_CommandRunnerDialog> {
  final TextEditingController _command = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<String> _lines = <String>[];
  bool _running = false;

  @override
  void dispose() {
    _command.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final cmd = _command.text.trim();
    if (cmd.isEmpty || _running) return;
    setState(() {
      _running = true;
      _lines.clear();
      _lines.add('$ ${cmd}');
    });
    try {
      final out = await widget.state.api.postCommand('/api/command', <String, dynamic>{
        'cwd': widget.state.activePane.cwd,
        'command': cmd,
      });
      if (!mounted) return;
      setState(() {
        _lines.addAll(out);
      });
      widget.state.refreshAll();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _lines.add('error: ${e.message}');
      });
    } finally {
      if (mounted) {
        setState(() => _running = false);
        _scrollToEnd();
      }
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Run Command'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _command,
                    autofocus: true,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                    decoration: InputDecoration(
                      labelText: 'Command',
                      hintText: 'e.g. git status',
                      prefixIcon: const Icon(Icons.terminal_rounded, size: 18),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onSubmitted: (_) => _run(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _running ? null : _run,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Run'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 220,
              width: double.infinity,
              decoration: BoxDecoration(
                color: scheme.surfaceVariant,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: _lines.isEmpty
                  ? Center(
                      child: Text(
                        'Output appears here. Runs in ${widget.state.activePane.cwd}',
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    )
                  : Scrollbar(
                      controller: _scroll,
                      child: ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.all(10),
                        itemCount: _lines.length,
                        itemBuilder: (context, i) => Text(
                          _lines[i],
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Disk usage dialog
// ---------------------------------------------------------------------------

Future<void> showDiskUsageDialog(
  BuildContext context,
  AppState state,
  FsEntry entry,
) {
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.all(40),
      child: SizedBox(
        width: 720,
        height: 480,
        child: DiskUsageView(state: state, root: entry.path),
      ),
    ),
  );
}
