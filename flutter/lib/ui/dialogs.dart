/// Common dialogs: prompts, confirms, properties, batch rename, compress,
/// preferences, shortcuts and about. Mirrors `src/ui/dialogs.ts` and friends.
library mariner.dialogs;

import 'dart:io';

import 'package:flutter/material.dart';

import '../core/format.dart'
    show contentTypeForName, formatBytes, formatDateTime, formatPermissions, formatType;
import '../core/types.dart';
import '../services/launcher.dart'
    show openWithDefault, openWithExec;
import 'pane_controller.dart';

/// A single-line prompt (new folder, rename, bookmark label, ...).
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  String confirmLabel = 'OK',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message != null) ...[
            Text(message, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: controller,
            autofocus: true,
            onSubmitted: (v) => Navigator.of(context).pop(v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(controller.text),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
}

/// A confirm dialog (destructive styling for deletes).
Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'OK',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error)
              : null,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Properties dialog for one or more entries (async folder sizes).
Future<void> showProperties(
    BuildContext context, List<FsEntry> entries, AppServices services) {
  return showDialog<void>(
    context: context,
    builder: (context) => _PropertiesDialog(entries: entries, services: services),
  );
}

class _PropertiesDialog extends StatefulWidget {
  const _PropertiesDialog({required this.entries, required this.services});
  final List<FsEntry> entries;
  final AppServices services;

  @override
  State<_PropertiesDialog> createState() => _PropertiesDialogState();
}

class _PropertiesDialogState extends State<_PropertiesDialog> {
  int? _dirSize;

  @override
  void initState() {
    super.initState();
    final dirs = widget.entries.where((e) => e.isDir).toList();
    if (dirs.isNotEmpty) {
      _loadSize(dirs);
    }
  }

  Future<void> _loadSize(List<FsEntry> dirs) async {
    if (dirs.length == 1) {
      final size = await widget.services.dirSizes.sizeOf(dirs.first.path);
      if (mounted) setState(() => _dirSize = size);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final scheme = Theme.of(context).colorScheme;
    if (entries.isEmpty) {
      return AlertDialog(
        title: const Text('Properties'),
        content: const Text('Nothing selected.'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    }
    final e = entries.first;
    final totalBytes = entries.fold<int>(0, (sum, x) => sum + (x.isDir ? 0 : x.size));

    Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: Text(label,
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
              ),
              Expanded(
                child: Text(value, style: const TextStyle(fontSize: 13)),
              ),
            ],
          ),
        );

    return AlertDialog(
      title: Text(entries.length == 1 ? e.name : '${entries.length} items'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (entries.length == 1) ...[
              row('Type', formatType(e) + (e.isLink ? ' (symbolic link)' : '')),
              row('Location', e.originalPath ?? _parentPath(e.path)),
              row(
                'Size',
                e.isDir
                    ? (_dirSize != null
                        ? formatBytes(_dirSize!)
                        : 'Calculating…')
                    : formatBytes(e.size),
              ),
              if (e.modified != null) row('Modified', formatDateTime(e.modified)),
              if (e.accessed != null) row('Accessed', formatDateTime(e.accessed)),
              if (e.mode != 0) row('Permissions', formatPermissions(e)),
              if (e.owner.isNotEmpty) row('Owner', e.owner),
              if (e.group.isNotEmpty) row('Group', e.group),
            ] else ...[
              row('Count', '${entries.length}'),
              row('Size', formatBytes(totalBytes)),
              row(
                'Folders',
                '${entries.where((x) => x.isDir).length}',
              ),
            ],
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Batch rename: find/replace or numbered patterns with a live preview.
/// Returns the new names (same order as [entries]) or null on cancel.
Future<List<String>?> batchRenameDialog(
    BuildContext context, List<FsEntry> entries) {
  return showDialog<List<String>>(
    context: context,
    builder: (context) => _BatchRenameDialog(entries: entries),
  );
}

class _BatchRenameDialog extends StatefulWidget {
  const _BatchRenameDialog({required this.entries});
  final List<FsEntry> entries;

  @override
  State<_BatchRenameDialog> createState() => _BatchRenameDialogState();
}

class _BatchRenameDialogState extends State<_BatchRenameDialog> {
  bool _numbered = false;
  String _find = '';
  String _replace = '';
  String _prefix = '';
  final TextEditingController _startController = TextEditingController(text: '1');
  int _start = 1;
  int _digits = 3;

  @override
  void dispose() {
    _startController.dispose();
    super.dispose();
  }

  List<String> _preview() {
    final out = <String>[];
    var n = _start;
    for (final e in widget.entries) {
      var name = e.name;
      if (_numbered) {
        final num = n.toString().padLeft(_digits, '0');
        name = '$_prefix$num${_extOf(name)}';
        n++;
      } else {
        name = name.replaceAll(_find, _replace);
      }
      out.add(name);
    }
    return out;
  }

  bool _valid(List<String> names) {
    if (names.any((n) => n.contains('/') || n.trim().isEmpty)) return false;
    return names.toSet().length == names.length;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final names = _preview();
    final valid = _valid(names);
    return AlertDialog(
      title: const Text('Batch rename'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Find & replace')),
                ButtonSegment(value: true, label: Text('Numbered')),
              ],
              selected: {_numbered},
              onSelectionChanged: (s) =>
                  setState(() => _numbered = s.first),
            ),
            const SizedBox(height: 12),
            if (!_numbered) ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'Find'),
                      onChanged: (v) => setState(() => _find = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'Replace with'),
                      onChanged: (v) => setState(() => _replace = v),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'Prefix'),
                      onChanged: (v) => setState(() => _prefix = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      decoration: const InputDecoration(labelText: 'Start at'),
                      controller: _startController,
                      onChanged: (v) => setState(
                          () => _start = int.tryParse(v) ?? 1),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Container(
              height: 220,
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(6),
              ),
              child: ListView.builder(
                itemCount: names.length,
                itemBuilder: (context, i) {
                  final changed = names[i] != widget.entries[i].name;
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.entries[i].name,
                            style: TextStyle(
                                fontSize: 13, color: scheme.onSurfaceVariant),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Icon(Icons.arrow_forward, size: 14),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            names[i],
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight:
                                  changed ? FontWeight.w600 : FontWeight.w400,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.of(context).pop(names)
              : null,
          child: const Text('Rename'),
        ),
      ],
    );
  }
}

/// A compress dialog result: the archive name and its format.
class ArchiveChoice {
  const ArchiveChoice(this.name, this.format);
  final String name;
  final String format;
}

/// Compress dialog: archive name + format.
Future<ArchiveChoice?> compressDialog(
    BuildContext context, List<FsEntry> selection) {
  final controller = TextEditingController(text: _defaultArchiveName(selection));
  String format = 'zip';
  return showDialog<ArchiveChoice>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Compress'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Archive name'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final f in const ['zip', 'tar', 'tar.gz', 'tar.xz', '7z'])
                  ChoiceChip(
                    label: Text(f),
                    selected: format == f,
                    onSelected: (_) => setState(() => format = f),
                  ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(
                ArchiveChoice(controller.text.trim(), format)),
            child: const Text('Compress'),
          ),
        ],
      ),
    ),
  );
}

