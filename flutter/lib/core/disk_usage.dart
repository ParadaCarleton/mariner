/// Async recursive disk-usage walk for Properties folder sizes and the
/// disk-usage sunburst, mirroring `src/core/disk-usage.ts`.
library mariner.disk_usage;

import 'dart:io';

/// A node in the size tree: one directory plus its measured children.
class DiskNode {
  DiskNode(this.path, this.isDir);

  final String path;
  final bool isDir;
  int size = 0;
  final List<DiskNode> children = [];

  String get name {
    if (path == '/') return '/';
    final idx = path.lastIndexOf(Platform.pathSeparator);
    return idx < 0 ? path : path.substring(idx + 1);
  }
}

/// Total size of a single file/dir without building the tree (Properties).
Future<int> measurePath(String path, {bool Function()? isCancelled}) async {
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.file) {
    try {
      return await File(path).length();
    } catch (_) {
      return 0;
    }
  }
  if (type != FileSystemEntityType.directory) return 0;
  var total = 0;
  try {
    await for (final entity in Directory(path).list(followLinks: false)) {
      if (isCancelled?.call() ?? false) break;
      final t = await entity.stat();
      if (t.type == FileSystemEntityType.directory) {
        total += await measurePath(entity.path, isCancelled: isCancelled);
      } else if (t.type == FileSystemEntityType.file) {
        total += t.size;
      }
    }
  } catch (_) {}
  return total;
}

/// Scans [root] recursively up to [maxDepth] levels, invoking [onProgress]
/// after each directory completes. Returns the root [DiskNode] whose [size]
/// is the subtree total (so the root's total equals the whole tree).
Future<DiskNode> scanTree(
  String root, {
  int maxDepth = 6,
  void Function(DiskNode node)? onProgress,
  bool Function()? isCancelled,
}) async {
  final node = await _scanDir(root, 0, maxDepth, onProgress, isCancelled);
  return node;
}

Future<DiskNode> _scanDir(
  String path,
  int depth,
  int maxDepth,
  void Function(DiskNode)? onProgress,
  bool Function()? isCancelled,
) async {
  final node = DiskNode(path, true);
  try {
    await for (final entity in Directory(path).list(followLinks: false)) {
      if (isCancelled?.call() ?? false) break;
      try {
        final t = await entity.stat();
        if (t.type == FileSystemEntityType.directory) {
          if (depth < maxDepth) {
            final child = await _scanDir(
                entity.path, depth + 1, maxDepth, onProgress, isCancelled);
            node.children.add(child);
            node.size += child.size;
            onProgress?.call(child);
          } else {
            // Still count deeper contents towards the node's total, but
            // without recording children (keeps the sunburst at maxDepth).
            node.size += await measurePath(entity.path,
                isCancelled: isCancelled);
          }
        } else if (t.type == FileSystemEntityType.file) {
          node.size += t.size;
        }
      } catch (_) {
        // Unreadable entry: skip.
      }
    }
  } catch (_) {
    // Unreadable directory: keep whatever we got.
  }
  onProgress?.call(node);
  return node;
}
