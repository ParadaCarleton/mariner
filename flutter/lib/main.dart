/// Mariner — a GNOME Files-style file manager, rewritten in Flutter.
///
/// Mirrors the original node-gtk/TypeScript app (see the repo's `src/`
/// directory): grid/list browsing, tabs, dual pane, Quick Look preview,
/// command palette, recursive + ripgrep content search, disk usage sunburst,
/// tags, batch rename, extract & compress, custom actions, operations queue
/// with undo/redo, and more.
library mariner.main;

import 'dart:io';

import 'package:flutter/material.dart';

import 'ui/app_window.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  String? start;
  for (final arg in args) {
    if (arg.startsWith('-')) continue;
    final path = arg.trim();
    if (path.isEmpty) continue;
    if (path == '~') {
      start = homeDirPath();
    } else if (path.startsWith('~/')) {
      start = '${homeDirPath()}/${path.substring(2)}';
    } else if (path.startsWith('/')) {
      start = path;
    }
    break;
  }
  runApp(MarinerApp(startPath: start));
}

/// The user's home directory (mirrors `core/format.dart`'s homeDir).
String homeDirPath() =>
    Platform.environment['HOME'] ??
    (Platform.isWindows
        ? Platform.environment['USERPROFILE'] ?? ''
        : Directory.current.path);

class MarinerApp extends StatelessWidget {
  const MarinerApp({super.key, this.startPath});

  final String? startPath;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF3584E4));
    return MaterialApp(
      title: 'Mariner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        fontFamily: 'Cantarell, Ubuntu, sans-serif',
      ),
      home: AppWindow(startPath: startPath),
    );
  }
}