/// Preferences dialog; [onChanged] is fired whenever a setting changes so the
/// window can push the new view prefs into all panes.
Future<void> showPreferences(BuildContext context, AppServices services,
    {VoidCallback? onChanged}) {
  return showDialog<void>(
    context: context,
    builder: (context) =>
        _PreferencesDialog(services: services, onChanged: onChanged),
  );
}

class _PreferencesDialog extends StatefulWidget {
  const _PreferencesDialog({required this.services, this.onChanged});
  final AppServices services;
  final VoidCallback? onChanged;

  @override
  State<_PreferencesDialog> createState() => _PreferencesDialogState();
}

class _PreferencesDialogState extends State<_PreferencesDialog> {
  late final TextEditingController _terminal =
      TextEditingController(text: widget.services.prefs.prefs.terminal);

  @override
  void dispose() {
    _terminal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    final onChanged = widget.onChanged;
    final prefs = services.prefs.prefs;
    final hidden = prefs.sidebarHidden;
    final sections = <_Section>[
      _Section('computer', 'Computer'),
      _Section('recent', 'Recent'),
      _Section('home', 'Home'),
      _Section('documents', 'Documents'),
      _Section('downloads', 'Downloads'),
      _Section('music', 'Music'),
      _Section('pictures', 'Pictures'),
      _Section('videos', 'Videos'),
      _Section('trash', 'Trash'),
      _Section('bookmarks', 'Bookmarks'),
      _Section('devices', 'Devices'),
      _Section('tags', 'Tags'),
    ];
    return StatefulBuilder(
      builder: (context, setState) {
        Widget toggle(String label, bool value, void Function(bool) onSet) {
          return SwitchListTile(
            dense: true,
            title: Text(label, style: const TextStyle(fontSize: 13)),
            value: value,
            onChanged: (v) {
              onSet(v);
              services.prefs.save();
              onChanged?.call();
              setState(() {});
            },
          );
        }

        return AlertDialog(
          title: const Text('Preferences'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _GroupLabel('View'),
                  toggle('Show hidden files', prefs.showHidden,
                      (v) => prefs.showHidden = v),
                  toggle(
                    'Calculate folder sizes',
                    prefs.dirSizes,
                    (v) {
                      prefs.dirSizes = v;
                      services.dirSizes.clear();
                    },
                  ),
                  const _GroupLabel('Sidebar'),
                  for (final section in sections)
                    toggle(section.label, !hidden.contains(section.id), (v) {
                      if (v) {
                        hidden.remove(section.id);
                      } else {
                        hidden.add(section.id);
                      }
                    }),
                  const _GroupLabel('Features'),
                  toggle(
                    'Enable tags',
                    prefs.tagsEnabled,
                    (v) => prefs.tagsEnabled = v,
                  ),
                  const _GroupLabel('Terminal'),
                  TextField(
                    decoration: const InputDecoration(
                      labelText:
                          'Terminal command template (empty = auto-detect)',
                      hintText: 'gnome-terminal --working-directory=%d',
                    ),
                    controller: _terminal,
                    onSubmitted: (v) {
                      prefs.terminal = v;
                      services.prefs.save();
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

const _shortcutRows = <_Shortcut>[
  _Shortcut('Ctrl+P', 'Command palette'),
  _Shortcut('Ctrl+F', 'Search'),
  _Shortcut('Space', 'Quick Look preview'),
  _Shortcut('F3', 'Toggle split view'),
  _Shortcut('F6 / Alt+W', 'Focus other pane'),
  _Shortcut('Ctrl+L', 'Type a path or ! shell command'),
  _Shortcut('Ctrl+1 / Ctrl+2', 'List / grid view'),
  _Shortcut('F2', 'Rename (batch rename with a multi-selection)'),
  _Shortcut('Ctrl+T / Ctrl+W', 'New / close tab'),
  _Shortcut('Ctrl+R / F5', 'Reload'),
  _Shortcut('Ctrl+H', 'Toggle hidden files'),
  _Shortcut('Ctrl+A', 'Select all'),
  _Shortcut('Ctrl+S', 'Select items matching a pattern'),
  _Shortcut('Ctrl+C / Ctrl+X / Ctrl+V', 'Copy / cut / paste'),
  _Shortcut('Ctrl+Shift+C / Ctrl+Shift+X', 'Copy / move to other pane'),
  _Shortcut('Delete / Shift+Delete', 'Move to trash / delete'),
  _Shortcut('Ctrl+Z / Ctrl+Shift+Z', 'Undo / redo'),
  _Shortcut('Ctrl+Shift+N', 'New folder'),
  _Shortcut('Ctrl+D', 'Add bookmark'),
  _Shortcut('Ctrl+M', 'Create link'),
  _Shortcut('Ctrl+I', 'Properties'),
  _Shortcut('Alt+Left / Alt+Right', 'Back / forward'),
  _Shortcut('Alt+Up', 'Up'),
  _Shortcut('Ctrl+Q', 'Quit'),
];

void showShortcutsDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Keyboard shortcuts'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final shortcut in _shortcutRows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 150,
                      child: Text(keys,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w600)),
                    ),
                    Expanded(
                      child: Text(action,
                          style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

void showAboutDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Mariner'),
      content: const SizedBox(
        width: 380,
        child: Text(
          'Mariner — a GNOME Files-style file manager, rewritten in Flutter.\n\n'
          'Grid/list browsing, tabs, dual pane, Quick Look, command palette, '
          'full-text search, disk usage analyzer, tags, batch rename, '
          'extract & compress and more.\n\n'
          'License: GPL-3.0-or-later',
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// "Open With…" chooser: lists desktop applications whose MimeTypes cover the
/// file (plus an `xdg-open` fallback), mirroring `src/ui/open-with.ts`.
Future<void> showOpenWithDialog(BuildContext context, String path) async {
  final apps = await _appsFor(path);
  final name = _baseName(path);
  final chosen = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Open "$name" with'),
      content: SizedBox(
        width: 420,
        height: 320,
        child: apps.isEmpty
            ? const Center(child: Text('No matching applications found'))
            : ListView(
                children: [
                  for (final app in apps)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.apps, size: 20),
                      title: Text(app.name,
                          style: const TextStyle(fontSize: 13)),
                      onTap: () => Navigator.of(context).pop(app.exec),
                    ),
                  const Divider(),
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.open_in_new, size: 20),
                    title: const Text('Default handler',
                        style: TextStyle(fontSize: 13)),
                    onTap: () => Navigator.of(context).pop('__default__'),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
  if (chosen == '__default__') {
    openWithDefault(path);
  } else if (chosen != null && chosen.isNotEmpty) {
    openWithExec(path, chosen);
  }
}

class _ScoredApp {
  _ScoredApp(this.score, this.app);
  final int score;
  final _DesktopApp app;
}

class _Section {
  const _Section(this.id, this.label);
  final String id;
  final String label;
}

class _Shortcut {
  const _Shortcut(this.keys, this.action);
  final String keys;
  final String action;
}

class _DesktopApp {
  _DesktopApp(this.name, this.exec, this.mimeTypes);
  final String name;
  final String exec;
  final List<String> mimeTypes;
}

Future<List<_DesktopApp>> _appsFor(String path) async {
  final fileType = contentTypeForName(_baseName(path));
  final out = <_ScoredApp>[];
  final dirs = [
    '/usr/share/applications',
    '/usr/local/share/applications',
    '$homeDirPath/.local/share/applications',
  ];
  for (final dir in dirs) {
    final d = Directory(dir);
    if (!d.existsSync()) continue;
    for (final entity in d.listSync()) {
      if (!entity.path.endsWith('.desktop')) continue;
      try {
        final lines = File(entity.path).readAsLinesSync();
        String? name, exec;
        final mimes = <String>[];
        var skip = false;
        for (final line in lines) {
          if (line.startsWith('[')) continue;
          if (line.startsWith('NoDisplay=true') ||
              line.startsWith('Hidden=true') ||
              line.startsWith('Terminal=true')) {
            skip = true;
          }
          if (line.startsWith('Name=') && name == null) name = line.substring(5).trim();
          if (line.startsWith('Exec=') && exec == null) exec = line.substring(5).trim();
          if (line.startsWith('MimeType=')) {
            mimes.addAll(line
                .substring(9)
                .split(';')
                .where((m) => m.trim().isNotEmpty && !m.contains('*')));
          }
        }
        if (skip || name == null || exec == null) continue;
        final match = fileType.isNotEmpty && mimes.contains(fileType);
        out.add(_ScoredApp(match ? 1 : 0, _DesktopApp(name, exec, mimes)));
      } catch (_) {}
    }
  }
  out.sort((a, b) => b.score.compareTo(a.score));
  return [for (final e in out.take(12)) e.app];
}

final String homeDirPath = Platform.environment['HOME'] ??
    (Platform.isWindows ? '' : '/home');

String _extOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return '';
  return name.substring(dot);
}

String _parentPath(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? path : path.substring(0, idx);
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String _defaultArchiveName(List<FsEntry> selection) {
  if (selection.length == 1) {
    final name = selection.first.name;
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }
  return 'archive';
}
