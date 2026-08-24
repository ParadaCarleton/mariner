/// FreeDesktop.org-compatible trash implementation, mirroring the trash
/// support in `src/services/file-operations.ts`.
///
/// Items are moved into `$XDG_DATA_HOME/Trash/files` with a `.trashinfo`
/// companion in `$XDG_DATA_HOME/Trash/info`, which keeps them restorable and
/// interoperable with other file managers on Linux.
library mariner.trash_service;

import 'dart:io';

import '../core/types.dart' show FsEntry, EntryKind;
import 'config.dart';

/// One trashed item.
class TrashEntry {
  const TrashEntry({
    required this.trashPath,
    required this.originalPath,
    required this.name,
    required this.deletedAt,
  });

  final String trashPath;
  final String originalPath;
  final String name;
  final DateTime deletedAt;

  FsEntry toEntry() => FsEntry(
        path: trashPath,
        name: name,
        kind: EntryKind.file,
        originalPath: originalPath,
        deletedAt: deletedAt,
      );
}

class TrashService {
  TrashService({String? rootOverride}) : _rootOverride = rootOverride;

  final String? _rootOverride;

  String get _trashRoot =>
      _rootOverride ??
      (Platform.isLinux ? '${dataDir()}/../Trash' : '${dataDir()}/trash');

  String get _filesDir => '$_trashRoot/files';
  String get _infoDir => '$_trashRoot/info';

  /// Moves [paths] into the trash, returning the resulting [TrashEntry]s so
  /// callers can restore them (undo).
  Future<List<TrashEntry>> trash(List<String> paths) async {
    final entries = <TrashEntry>[];
    for (final path in paths) {
      try {
        final entry = await _trashOne(path);
        if (entry != null) entries.add(entry);
      } catch (_) {}
    }
    return entries;
  }

  Future<TrashEntry?> _trashOne(String path) async {
    Directory(_filesDir).createSync(recursive: true);
    Directory(_infoDir).createSync(recursive: true);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    final name = _baseName(path);
    var destName = name;
    var n = 2;
    while (File('$_filesDir/$destName').existsSync() ||
        Directory('$_filesDir/$destName').existsSync()) {
      final dot = name.lastIndexOf('.');
      destName = dot > 0
          ? '${name.substring(0, dot)}.$n${name.substring(dot)}'
          : '$name.$n';
      n++;
    }
    final dest = '$_filesDir/$destName';
    try {
      final from = File(path);
      final fromDir = Directory(path);
      if (type == FileSystemEntityType.directory) {
        await fromDir.rename(dest);
      } else {
        await from.rename(dest);
      }
    } on FileSystemException {
      // Cross-device fallback: copy then remove.
      await _copyMove(path, dest, type);
    }
    final now = DateTime.now();
    final stamp = '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}T'
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}';
    File('$_infoDir/$destName.trashinfo').writeAsStringSync(
        '[Trash Info]\nVersion=1\nPath=$path\nDeletionDate=$stamp\n');
    return TrashEntry(
      trashPath: dest,
      originalPath: path,
      name: destName,
      deletedAt: now,
    );
  }

  /// Lists trashed items, newest first. Info files without a backing file (or
  /// vice versa) are skipped.
  Future<List<TrashEntry>> list() async {
    final out = <TrashEntry>[];
    try {
      final files = Directory(_filesDir).existsSync()
          ? Directory(_filesDir).listSync()
          : <FileSystemEntity>[];
      for (final entity in files) {
        final name = _baseName(entity.path);
        final info = File('$_infoDir/$name.trashinfo');
        if (!info.existsSync()) continue;
        String? origPath;
        DateTime? deletedAt;
        for (final line in info.readAsLinesSync()) {
          if (line.startsWith('Path=')) {
            origPath = line.substring(5);
          } else if (line.startsWith('DeletionDate=')) {
            deletedAt = DateTime.tryParse(line.substring(13));
          }
        }
        if (origPath == null) continue;
        out.add(TrashEntry(
          trashPath: entity.path,
          originalPath: origPath,
          name: name,
          deletedAt: deletedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        ));
      }
    } catch (_) {}
    out.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return out;
  }

  /// Restores [entry] to its original location (renaming on collision).
  Future<void> restore(TrashEntry entry) async {
    final origDir = Directory(_baseName(entry.originalPath) == '/'
        ? '/'
        : _parent(entry.originalPath));
    if (!origDir.existsSync()) origDir.createSync(recursive: true);
    var target = entry.originalPath;
    var n = 2;
    while (FileSystemEntity.typeSync(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      final dot = entry.name.lastIndexOf('.');
      target = dot > 0
          ? '${_parent(entry.originalPath)}/${entry.name.substring(0, dot)}.$n${entry.name.substring(dot)}'
          : '${_parent(entry.originalPath)}/${entry.name}.$n';
      n++;
    }
    try {
      await File(entry.trashPath).rename(target);
    } on FileSystemException {
      await Directory(entry.trashPath).rename(target);
    }
    File('$_infoDir/${entry.name}.trashinfo').deleteSync();
  }

  /// Permanently removes a trashed item.
  Future<void> deleteForever(TrashEntry entry) async {
    final type = FileSystemEntity.typeSync(entry.trashPath, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(entry.trashPath).delete(recursive: true);
    } else {
      try {
        await File(entry.trashPath).delete();
      } catch (_) {}
    }
    final info = File('$_infoDir/${entry.name}.trashinfo');
    if (info.existsSync()) info.deleteSync();
  }

  /// Empties the trash.
  Future<void> empty() async {
    if (Directory(_filesDir).existsSync()) {
      await Directory(_filesDir).delete(recursive: true);
    }
    if (Directory(_infoDir).existsSync()) {
      await Directory(_infoDir).delete(recursive: true);
    }
    Directory(_filesDir).createSync(recursive: true);
    Directory(_infoDir).createSync(recursive: true);
  }

  Future<void> _copyMove(String src, String dest, FileSystemEntityType type) async {
    if (type == FileSystemEntityType.directory) {
      await _copyDir(Directory(src), dest);
      await Directory(src).delete(recursive: true);
    } else {
      await File(src).copy(dest);
      await File(src).delete();
    }
  }

  Future<void> _copyDir(Directory src, String dest) async {
    await Directory(dest).create(recursive: true);
    await for (final entity in src.list(followLinks: false)) {
      final target = '$dest/${_baseName(entity.path)}';
      if (entity is Directory) {
        await _copyDir(entity, target);
      } else if (entity is Link) {
        final link = File(entity.path);
        final targetPath = link.resolveSymbolicLinksSync();
        await Link(target).create(targetPath);
      } else {
        await File(entity.path).copy(target);
      }
    }
  }
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String _parent(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? '/' : path.substring(0, idx);
}
