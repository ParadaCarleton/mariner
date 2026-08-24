/// Time-sliced file operations with progress, cancellation and undo,
/// mirroring `src/services/file-operations.ts`.
library mariner.file_operations;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'trash_service.dart';
import 'undo_service.dart';

enum OpStatus { running, pausing, done, cancelled, error }

/// One running (or finished) operation, shown in the operations queue.
class FileOp extends ChangeNotifier {
  FileOp(this.id, this.title);

  final int id;
  final String title;
  OpStatus status = OpStatus.running;

  /// 0..1 when known; null while indeterminate.
  double? progress;
  int doneItems = 0;
  int totalItems = 0;
  String? error;
  final Completer<void> _done = Completer<void>();

  bool _cancelled = false;
  bool _paused = false;
  final Completer<void> _resume = Completer<void>();

  /// Fires when the operation finishes (done/cancelled/error).
  Future<void> get completed => _done.future;

  bool get isCancelled => _cancelled;
  bool get isPaused => _paused;

  void cancel() {
    if (status != OpStatus.running) return;
    _cancelled = true;
    _resume.complete();
    notifyListeners();
  }

  void pause() {
    if (status != OpStatus.running || _paused) return;
    _paused = true;
    notifyListeners();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _resume.complete();
    notifyListeners();
  }

  /// Waits while the op is paused (called from the copy loop).
  Future<void> waitWhilePaused() async {
    if (!_paused) return;
    await _resume.future;
    if (_paused) {
      // Re-paused; loop.
      return waitWhilePaused();
    }
  }

  void _setProgress(int doneBytes, int totalBytes) {
    if (totalBytes > 0) progress = doneBytes / totalBytes;
    notifyListeners();
  }

  void _finish(OpStatus status, {String? error}) {
    this.status = status;
    this.error = error;
    if (status == OpStatus.done) progress = 1;
    if (!_done.isCompleted) _done.complete();
    notifyListeners();
  }
}

/// A command to run as a pulsing shell op (archives, etc.).
class FutureProcess {
  FutureProcess(this.executable, this.arguments, this.workingDirectory,
      {this.redirectTo});

  final String executable;
  final List<String> arguments;
  final String workingDirectory;

  /// When set, stdout is written to this file instead of discarded.
  final String? redirectTo;
}

/// A planned copy/move: source and (already collision-resolved) destination.
class PlannedCopy {
  const PlannedCopy(this.src, this.dest);
  final String src;
  final String dest;
}

class FileOperations extends ChangeNotifier {
  FileOperations(this.undo, {TrashService? trashService})
      : trash = trashService ?? TrashService();

  final UndoService undo;
  final TrashService trash;

  final List<FileOp> ops = [];
  int _nextId = 1;

  void _notify() => notifyListeners();

  FileOp _start(String title) {
    final op = FileOp(_nextId++, title);
    ops.insert(0, op);
    _notify();
    return op;
  }

  void _done(FileOp op, OpStatus status, {String? error}) {
    op._finish(status, error: error);
    _notify();
  }

  /// Removes finished ops from the queue.
  void clearFinished() {
    ops.removeWhere((op) => op.status != OpStatus.running);
    _notify();
  }

  // --- Copy ---------------------------------------------------------------

