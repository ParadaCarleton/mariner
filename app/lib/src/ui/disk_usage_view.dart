//! Disk usage analyzer: a slice-and-dice treemap of the folder tree
//! (hover for details, click to drill down).

import 'package:flutter/material.dart';

import '../backend/api_client.dart';
import '../core/formats.dart';
import '../models.dart';
import '../state/app_state.dart';

class DiskUsageView extends StatefulWidget {
  final AppState state;
  final String root;
  const DiskUsageView({super.key, required this.state, required this.root});

  @override
  State<DiskUsageView> createState() => _DiskUsageViewState();
}

class _DiskUsageViewState extends State<DiskUsageView> {
  DuNode? _tree;
  String? _error;
  final List<DuNode> _stack = <DuNode>[];
  DuNode? _hovered;
  int _hoveredPath = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _tree = null;
      _error = null;
      _stack.clear();
    });
    try {
      final j = await widget.state.api.getJson('/api/du', <String, String>{
        'path': widget.root,
      });
      if (!mounted) return;
      setState(() {
        _tree = DuNode.fromJson(j['tree'] as Map<String, dynamic>);
        _stack.add(_tree!);
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  DuNode? get _current => _stack.isEmpty ? null : _stack.last;

  void _drill(DuNode node) {
    if (!node.isDir || node.children.isEmpty) return;
    setState(() {
      _stack.add(node);
      _hovered = null;
    });
  }

  void _up() {
    if (_stack.length <= 1) return;
    setState(() {
      _stack.removeLast();
      _hovered = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: <Widget>[
        Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: scheme.surfaceVariant,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(
            children: <Widget>[
              IconButton(
                icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                tooltip: 'Up',
                onPressed: _stack.length > 1 ? _up : null,
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 18),
                tooltip: 'Rescan',
                onPressed: _load,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (var i = 0; i < _stack.length; i++)
                        Row(
                          children: <Widget>[
                            if (i > 0)
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 15,
                                color: scheme.onSurfaceVariant,
                              ),
                            InkWell(
                              onTap: () => setState(() {
                                _stack.removeRange(i + 1, _stack.length);
                                _hovered = null;
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                                child: Text(
                                  _stack[i].name,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: i == _stack.length - 1
                                        ? FontWeight.w700
                                        : FontWeight.normal,
                                    color: i == _stack.length - 1
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _hovered == null
                    ? (_current == null
                        ? ''
                        : '${formatSize(_current!.size)} — ${_current!.name}')
                    : '${_hovered!.name} — ${formatSize(_hovered!.size)}'
                        ' (${_current != null && _current!.size > 0 ? (_hovered!.size / _current!.size * 100).toStringAsFixed(1) : 0}%)',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Expanded(
          child: _tree == null
              ? (_error != null
                  ? Center(child: Text('Cannot analyze: $_error'))
                  : const Center(child: CircularProgressIndicator()))
              : _Treemap(
                  node: _current!,
                  hovered: _hovered,
                  onHover: (n) {
                    if (n != _hovered) {
                      setState(() => _hovered = n);
                    }
                  },
                  onTap: _drill,
                ),
        ),
      ],
    );
  }
}

/// Slice-and-dice treemap painter.
class _Treemap extends StatelessWidget {
  final DuNode node;
  final DuNode? hovered;
  final ValueChanged<DuNode> onHover;
  final ValueChanged<DuNode> onTap;

  const _Treemap({
    required this.node,
    required this.hovered,
    required this.onHover,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = Rect.fromLTWH(0, 0, constraints.maxWidth, constraints.maxHeight);
        final layout = _layout(node, rect);
        final scheme = Theme.of(context).colorScheme;
        final palette = <Color>[
          scheme.primary,
          scheme.tertiary,
          scheme.secondary,
          const Color(0xFF2E9E5B),
          const Color(0xFFD8753A),
          const Color(0xFF8A5BD8),
          const Color(0xFFC01C28),
        ];
        return MouseRegion(
          onHover: (e) {
            final hit = _hitTest(layout, e.localPosition);
            if (hit != null) onHover(hit);
          },
          onExit: (_) => onHover(node),
          child: GestureDetector(
            onTapUp: (e) {
              final hit = _hitTest(layout, e.localPosition);
              if (hit != null) onTap(hit);
            },
            child: CustomPaint(
              size: Size(constraints.maxWidth, constraints.maxHeight),
              painter: _TreemapPainter(
                layout: layout,
                palette: palette,
                hoveredPath: hovered?.path,
                bg: scheme.surface,
                textColor: scheme.onSurface,
                outline: scheme.outlineVariant,
              ),
            ),
          ),
        );
      },
    );
  }

  List<_RectNode> _layout(DuNode root, Rect rect) {
    final out = <_RectNode>[];
    void walk(DuNode n, Rect r, int depth) {
      out.add(_RectNode(n, r, depth));
      if (depth >= 3 || n.children.isEmpty || n.size == 0) return;
      // Slice-and-dice: alternate horizontal/vertical slices, sorted by size.
      final children = List<DuNode>.of(n.children)..sort((a, b) => b.size.compareTo(a.size));
      final total = n.children.fold<int>(0, (sum, c) => sum + c.size);
      var offset = 0.0;
      final horizontal = depth.isEven;
      for (final child in children) {
        final frac = total == 0 ? 1.0 / children.length : child.size / total;
        final Rect childRect;
        if (horizontal) {
          childRect = Rect.fromLTRB(r.left, r.top + offset, r.right, r.top + offset + r.height * frac);
        } else {
          childRect = Rect.fromLTRB(r.left + offset, r.top, r.left + offset + r.width * frac, r.bottom);
        }
        walk(child, childRect, depth + 1);
        offset += horizontal ? r.height * frac : r.width * frac;
      }
    }

    walk(root, rect, 0);
    return out;
  }

  _RectNode? _hitTest(List<_RectNode> layout, Offset pos) {
    // Reverse order: later (deeper) items win.
    for (final item in layout.reversed) {
      if (item.rect.contains(pos)) return item;
    }
    return null;
  }
}

class _RectNode {
  final DuNode node;
  final Rect rect;
  final int depth;
  const _RectNode(this.node, this.rect, this.depth);
}

class _TreemapPainter extends CustomPainter {
  final List<_RectNode> layout;
  final List<Color> palette;
  final String? hoveredPath;
  final Color bg;
  final Color textColor;
  final Color outline;

  _TreemapPainter({
    required this.layout,
    required this.palette,
    required this.hoveredPath,
    required this.bg,
    required this.textColor,
    required this.outline,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final depthColors = <int, Color>{};
    for (final item in layout) {
      final color = depthColors.putIfAbsent(
        item.depth,
        () => palette[item.depth % palette.length].withOpacity(0.75),
      );
      final isHover = item.node.path == hoveredPath;
      final paint = Paint()
        ..color = isHover ? Color.lerp(color, Colors.white, 0.35)! : color;
      canvas.drawRect(item.rect.deflate(1), paint);
      canvas.drawRect(
        item.rect.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = outline,
      );
      // Label only when the rect is big enough.
      if (item.rect.width > 46 && item.rect.height > 16) {
        final tp = TextPainter(
          text: TextSpan(
            text: item.node.name,
            style: TextStyle(
              fontSize: 10.5,
              color: textColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          maxLines: 1,
          ellipsis: '…',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: item.rect.width - 8);
        tp.paint(
          canvas,
          Offset(item.rect.left + 4, item.rect.top + 3),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_TreemapPainter oldDelegate) {
    return oldDelegate.hoveredPath != hoveredPath ||
        oldDelegate.layout != layout ||
        oldDelegate.bg != bg;
  }
}
