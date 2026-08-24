//! Horizontal tab strip.

import 'package:flutter/material.dart';

import '../state/app_state.dart';

class TabBarStrip extends StatelessWidget {
  final AppState state;
  const TabBarStrip({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceVariant,
      child: SizedBox(
        height: 38,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          children: <Widget>[
            for (var i = 0; i < state.tabs.length; i++)
              _TabChip(
                label: state.tabs[i].activePane.cwd.split('/').last.isEmpty
                    ? 'Root'
                    : state.tabs[i].activePane.cwd.split('/').last,
                active: i == state.activeTabIndex,
                onTap: () => state.selectTab(i),
                onClose: state.tabs.length > 1 ? () => state.closeTab(i) : null,
              ),
          ],
        ),
      ),
    );
  }
}

class _TabChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  const _TabChip({
    required this.label,
    required this.active,
    required this.onTap,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = active ? scheme.primaryContainer : Colors.transparent;
    final fg = active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(7),
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.only(left: 10, right: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.folder_rounded, size: 14, color: fg),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: fg),
                  ),
                ),
                if (onClose != null)
                  IconButton(
                    icon: const Icon(Icons.close, size: 14),
                    color: fg,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 22, height: 22),
                    tooltip: 'Close tab',
                    onPressed: onClose,
                  )
                else
                  const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
