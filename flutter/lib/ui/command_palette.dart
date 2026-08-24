/// Ctrl+P command palette: one ranked list of context actions plus
/// recently-visited folders ordered by frecency, mirroring
/// `src/ui/command-palette.ts`.
library mariner.command_palette;

import 'package:flutter/material.dart';

import '../core/format.dart' show homeDir;
import '../core/fuzzy_match.dart';
import '../services/recent_store.dart';

/// One palette entry (action or folder).
class PaletteItem {
  const PaletteItem({
    required this.id,
    required this.label,
    required this.icon,
    this.hint,
    this.subtitle,
    this.boost = false,
  });

  final String id;
  final String label;
  final IconData icon;
  final String? hint;
  final String? subtitle;

  /// Ranks ahead of plain items (filename hits outrank directory hits).
  final bool boost;
}

/// Shows the palette. Returns the id of the chosen item, or null.
Future<String?> showCommandPalette(
  BuildContext context, {
  required List<PaletteItem> items,
  required List<RecentFolder> folders,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => CommandPaletteDialog(items: items, folders: folders),
  );
}

class _Scored {
  _Scored(this.score, this.item);
  final double score;
  final PaletteItem item;
}

class CommandPaletteDialog extends StatefulWidget {
  const CommandPaletteDialog({super.key, required this.items, required this.folders});

  final List<PaletteItem> items;
  final List<RecentFolder> folders;

  @override
  State<CommandPaletteDialog> createState() => _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends State<CommandPaletteDialog> {
  final TextEditingController _query = TextEditingController();
  final Map<String, FuzzyPrepared> _prepared = {};
  final Map<String, FuzzyMatch?> _cache = {};
  String _lastQuery = '';

  List<PaletteItem> _entries() {
    final items = <PaletteItem>[
      ...widget.items,
      for (final f in widget.folders.take(20))
        PaletteItem(
          id: 'folder:${f.path}',
          label: f.path == homeDir ? 'Home' : f.path,
          icon: Icons.folder_outlined,
          subtitle: '${f.visits} visits',
        ),
    ];
    final q = _query.text.trim();
    if (q.isEmpty) return items;
    if (q != _lastQuery) {
      _cache.clear();
      _lastQuery = q;
    }
    final scored = <_Scored>[];
    for (final item in items) {
      _prepared.putIfAbsent(item.label, () => FuzzyPrepared(item.label));
      final match = _cache.putIfAbsent(
          item.label, () => fuzzyMatch(q, item.label, const FuzzyOptions(maxTypos: 1)));
      if (match != null) {
        scored.add(_Scored(match.score + (item.boost ? 0.4 : 0), item));
      }
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return [for (final s in scored.take(30)) s.item];
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final entries = _entries();
    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh,
      insetPadding: const EdgeInsets.symmetric(horizontal: 200, vertical: 80),
      child: SizedBox(
        width: 560,
        height: 480,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: TextField(
                controller: _query,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Type a command or folder…',
                  prefixIcon: Icon(Icons.search),
                  border: InputBorder.none,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (v) {
                  if (entries.isNotEmpty) {
                    Navigator.of(context).pop(entries.first.id);
                  }
                },
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final item = entries[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(item.icon, size: 20),
                    title: Text(item.label,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: item.subtitle == null
                        ? null
                        : Text(item.subtitle!,
                            style: const TextStyle(fontSize: 11)),
                    trailing: item.hint == null
                        ? null
                        : Text(
                            item.hint!,
                            style: TextStyle(
                                fontSize: 11, color: scheme.onSurfaceVariant),
                          ),
                    onTap: () => Navigator.of(context).pop(item.id),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
