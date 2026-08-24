// Mariner — a GNOME Files–style file manager.
//
// Frontend: Flutter (this app). Backend: the Rust `mariner-backend` server in
// `../backend`, which this app locates and launches automatically. All
// filesystem work goes through the backend's HTTP API, so the frontend has
// zero third-party packages and runs on Linux, macOS and Windows.

import 'package:flutter/material.dart';

import 'src/backend/backend_controller.dart';
import 'src/state/app_state.dart';
import 'src/ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final backend = BackendController();
  await backend.start();

  if (!backend.running) {
    runApp(BackendErrorApp(message: backend.startError ?? 'Unknown error'));
    return;
  }

  final state = AppState(api: backend.client!);
  runApp(MarinerApp(state: state));
}

/// Shown when the Rust backend cannot be started.
class BackendErrorApp extends StatelessWidget {
  final String message;
  const BackendErrorApp({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mariner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3584E4))),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.extension_off_rounded, size: 56, color: Color(0xFFC01C28)),
                const SizedBox(height: 14),
                const Text(
                  'Could not start the Mariner backend',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Build it with:  cd backend && cargo build --release',
                  style: TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
