//! Breadcrumb path bar.

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/pane_state.dart';

class PathBar extends StatelessWidget {
  final AppState state;
  final PaneState pane;
  const PathBar({super.key, required this.state, required this.pane});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = <String>[];
    final path = pane.cwd;
    if (path != '/') {
      final trimmed = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
      parts.addAll(trimmed.split('/').where((s) => s.isNotEmpty));
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: <Widget>[
          _crumb(context, scheme, '/', Icons.computer_rounded, path == '/',
              () => state.navigate('/')),
          for (var i = 0; i < parts.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Icon(Icons.chevron_right_rounded, size: 16, color: scheme.onSurfaceVariant),
            ),
            _crumb(
              context,
              scheme,
              parts[i],
              i == parts.length - 1 ? Icons.folder_rounded : null,
              i == parts.length - 1,
              () {
                var p = '/';
                for (var j = 0; j <= i; j++) {
                  p = p == '/' ? '/${parts[j]}' : '$p/${parts[j]}';
                }
                state.navigate(p);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _crumb(
    BuildContext context,
    ColorScheme scheme,
    String label,
    IconData? icon,
    bool current,
    VoidCallback onTap,
  ) {
    final fg = current ? scheme.primary : scheme.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...[
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: fg,
                fontWeight: current ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
