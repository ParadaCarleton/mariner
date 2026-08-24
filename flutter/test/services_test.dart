import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mariner/core/types.dart';
import 'package:mariner/services/directory_service.dart';
import 'package:mariner/services/file_operations.dart';
import 'package:mariner/services/recent_store.dart';
import 'package:mariner/services/trash_service.dart';
import 'package:mariner/services/undo_service.dart';

Directory tempDir(String prefix) => Directory.systemTemp.createTempSync(prefix);

void main() {
  group('DirectoryService', () {
    test('lists, hides hidden files, sorts folders first', () async {
      final dir = tempDir('mariner-dir-');
      addTearDown(() => dir.deleteSync(recursive: true));
      Directory('${dir.path}/folder').createSync();
      File('${dir.path}/b.txt').writeAsStringSync('1');
      File('${dir.path}/a.txt').writeAsStringSync('2');
      File('${dir.path}/.hidden').writeAsStringSync('secret');

      final service = DirectoryService();
      addTearDown(service.dispose);
      await service.load(dir.path,
          showHidden: false, sortKey: SortKey.name, sortDesc: false);

      expect(service.state, LoadState.ready);
      final names = [for (final e in service.entries) e.name];
      expect(names, ['folder', 'a.txt', 'b.txt']);
      expect(names.contains('.hidden'), isFalse);

      await service.load(dir.path,
          showHidden: true, sortKey: SortKey.name, sortDesc: false);
      final withHidden = [for (final e in service.entries) e.name];
      expect(withHidden.contains('.hidden'), isTrue);
    });

    test('reports errors for missing dirs', () async {
      final service = DirectoryService();
      addTearDown(service.dispose);
      await service.load('/definitely/not/a/dir',
          showHidden: false, sortKey: SortKey.name, sortDesc: false);
      expect(service.state, LoadState.error);
    });
  });

  group('SearchService', () {
    test('finds matches recursively, breadth-first', () async {
      final dir = tempDir('mariner-search-');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}/notes.txt').writeAsStringSync('x');
      Directory('${dir.path}/sub').createSync();
      File('${dir.path}/sub/notes2.md').writeAsStringSync('x');
      File('${dir.path}/sub/.hidden').writeAsStringSync('x');

      final service = SearchService();
      addTearDown(service.cancel);
      final session = service.start(
          root: dir.path,
          query: 'notes',
          showHidden: false,
          filter: const SearchFilter());
      await _waitFor(session.done);
      expect(session.state, LoadState.ready);
      expect(session.matches.map((e) => e.name).toList(),
          containsAll(['notes.txt', 'notes2.md']));
      expect(session.matches.length, 2);
    });
  });

  group('TrashService', () {
    test('trash -> list -> restore round-trip', () async {
      final dir = tempDir('mariner-trash-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final trashRoot = Directory('${dir.path}/Trash');
      final service = TrashService(rootOverride: trashRoot.path);

      final file = File('${dir.path}/doomed.txt')..writeAsStringSync('x');
      final entries = await service.trash([file.path]);
      expect(entries.length, 1);
      expect(File(file.path).existsSync(), isFalse);

      final listed = await service.list();
      expect(listed.length, 1);
      expect(listed.first.originalPath, file.path);

      await service.restore(listed.first);
      expect(File(file.path).existsSync(), isTrue);
      expect((await service.list()).length, 0);
    });
  });

  group('FileOperations', () {
    test('newFolder + rename + delete with undo', () async {
      final dir = tempDir('mariner-ops-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final undo = UndoService();
      final ops = FileOperations(undo,
          trashService: TrashService(rootOverride: '${dir.path}/Trash'));

      final folder = await ops.newFolder(dir.path, 'hello');
      expect(folder.status, OpStatus.done);
      expect(Directory('${dir.path}/hello').existsSync(), isTrue);

      final renamed = await ops.rename('${dir.path}/hello', 'world');
      expect(renamed.status, OpStatus.done);
      expect(Directory('${dir.path}/world').existsSync(), isTrue);
      expect(Directory('${dir.path}/hello').existsSync(), isFalse);

      await undo.undo();
      expect(Directory('${dir.path}/hello').existsSync(), isTrue);
      expect(Directory('${dir.path}/world').existsSync(), isFalse);
      await undo.undo();
      expect(Directory('${dir.path}/hello').existsSync(), isFalse);
    });

    test('copy with collision auto-rename', () async {
      final dir = tempDir('mariner-copy-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ops = FileOperations(UndoService(),
          trashService: TrashService(rootOverride: '${dir.path}/Trash'));
      File('${dir.path}/a.txt').writeAsStringSync('data');
      Directory('${dir.path}/dest').createSync();

      final op = await ops.copyFiles(['${dir.path}/a.txt'], '${dir.path}/dest');
      expect(op.status, OpStatus.done);
      await ops.copyFiles(['${dir.path}/a.txt'], '${dir.path}/dest');
      expect(File('${dir.path}/dest/a (1).txt').existsSync(), isTrue);
    });
  });

  group('RecentStore', () {
    test('frecency ranking', () {
      final store = RecentStore();
      store.visit('/tmp/folder-a');
      store.visit('/tmp/folder-a');
      store.visit('/tmp/folder-b');
      expect(store.folders.length, greaterThanOrEqualTo(2));
      expect(store.folders.first.path, '/tmp/folder-a');
    });
  });
}

Future<void> _waitFor(bool Function() done) async {
  for (var i = 0; i < 200; i++) {
    if (done()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('timed out');
}
