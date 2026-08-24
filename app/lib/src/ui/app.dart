//! The root widget: MaterialApp wired to the app state.

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import 'shell.dart';
import 'theme.dart';

class MarinerApp extends StatelessWidget {
  final AppState state;
  const MarinerApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return MaterialApp(
          title: 'Mariner',
          debugShowCheckedModeBanner: false,
          theme: buildMarinerTheme(Brightness.light),
          darkTheme: buildMarinerTheme(Brightness.dark),
          themeMode: themeModeFromPrefs(state.prefs.themeMode),
          home: Shell(state: state),
        );
      },
    );
  }
}
