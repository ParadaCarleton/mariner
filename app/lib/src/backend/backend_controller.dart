//! Locates and spawns the Rust backend binary, then hands out a connected
//! [BackendClient]. If the environment variable MARINER_BACKEND_URL is set
//! (e.g. `MARINER_BACKEND_URL=http://127.0.0.1:8787`), an external backend is
//! used instead of spawning one.

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'api_client.dart';

class BackendController {
  BackendClient? _client;
  Process? _process;
  String? _binaryPath;
  String? _startError;

  BackendClient? get client => _client;
  String? get binaryPath => _binaryPath;
  String? get startError => _startError;

  bool get running => _client != null;

  Future<void> start() async {
    final external = Platform.environment['MARINER_BACKEND_URL'];
    if (external != null && external.isNotEmpty) {
      _client = BackendClient(
        baseUrl: external,
        token: Platform.environment['MARINER_BACKEND_TOKEN'],
      );
      await _waitForHealth(_client!);
      return;
    }

    final binary = _findBinary();
    if (binary == null) {
      _startError = 'mariner-backend binary not found.\n'
          'Build it with:  cd backend && cargo build --release\n'
          'or point MARINER_BACKEND_URL at a running instance.';
      return;
    }
    _binaryPath = binary;

    final port = await _freePort();
    final token = _randomToken();
    _process = await Process.start(binary, [
      '--host', '127.0.0.1',
      '--port', '$port',
      '--token', token,
    ]);
    _process!.stdout.transform(SystemEncoding().decoder).listen((line) {
      // Backend log lines go to the Flutter console.
      // ignore: avoid_print
      print('[mariner-backend] $line');
    });
    _process!.stderr.transform(SystemEncoding().decoder).listen((line) {
      // ignore: avoid_print
      print('[mariner-backend:stderr] $line');
    });
    _process!.exitCode.then((code) {
      // ignore: avoid_print
      print('[mariner-backend] exited with code $code');
    });

    _client = BackendClient(baseUrl: 'http://127.0.0.1:$port', token: token);
    try {
      await _waitForHealth(_client!);
    } catch (e) {
      _startError = 'backend did not answer on port $port: $e';
      _client = null;
    }
  }

  Future<void> stop() async {
    _client?.close();
    _client = null;
    final proc = _process;
    _process = null;
    if (proc == null) return;
    try {
      proc.kill(ProcessSignal.sigterm);
      await proc.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  // -- helpers ---------------------------------------------------------------

  Future<void> _waitForHealth(BackendClient client) async {
    var lastError = '';
    for (var i = 0; i < 60; i++) {
      try {
        final health = await client.getJson('/api/health');
        if (health['ok'] == true) return;
      } catch (e) {
        lastError = e.toString();
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw Exception('backend health check failed: $lastError');
  }

  String? _findBinary() {
    final candidates = <String>[
      // Explicit override.
      Platform.environment['MARINER_BACKEND_BIN'] ?? '',
      // Next to the running app (bundled deployment).
      '${Platform.resolvedExecutable}_mariner-backend',
      '${Platform.resolvedExecutable}/../mariner-backend',
      // Common build output locations relative to the current directory.
      'backend/target/release/mariner-backend',
      '../backend/target/release/mariner-backend',
      'target/release/mariner-backend',
      // On PATH.
      'mariner-backend',
    ];
    for (final c in candidates) {
      if (c.isEmpty) continue;
      if (File(c).existsSync()) return c;
      if (c == 'mariner-backend') {
        try {
          final result = Process.runSync('which', ['mariner-backend']);
          if (result.exitCode == 0) {
            final p = result.stdout.toString().trim();
            if (p.isNotEmpty) return p;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  String _randomToken() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[rng.nextInt(chars.length)]).join();
  }
}
