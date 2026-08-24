import 'package:flutter_test/flutter_test.dart';
import 'package:mariner/core/comparator.dart';
import 'package:mariner/core/format.dart';
import 'package:mariner/core/fuzzy_match.dart';
import 'package:mariner/core/glob.dart';
import 'package:mariner/core/navigation.dart';
import 'package:mariner/core/types.dart';

void main() {
  group('format', () {
    test('formatBytes', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(10 * 1024 * 1024), '10 MB');
    });

    test('formatDateTime', () {
      final now = DateTime.now();
      expect(formatDateTime(now), isNotEmpty);
      expect(formatDateTime(null), '');
      final yesterday = now.subtract(const Duration(days: 1));
      expect(formatDateTime(yesterday), 'Yesterday');
    });

    test('formatPermissions', () {
      final dir = FsEntry(
          path: '/x', name: 'x', kind: EntryKind.directory, mode: 0x41ED);
      expect(formatPermissions(dir), 'drwxr-xr-x');
      final file = FsEntry(
          path: '/x', name: 'x', kind: EntryKind.file, mode: 0x41A4);
      expect(formatPermissions(file), '-rw-r--r--');
    });

    test('tildePath and pathSegments', () {
      expect(tildePath(homeDir), '~');
      expect(tildePath('$homeDir/pics'), '~/pics');
      final segs = pathSegments('/home/user/docs');
      expect(segs, ['/home', '/home/user', '/home/user/docs']);
    });
  });

  group('comparator', () {
    FsEntry entry(String name, {bool dir = false}) => FsEntry(
        path: '/$name',
        name: name,
        kind: dir ? EntryKind.directory : EntryKind.file,
        contentType: 'text/plain');
    FsEntry sized(String name, int size, {bool dir = false}) => FsEntry(
        path: '/$name',
        name: name,
        kind: dir ? EntryKind.directory : EntryKind.file,
        size: size,
        contentType: 'text/plain');

    test('folders first', () {
      final a = sized('aaa.txt', 100);
      final b = entry('bbb', dir: true);
      final list = [a, b];
      sortEntries(list, SortKey.name, false);
      expect(list.first.name, 'bbb');
    });

    test('name sort case-insensitive', () {
      final a = entry('apple.txt');
      final b = entry('Banana.txt');
      final list = [b, a];
      sortEntries(list, SortKey.name, false);
      expect(list.first.name, 'apple.txt');
    });

    test('desc reverses within folders-first', () {
      final a = entry('a.txt');
      final b = entry('b.txt');
      final dir = entry('zzz', dir: true);
      final list = [a, b, dir];
      sortEntries(list, SortKey.name, true);
      expect(list.first.name, 'zzz');
      expect(list[1].name, 'b.txt');
    });

    test('size sort', () {
      final a = sized('a.txt', 10);
      final b = sized('b.txt', 1000);
      final list = [b, a];
      sortEntries(list, SortKey.size, false);
      expect(list.first.name, 'a.txt');
    });
  });

  group('history', () {
    test('back/forward', () {
      final h = History();
      h.visit('/a');
      h.visit('/b');
      expect(h.canGoBack, isTrue);
      expect(h.canGoForward, isFalse);
      expect(h.goBack('/c'), '/b');
      expect(h.goForward('/b'), '/c');
      h.visit('/d'); // clears forward
      expect(h.canGoForward, isFalse);
    });
  });

  group('glob', () {
    test('matcher', () {
      expect(globMatcher('*.png')('PHOTO.PNG'), isTrue);
      expect(globMatcher('*.png')('photo.jpg'), isFalse);
      expect(globMatcher('file?')('file1'), isTrue);
      expect(globMatcher('file?')('file'), isFalse);
      expect(globMatcher('')('anything'), isFalse);
    });
  });

  group('fuzzy', () {
    test('finds subsequence', () {
      final m = fuzzyMatch('dcmnts', 'Documents');
      expect(m, isNotNull);
      expect(m!.positions.length, 7);
    });

    test('typo tolerance', () {
      final m = fuzzyMatch('Documnets', 'Documents',
          const FuzzyOptions(maxTypos: 1));
      expect(m, isNotNull);
    });

    test('rejects non-subsequence', () {
      expect(fuzzyMatch('zzz', 'abc'), isNull);
    });
  });
}