  /// Copies [srcPaths] into [destDir] (auto-renaming on collision unless
  /// [replace] is set). Pushes an undo action that deletes the copies.
  Future<FileOp> copyFiles(List<String> srcPaths, String destDir,
      {bool replace = false, bool cut = false}) async {
    final title = cut ? 'Move ${_n(srcPaths)}' : 'Copy ${_n(srcPaths)}';
    final op = _start(title);
    final planned = <PlannedCopy>[];
    try {
      // Plan destinations up front so collisions resolve consistently.
      for (final src in srcPaths) {
        final dest = _uniqueDest(src, destDir);
        planned.add(PlannedCopy(src, dest));
      }
      // Measure total bytes for progress.
      op.doneItems = 0;
      op.totalItems = planned.length;
      var totalBytes = 0;
      for (final p in planned) {
        totalBytes += await _treeSize(p.src, () => op.isCancelled);
        if (op.isCancelled) return _finishCancelled(op);
      }
      var doneBytes = 0;
      for (final p in planned) {
        if (op.isCancelled) return _finishCancelled(op);
        await op.waitWhilePaused();
        if (replace && (await FileSystemEntity.type(p.dest, followLinks: false)) !=
            FileSystemEntityType.notFound) {
          await _deletePath(p.dest);
        }
        await _copyPath(p.src, p.dest, op, () => doneBytes, (v) => doneBytes = v,
            totalBytes, cut);
        op.doneItems++;
        op._setProgress(doneBytes, totalBytes);
      }
      if (cut) {
        for (final p in planned) {
          await _deletePath(p.src);
        }
        undo.push(UndoAction(
          label: 'Move ${_n(srcPaths)}',
          undo: () async {
            for (final p in planned.reversed) {
              await _renamePath(p.dest, p.src);
            }
          },
          redo: () async {
            for (final p in planned) {
              await _renamePath(p.src, p.dest);
            }
          },
        ));
      } else {
        undo.push(UndoAction(
          label: 'Copy ${_n(srcPaths)}',
          undo: () => _deletePlanned(planned),
          redo: () => copyFiles(srcPaths, destDir, replace: false),
        ));
      }
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  // --- Delete / trash -----------------------------------------------------

  /// Moves [paths] to the trash. Pushes undo (restore).
  Future<List<TrashEntry>> trashFiles(List<String> paths) async {
    final op = _start('Trash ${_n(paths)}');
    op.totalItems = paths.length;
    late List<TrashEntry> entries;
    try {
      entries = await trash.trash(paths);
      op.doneItems = entries.length;
      undo.push(UndoAction(
        label: 'Trash ${_n(paths)}',
        undo: () async {
          for (final e in entries.reversed) {
            await trash.restore(e);
          }
        },
        redo: () async {
          await trash.trash([for (final e in entries) e.originalPath]);
        },
      ));
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return entries;
  }

  /// Permanently deletes [paths] (no undo).
  Future<FileOp> deleteFiles(List<String> paths) async {
    final op = _start('Delete ${_n(paths)}');
    op.totalItems = paths.length;
    try {
      for (final path in paths) {
        if (op.isCancelled) return _finishCancelled(op);
        await _deletePath(path);
        op.doneItems++;
        op._setProgress(op.doneItems, op.totalItems);
      }
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  // --- Rename / new / links ----------------------------------------------

  /// Renames [path] to [newName] (same directory). Undoable.
  Future<FileOp> rename(String path, String newName) async {
    final op = _start('Rename ${_baseName(path)}');
    try {
      final dest = '${_parent(path)}/$newName';
      await _renamePath(path, dest);
      undo.push(UndoAction(
        label: 'Rename ${_baseName(path)}',
        undo: () => _renamePath(dest, path),
        redo: () => _renamePath(path, dest),
      ));
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  /// Creates a folder [name] inside [parent]. Undoable.
  Future<FileOp> newFolder(String parent, String name) async {
    final op = _start('New folder $name');
    try {
      final path = '$parent/$name';
      await Directory(path).create();
      undo.push(UndoAction(
        label: 'New folder $name',
        undo: () => Directory(path).delete(recursive: true),
        redo: () => Directory(path).create(),
      ));
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  /// Creates symlinks to [paths] in [destDir]. Undoable.
  Future<FileOp> createLink(List<String> paths, String destDir) async {
    final op = _start('Create link');
    op.totalItems = paths.length;
    try {
      for (final src in paths) {
        if (op.isCancelled) return _finishCancelled(op);
        final dest = _uniqueDest(src, destDir);
        await Link(dest).create(src);
        op.doneItems++;
        op._setProgress(op.doneItems, op.totalItems);
      }
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  /// Restores a trashed item to its original location. Undoable.
  Future<FileOp> restoreTrash(TrashEntry entry) async {
    final op = _start('Restore ${entry.name}');
    try {
      await trash.restore(entry);
      undo.push(UndoAction(
        label: 'Restore ${entry.name}',
        undo: () => trash.trash([entry.originalPath]),
        redo: () => trash.restore(entry),
      ));
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  /// Empties the trash.
  Future<FileOp> emptyTrash() async {
    final op = _start('Empty trash');
    try {
      await trash.empty();
      _done(op, OpStatus.done);
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  // --- Shell ops (archives, custom actions) ------------------------------

  /// Runs a CLI command as a pulsing op. Cancel kills the child process.
  Future<FileOp> startShellOp({
    required String title,
    required FutureProcess Function() command,
    void Function(String line)? onOutput,
  }) async {
    final op = _start(title);
    try {
      final spec = command();
      final process = await Process.start(spec.executable, spec.arguments,
          workingDirectory: spec.workingDirectory,
          mode: ProcessStartMode.normal);
      if (spec.redirectTo != null) {
        final sink = File(spec.redirectTo!).openWrite();
        process.stdout.pipe(sink);
      } else {
        process.stdout.listen((_) {});
      }
      process.stderr
          .transform(const SystemEncoding().decoder)
          .transform(const LineSplitter())
          .listen((line) => onOutput?.call(line));
      // Cancel support: kill the child on cancel; stop polling on exit.
      final cancelTimer = Timer.periodic(const Duration(milliseconds: 200), (t) {
        if (op.isCancelled) {
          try {
            process.kill(ProcessSignal.sigterm);
          } catch (_) {}
          t.cancel();
        }
      });
      op.addListener(() {
        if (op.isCancelled) {
          try {
            process.kill(ProcessSignal.sigterm);
          } catch (_) {}
          cancelTimer.cancel();
        }
      });
      final code = await process.exitCode;
      cancelTimer.cancel();
      if (op.isCancelled) {
        _done(op, OpStatus.cancelled);
      } else if (code == 0) {
        _done(op, OpStatus.done);
      } else {
        _done(op, OpStatus.error, error: 'Exited with code $code');
      }
    } catch (e) {
      _done(op, OpStatus.error, error: '$e');
    }
    return op;
  }

  // --- Internals ----------------------------------------------------------

  FileOp _finishCancelled(FileOp op) {
    _done(op, OpStatus.cancelled);
    return op;
  }

  Future<void> _renamePath(String src, String dest) async {
    try {
      final type = FileSystemEntity.typeSync(src, followLinks: false);
      if (type == FileSystemEntityType.directory) {
        await Directory(src).rename(dest);
      } else {
        await File(src).rename(dest);
      }
    } on FileSystemException {
      await _copyMovePath(src, dest);
    }
  }

  Future<void> _copyMovePath(String src, String dest) async {
    final type = FileSystemEntity.typeSync(src, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await _copyDirPlain(src, dest);
      await Directory(src).delete(recursive: true);
    } else {
      await File(src).copy(dest);
      await File(src).delete();
    }
  }

  Future<void> _copyDirPlain(String src, String dest) async {
    await Directory(dest).create(recursive: true);
    await for (final entity in Directory(src).list(followLinks: false)) {
      final target = '$dest/${_baseName(entity.path)}';
      if (entity is Directory) {
        await _copyDirPlain(entity.path, target);
      } else if (entity is Link) {
        try {
          await Link(target).create(await File(entity.path).resolveSymbolicLinks());
        } catch (_) {}
      } else {
        await File(entity.path).copy(target);
      }
    }
  }

  Future<void> _deletePlanned(List<PlannedCopy> planned) async {
    for (final p in planned.reversed) {
      await _deletePath(p.dest);
    }
  }

  /// A destination path for [src] inside [destDir], auto-renaming on
  /// collisions (`name (1).ext`).
  String _uniqueDest(String src, String destDir) {
    final name = _baseName(src);
    var target = '$destDir/$name';
    var n = 1;
    while (FileSystemEntity.typeSync(target, followLinks: false) !=
        FileSystemEntityType.notFound) {
      final dot = name.lastIndexOf('.');
      target = dot > 0
          ? '$destDir/${name.substring(0, dot)} ($n)${name.substring(dot)}'
          : '$destDir/$name ($n)';
      n++;
    }
    return target;
  }

  Future<int> _treeSize(String path, bool Function() cancelled) async {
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
        if (cancelled()) break;
        total += await _treeSize(entity.path, cancelled);
      }
    } catch (_) {}
    return total;
  }

  Future<void> _copyPath(
      String src,
      String dest,
      FileOp op,
      int Function() doneBytes,
      void Function(int) setDoneBytes,
      int totalBytes,
      bool cut) async {
    final type = await FileSystemEntity.type(src, followLinks: false);
    if (op.isCancelled) return;
    if (type == FileSystemEntityType.directory) {
      await _copyDir(src, dest, op, () => doneBytes(), totalBytes, cut,
          (v) => setDoneBytes(v));
    } else if (type == FileSystemEntityType.link) {
      try {
        await Link(dest).create(await File(src).resolveSymbolicLinks());
      } catch (_) {
        await Link(dest).create(src);
      }
    } else if (type == FileSystemEntityType.file) {
      await _copyFileChunked(src, dest, op, () => doneBytes(),
          (v) => setDoneBytes(v), totalBytes);
    }
  }

  void _copyDir(
      String src,
      String dest,
      FileOp op,
      int Function() doneBytes,
      int totalBytes,
      bool cut,
      void Function(int) setDoneBytes) async {
    await Directory(dest).create(recursive: true);
    await for (final entity in Directory(src).list(followLinks: false)) {
      if (op.isCancelled) return;
      await op.waitWhilePaused();
      final target = '$dest/${_baseName(entity.path)}';
      if (entity is Directory) {
        await _copyDir(entity.path, target, op, doneBytes, totalBytes, cut,
            setDoneBytes);
      } else if (entity is Link) {
        try {
          await Link(target).create(await File(entity.path).resolveSymbolicLinks());
        } catch (_) {}
      } else {
        await _copyFileChunked(entity.path, target, op, doneBytes, setDoneBytes,
            totalBytes);
      }
    }
  }

  Future<void> _copyFileChunked(String src, String dest, FileOp op,
      int Function() doneBytes, void Function(int) setDoneBytes,
      int totalBytes) async {
    var input = await File(src).open();
    var output = await File(dest).open(mode: FileMode.write);
    try {
      while (!op.isCancelled) {
        await op.waitWhilePaused();
        final bytes = await input.read(1 << 20);
        if (bytes.isEmpty) break;
        await output.writeFrom(bytes);
        setDoneBytes(doneBytes() + bytes.length);
        op._setProgress(doneBytes(), totalBytes);
      }
    } finally {
      await input.close();
      await output.close();
    }
  }

  Future<void> _deletePath(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else if (type == FileSystemEntityType.link) {
      try {
        await Link(path).delete();
      } catch (_) {
        await File(path).delete();
      }
    } else if (type == FileSystemEntityType.file) {
      await File(path).delete();
    }
  }
}

String _n(List<String> paths) => paths.length == 1 ? _baseName(paths.first) : '${paths.length} items';

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}

String _parent(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx <= 0 ? '/' : path.substring(0, idx);
}
