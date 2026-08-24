//! One pane: a framed column containing the file view plus the floating
//! status pill (type-ahead query / selection summary).

import 'package:flutter/material.dart';

import '../core/formats.dart';
import '../state/app_state.dart';
import '../state/pane_state.dart';
import 'file_view.dart';

class PaneView extends StatelessWidget {
  final AppState state;
  final PaneState pane;
  final bool focused;

  const PaneView({super.key, required this.state, required this.pane, required this.focused});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: focused
            ? Border.all(color: scheme.primary, width: 1.5)
            : Border.all(color: scheme.outlineVariant, width: 1),
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: FileView(state: state, pane: pane),
          ),
          // The pill reflects pane-local state (selection / type-ahead /
          // search), so it listens to the pane directly.
          AnimatedBuilder(
            animation: pane,
            builder: (context, _) {
              if (pane.typeaheadQuery.isEmpty &&
                  pane.selectionCount == 0 &&
                  !pane.searchingNow) {
                return const SizedBox.shrink();
              }
              return Positioned(
                right: 10,
                bottom: 10,
                child: _FloatingPill(state: state, pane: pane),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _FloatingPill extends StatelessWidget {
  final AppState state;
  final PaneState pane;
  const _FloatingPill({required this.state, required this.pane});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String text;
    IconData? icon;
    if (pane.typeaheadQuery.isNotEmpty) {
      final match = pane.typeaheadMatch;
      text = match != null
          ? '“${pane.typeaheadQuery}” → ${match.name}'
          : '“${pane.typeaheadQuery}”';
      icon = Icons.keyboard_rounded;
    } else if (pane.searchingNow) {
      text = 'Searching…';
      icon = Icons.search_rounded;
    } else {
      final entries = pane.selectedEntries;
      final total = entries.fold<int>(0, (sum, e) => sum + e.size);
      text = entries.isEmpty
          ? '${pane.entries.length} item${pane.entries.length == 1 ? '' : 's'}'
          : '${entries.length} item${entries.length == 1 ? '' : 's'} selected'
              '${total > 0 ? ' (${formatSize(total)})' : ''}';
      icon = Icons.check_circle_outline_rounded;
    }
    return Material(
      color: scheme.inverseSurface.withOpacity(0.92),
      borderRadius: BorderRadius.circular(16),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...[
              Icon(icon, size: 14, color: scheme.onInverseSurface),
              const SizedBox(width: 6),
            ],
            Text(
              text,
              style: TextStyle(fontSize: 12.5, color: scheme.onInverseSurface),
            ),
          ],
        ),
      ),
    );
  }
}
