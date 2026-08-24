//! Bottom status bar: selection summary, free space and the operations
//! queue button.

import 'package:flutter/material.dart';

import '../core/formats.dart';
import '../state/app_state.dart';
import 'operations_view.dart';

class StatusBar extends StatelessWidget {
  final AppState state;
  const StatusBar({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pane = state.activePane;
    final entries = pane.selectedEntries;
    final totalSize = entries.fold<int>(0, (sum, e) => sum + e.size);

    String summary;
    if (entries.isEmpty) {
      summary = '${pane.entries.length} item${pane.entries.length == 1 ? '' : 's'}';
    } else {
      summary = '${entries.length} of ${pane.entries.length} selected'
          '${totalSize > 0 ? ' (${formatSize(totalSize)})' : ''}';
    }

    return Material(
      color: scheme.surfaceVariant,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: <Widget>[
            Text(
              summary,
              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
            ),
            const Spacer(),
            if (pane.freeBytes > 0)
              Text(
                '${formatSize(pane.freeBytes)} free',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
              ),
            const SizedBox(width: 12),
            ListenableBuilder(
              listenable: state.ops,
              builder: (context, _) {
                final active = state.ops.activeOps;
                return IconButton(
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      Icon(
                        active.isEmpty
                            ? Icons.history_rounded
                            : Icons.sync_rounded,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                      if (active.isNotEmpty)
                        Positioned(
                          right: -4,
                          top: -4,
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                            ),
                            constraints: const BoxConstraints(minWidth: 14, minHeight: 14),
                            child: Text(
                              '${active.length}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 8,
                                color: scheme.onPrimary,
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  tooltip: active.isEmpty ? 'Operations' : '${active.length} operation(s) running',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 28, height: 24),
                  onPressed: () => showOperationsSheet(context, state),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
