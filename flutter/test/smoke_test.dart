import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mariner/main.dart';
import 'package:mariner/ui/app_window.dart';
import 'package:mariner/ui/directory_view.dart';

void main() {
  testWidgets('app boots and shows the window shell', (tester) async {
    final temp = Directory.systemTemp.createTempSync('mariner-test-');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/hello.txt').writeAsStringSync('hi');
    Directory('${temp.path}/sub').createSync();

    await tester.pumpWidget(MarinerApp(startPath: temp.path));
    // Let the async directory listing settle.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AppWindow), findsOneWidget);
    expect(find.byType(DirectoryView), findsOneWidget);
    expect(find.byIcon(Icons.more_vert), findsOneWidget);
  });

  testWidgets('Ctrl+P opens the command palette', (tester) async {
    final temp = Directory.systemTemp.createTempSync('mariner-test-');
    addTearDown(() => temp.deleteSync(recursive: true));

    await tester.pumpWidget(MarinerApp(startPath: temp.path));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Go to Home'), findsOneWidget);
    expect(find.text('New tab'), findsOneWidget);
  });
}
