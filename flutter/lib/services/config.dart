/// XDG-style paths and tiny JSON persistence helpers (dependency-free).
library mariner.config;

import 'dart:convert';
import 'dart:io';

import '../core/format.dart' show homeDir;

/// Config directory: `$XDG_CONFIG_HOME/mariner` (default `~/.config/mariner`).
String configDir() {
  final xdg = Platform.environment['XDG_CONFIG_HOME'];
  final base = (xdg == null || xdg.isEmpty) ? '$homeDir/.config' : xdg;
  return '$base/mariner';
}

/// Data directory: `$XDG_DATA_HOME/mariner` (default `~/.local/share/mariner`).
String dataDir() {
  final xdg = Platform.environment['XDG_DATA_HOME'];
  final base = (xdg == null || xdg.isEmpty) ? '$homeDir/.local/share' : xdg;
  return '$base/mariner';
}

/// Standard XDG user directory paths (Documents, Downloads, ...), parsed from
/// `~/.config/user-dirs.dirs`. Values are empty when unset or missing.
Map<String, String> xdgUserDirs() {
  final result = <String, String>{};
  final file = File('$homeDir/.config/user-dirs.dirs');
  try {
    if (!file.existsSync()) return result;
    final lines = file.readAsLinesSync();
    for (final line in lines) {
      final m = RegExp(r'^XDG_([A-Z_]+)_DIR="?(.+?)"?\s*$').firstMatch(line);
      if (m == null) continue;
      var value = m.group(2)!.trim();
      if (value.startsWith(r'$HOME')) {
        value = '$homeDir${value.substring(5)}';
      }
      result[m.group(1)!.toLowerCase()] = value;
    }
  } catch (_) {}
  return result;
}

/// Loads a JSON object from the config/data dir, or null.
Map<String, dynamic>? loadJson(String relativePath, {bool data = false}) {
  final file = File('${data ? dataDir() : configDir()}/$relativePath');
  try {
    if (!file.existsSync()) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// Saves [value] as pretty-printed JSON at [relativePath], creating
/// directories as needed. Returns false on failure.
bool saveJson(String relativePath, Object value, {bool data = false}) {
  try {
    final base = Directory(data ? dataDir() : configDir());
    if (!base.existsSync()) base.createSync(recursive: true);
    File('${base.path}/$relativePath').writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(value));
    return true;
  } catch (_) {
    return false;
  }
}
