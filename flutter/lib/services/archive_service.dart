/// Extract & compress via the standard CLI tools (`unzip`, `tar`, `7z`,
/// `rar`), mirroring `src/services/archive-service.ts`.
library mariner.archive_service;

import 'dart:io';

import 'file_operations.dart';

bool isArchive(String name) {
  final lower = name.toLowerCase();
  return lower.endsWith('.zip') ||
      lower.endsWith('.tar.gz') ||
      lower.endsWith('.tgz') ||
      lower.endsWith('.tar.bz2') ||
      lower.endsWith('.tbz2') ||
      lower.endsWith('.tar.xz') ||
      lower.endsWith('.txz') ||
      lower.endsWith('.tar') ||
      lower.endsWith('.7z') ||
      lower.endsWith('.rar') ||
      lower.endsWith('.gz');
}

class ArchiveService {
  /// Extracts [archive] into [destDir], showing a pulsing op in [ops].
  Future<void> extract(String archive, String destDir, FileOperations ops) async {
    final name = _baseName(archive).toLowerCase();
    final op = await ops.startShellOp(
      title: 'Extracting ${_baseName(archive)}',
      command: () => _extractCommand(archive, destDir, name),
    );
    await op.completed;
  }

  /// Compresses [paths] into [archivePath], showing a pulsing op in [ops].
  Future<void> compress(
      List<String> paths, String archivePath, FileOperations ops) async {
    final name = _baseName(archivePath).toLowerCase();
    final op = await ops.startShellOp(
      title: 'Compressing ${_baseName(archivePath)}',
      command: () => _compressCommand(paths, archivePath, name),
    );
    await op.completed;
  }

  FutureProcess _extractCommand(String archive, String destDir, String name) {
    final dest = Directory('$destDir/${_stripArchive(name)}');
    if (name.endsWith('.zip')) {
      return FutureProcess('unzip',
          ['-q', '-o', archive, '-d', dest.path], destDir);
    }
    if (name.endsWith('.tar') ||
        name.endsWith('.tar.gz') ||
        name.endsWith('.tgz') ||
        name.endsWith('.tar.bz2') ||
        name.endsWith('.tbz2') ||
        name.endsWith('.tar.xz') ||
        name.endsWith('.txz')) {
      return FutureProcess('tar', ['-xf', archive, '-C', dest.path], destDir);
    }
    if (name.endsWith('.7z')) {
      return FutureProcess('7z', ['x', '-y', '-o${dest.path}', archive], destDir);
    }
    if (name.endsWith('.rar')) {
      return FutureProcess('rar', ['x', '-y', archive, dest.path], destDir);
    }
    if (name.endsWith('.gz')) {
      final outPath = archive.endsWith('.gz')
          ? archive.substring(0, archive.length - 3)
          : '$archive.out';
      return FutureProcess('gzip', ['-dkf', archive, '-c'], destDir,
          redirectTo: outPath);
    }
    throw UnsupportedError('Unsupported archive: $name');
  }

  FutureProcess _compressCommand(
      List<String> paths, String archivePath, String name) {
    final base = _stripArchive(name);
    if (name.endsWith('.zip')) {
      return FutureProcess('zip', ['-r', '-q', archivePath, ...paths],
          _commonParent(paths));
    }
    if (name.endsWith('.tar.gz') || name.endsWith('.tgz')) {
      return FutureProcess('tar', ['-czf', archivePath, ...paths],
          _commonParent(paths));
    }
    if (name.endsWith('.tar.bz2') || name.endsWith('.tbz2')) {
      return FutureProcess('tar', ['-cjf', archivePath, ...paths],
          _commonParent(paths));
    }
    if (name.endsWith('.tar.xz') || name.endsWith('.txz')) {
      return FutureProcess('tar', ['-cJf', archivePath, ...paths],
          _commonParent(paths));
    }
    if (name.endsWith('.tar')) {
      return FutureProcess('tar', ['-cf', archivePath, ...paths],
          _commonParent(paths));
    }
    if (name.endsWith('.7z')) {
      return FutureProcess('7z', ['a', '-y', archivePath, ...paths],
          _commonParent(paths));
    }
    if (base.isEmpty || name.endsWith('.gz')) {
      return FutureProcess('gzip', ['-kf', ...paths], _commonParent(paths));
    }
    throw UnsupportedError('Unsupported archive: $name');
  }

  String _commonParent(List<String> paths) {
    if (paths.isEmpty) return Directory.current.path;
    var parent = _parent(paths.first);
    for (final p in paths) {
      var cur = _parent(p);
      while (cur != parent && !parent.startsWith(cur)) {
        parent = _parent(parent);
      }
    }
    return parent.isEmpty ? '/' : parent;
  }
}

String _stripArchive(String name) {
  var n = name;
  for (final ext in [
    '.tar.gz', '.tar.bz2', '.tar.xz', '.tgz', '.tbz2', '.txz',
    '.zip', '.tar', '.7z', '.rar', '.gz',
  ]) {
    if (n.endsWith(ext)) return n.substring(0, n.length - ext.length);
  }
  return n;
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String _parent(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? '/' : path.substring(0, idx);
}
