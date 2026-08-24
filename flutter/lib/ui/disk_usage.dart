/// Interactive disk-usage sunburst, mirroring `src/ui/sunburst.ts` +
/// `src/ui/disk-usage.ts`: a radial chart drawn with a CustomPainter; hover
/// highlights a wedge with its lineage; clicking a folder wedge drills in.
library mariner.disk_usage;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/disk_usage.dart';
import '../core/format.dart' show formatBytes, tildePath;

/// Opens the analyzer for [path].
Future<void> showDiskUsage(BuildContext context, String path) {
  return showDialog<void>(
    context: context,
    builder: (context) => _DiskUsageDialog(path: path),
  );
}

class _DiskUsageDialog extends StatefulWidget {
  const _DiskUsageDialog({required this.path});
  final String path;

  @override
  State<_DiskUsageDialog> createState() => _DiskUsageDialogState();
}

class _DiskUsageDialogState extends State<_DiskUsageDialog> {
  DiskNode? _root;
  DiskNode? _current;
  DiskNode? _hover;
  bool _cancelled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    try {
      final node = await scanTree(widget.path,
          maxDepth: 6,
          isCancelled: () => _cancelled,
          onProgress: (n) {
            if (mounted && !_cancelled) setState(() {});
          });
      if (mounted && !_cancelled) {
        setState(() {
          _root = node;
          _current = node;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.all(40),
      child: SizedBox(
        width: 720,
        height: 560,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.data_usage, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Analyzing ${_current?.path ?? widget.path}',
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_current != null && _current!.path != widget.path)
                    TextButton.icon(
                      icon: const Icon(Icons.arrow_upward, size: 16),
                      label: const Text('Up'),
                      onPressed: () => setState(() {
                        _current = _parentOf(_current!);
                        _hover = null;
                      }),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (_error != null)
              Expanded(child: Center(child: Text(_error!)))
            else if (_root == null)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(
                child: MouseRegion(
                  onHover: (event) {
                    final node = _hitTest(event.localPosition);
                    if (node != null && node != _hover) {
                      setState(() => _hover = node);
                    }
                  },
                  onExit: (_) => setState(() => _hover = null),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(constraints.maxWidth,
                          constraints.maxHeight);
                      _lastSize = size;
                      return GestureDetector(
                        onTapDown: (d) {
                          final node = _hitTest(d.localPosition);
                          if (node != null && node.isDir && node.children.isNotEmpty) {
                            setState(() {
                              _current = node;
                              _hover = null;
                            });
                          }
                        },
                        child: CustomPaint(
                          size: size,
                          painter: _SunburstPainter(
                            root: _current ?? _root!,
                            hover: _hover,
                            hoveredOf: (n) =>
                                _lineageOf(_current ?? _root!, n),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: _infoLine(scheme),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoLine(ColorScheme scheme) {
    if (_hover != null) {
      final total = (_current ?? _root)?.size ?? 0;
      final pct = total == 0 ? 0 : _hover!.size / total * 100;
      return SizedBox(
        height: 40,
        child: Center(
          child: Text(
            '${tildePath(_hover!.path)} — ${formatBytes(_hover!.size)}'
            ' (${pct.toStringAsFixed(1)}% of ${formatBytes(total)})',
            style: const TextStyle(fontSize: 13),
          ),
        ),
      );
    }
    return SizedBox(
      height: 40,
      child: Center(
        child: Text(
          'Hover a wedge for details · click a folder to drill in',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ),
    );
  }

  DiskNode? _parentOf(DiskNode node) =>
      _findParent(_root ?? node, node) ?? node;

  DiskNode? _findParent(DiskNode current, DiskNode target) {
    for (final child in current.children) {
      if (identical(child, target)) return current;
      final found = _findParent(child, target);
      if (found != null) return found;
    }
    return null;
  }

  /// All nodes on the path from [root] to [target] (for the hover lineage).
  List<DiskNode> _lineageOf(DiskNode root, DiskNode target) {
    final path = <DiskNode>[];
    bool walk(DiskNode n) {
      path.add(n);
      if (identical(n, target)) return true;
      for (final child in n.children) {
        if (walk(child)) return true;
      }
      path.removeLast();
      return false;
    }

    walk(root);
    return path;
  }

  Size _lastSize = Size.zero;

  DiskNode? _hitTest(Offset position) {
    final root = _current ?? _root;
    if (root == null) return null;
    final size = _lastSize;
    if (size == Size.zero) return null;
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.shortestSide / 2 - 2;
    final dx = position.dx - center.dx;
    final dy = position.dy - center.dy;
    final r = math.sqrt(dx * dx + dy * dy);
    if (r > maxRadius) return null;
    var angle = math.atan2(dy, dx);
    if (angle < 0) angle += 2 * math.pi;
    final ringW = maxRadius / (_depthOf(root) + 1);
    final depth = (r / ringW).floor().clamp(0, _depthOf(root));
    final total = root.size;
    if (total <= 0) return null;
    DiskNode? found;
    void walkNode(DiskNode n, int d, double start, double sweep) {
      if (d == depth) {
        final a = angle - start;
        if (a >= 0 && a <= sweep) found = n;
        return;
      }
      var cursor = start;
      for (final child in n.children) {
        final frac = child.size / total;
        final childSweep = sweep * frac;
        if (angle >= cursor && angle < cursor + childSweep) {
          walkNode(child, d + 1, cursor, childSweep);
          return;
        }
        cursor += childSweep;
      }
    }

    walkNode(root, 0, -math.pi / 2, 2 * math.pi);
    return found;
  }

  int _depthOf(DiskNode node) {
    var maxDepth = 0;
    void walk(DiskNode n, int d) {
      if (d > maxDepth) maxDepth = d;
      for (final c in n.children) {
        walk(c, d + 1);
      }
    }

    walk(node, 0);
    return maxDepth;
  }
}

class _SunburstPainter extends CustomPainter {
  _SunburstPainter({required this.root, required this.hover, required this.hoveredOf});

  final DiskNode root;
  final DiskNode? hover;
  final List<DiskNode> Function(DiskNode node) hoveredOf;

  static const _palette = [
    Color(0xFF3584E4), Color(0xFF26A269), Color(0xFFE5A50A),
    Color(0xFFE01B24), Color(0xFF9141AC), Color(0xFFC01C28),
    Color(0xFF63452C), Color(0xFF2E3C6F), Color(0xFF005A88),
    Color(0xFF9A5A1F), Color(0xFF7B60BF), Color(0xFFB2672E),
  ];

  Color _colorFor(DiskNode node) {
    var hash = 0;
    for (final c in node.path.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return _palette[hash % _palette.length];
  }

  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.shortestSide / 2 - 2;
    final maxDepth = _depthOf(root);
    final ringW = maxRadius / (maxDepth + 1);
    final total = root.size;
    final lineage = hover == null ? <DiskNode>[] : hoveredOf(hover!);

    void paintNode(DiskNode node, int depth, double start, double sweep) {
      final r0 = depth * ringW;
      final r1 = (depth + 1) * ringW;
      final color = _colorFor(node);
      final onPath = lineage.contains(node);
      final paint = Paint()
        ..color = hover == null || onPath
            ? color.withValues(alpha: onPath ? 1.0 : 0.85)
            : color.withValues(alpha: 0.45);
      if (depth == 0) {
        canvas.drawCircle(center, r1, paint);
      } else {
        final path = Path()
          ..addArc(Rect.fromCircle(center: center, radius: r1), start, sweep)
          ..arcTo(Rect.fromCircle(center: center, radius: r0),
              start + sweep, -sweep, false)
          ..close();
        canvas.drawPath(path, paint);
      }
      if (sweep < 0.01) return;
      var cursor = start;
      for (final child in node.children) {
        final frac = child.size / total;
        paintNode(child, depth + 1, cursor, sweep * frac);
        cursor += sweep * frac;
      }
    }

    paintNode(root, 0, -math.pi / 2, 2 * math.pi);
  }

  int _depthOf(DiskNode node) {
    var maxDepth = 0;
    void walk(DiskNode n, int d) {
      if (d > maxDepth) maxDepth = d;
      for (final c in n.children) {
        walk(c, d + 1);
      }
    }

    walk(node, 0);
    return maxDepth;
  }

  @override
  bool shouldRepaint(covariant _SunburstPainter old) =>
      old.root != root || old.hover != hover;
}
