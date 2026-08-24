/// Breadcrumb path bar, mirroring `src/ui/pathbar.ts`. Clicking a segment
/// navigates to it; the bar auto-scrolls to the end.
library mariner.pathbar;

import 'package:flutter/material.dart';

import '../core/format.dart' show pathSegments;
import '../core/types.dart';
import 'pane_controller.dart';

class PathBar extends StatefulWidget {
  const PathBar({super.key, required this.pane, required this.onNavigate});

  final PaneController pane;
  final void Function(String location) onNavigate;

  @override
  State<PathBar> createState() => _PathBarState();
}

class _PathBarState extends State<PathBar> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final location = widget.pane.location;
    return ListenableBuilder(
      listenable: widget.pane,
      builder: (context, _) {
        final loc = widget.pane.location ?? '';
        if (widget.pane.kind != LocationKind.directory) {
          return _bar(context, [Seg(loc, _nameOf(loc))], -1);
        }
        final segments = pathSegments(loc);
        final trailing = [
          for (var i = 0; i < segments.length; i++)
            Seg(segments[i], _nameOf(segments[i])),
        ];
        // Keep the scroll position at the end after rebuilds.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) {
            _scroll.jumpTo(_scroll.position.maxScrollExtent);
          }
        });
        return _bar(context, trailing, segments.length);
      },
    );
  }

  Widget _bar(BuildContext context, List<Seg> segs, int count) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 36,
      child: ListView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        children: [
          for (var i = 0; i < segs.length; i++) ...[
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => widget.onNavigate(segs[i].location),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Text(
                  segs[i].label,
                  style: TextStyle(
                    fontSize: 13,
                    color: i == segs.length - 1
                        ? scheme.onSurface
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            if (i < segs.length - 1)
              Icon(Icons.chevron_right,
                  size: 16, color: scheme.onSurfaceVariant),
          ],
        ],
      ),
    );
  }

  String _nameOf(String segment) {
    if (segment == '/') return 'Root';
    if (segment == '/root') return 'root';
    final idx = segment.lastIndexOf('/');
    return idx < 0 ? segment : segment.substring(idx + 1);
  }
}

class Seg {
  const Seg(this.location, this.label);
  final String location;
  final String label;
}
