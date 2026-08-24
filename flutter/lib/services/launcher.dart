/// Host-integration helpers: open files with the default app, open a terminal
/// in a folder, and set a wallpaper. Thin wrappers over the platform's own
/// tools so there are no native plugins.
library mariner.launcher;

import 'dart:convert';
import 'dart:io';

/// Opens [path] with the platform default handler (detached: Mariner must not
/// block on it).
Future<void> openWithDefault(String path) async {
  if (Platform.isMacOS) {
    await Process.start('open', [path]);
  } else if (Platform.isWindows) {
    await Process.start('cmd', ['/c', 'start', '', path]);
  } else {
    await Process.start('xdg-open', [path]);
  }
}

/// Opens a folder in a new window using the platform file manager when
/// [path] is a directory (used by "Open in New Tab" fallback and archives).
Future<void> showInFileManager(String path) => openWithDefault(path);

/// Runs [execTemplate] (a `.desktop`-style Exec line) with `%f`/`%u`
/// substitutions against [path], detached.
Future<void> openWithExec(String path, String execTemplate) async {
  var exec = execTemplate.replaceAll('%f', path);
  exec = exec.replaceAll('%F', path);
  exec = exec.replaceAll('%u', Uri.file(path).toString());
  exec = exec.replaceAll('%U', Uri.file(path).toString());
  exec = exec.replaceAll('%i', '');
  exec = exec.replaceAll('%c', 'Mariner');
  exec = exec.replaceAll('%k', '');
  exec = exec.replaceAll('%%', '%');
  await Process.start('/bin/sh', ['-c', exec], mode: ProcessStartMode.detached);
}

/// Spawns the user's terminal (or a detected default) in [dir]. The terminal
/// stays open after the command (bare `!!` and "Open in Terminal").
Future<void> openTerminal(String dir, String template) async {
  final cmd = template.trim();
  if (cmd.isNotEmpty) {
    final expanded = _substitute(cmd, dir);
    try {
      await Process.start('/bin/sh', ['-c', expanded],
          workingDirectory: dir, mode: ProcessStartMode.detached);
      return;
    } catch (_) {}
  }
  final candidates = <List<String>>[
    ['gnome-terminal', '--working-directory=$dir'],
    if (Platform.isMacOS) ['open', '-a', 'Terminal', dir],
    ['konsole', '--workdir', dir],
    ['xfce4-terminal', '--working-directory=$dir'],
    ['xterm', '-e', 'sh', '-c', 'cd "$1" && exec sh', 'sh', dir],
  ];
  for (final c in candidates) {
    try {
      await Process.start(c.first, c.sublist(1), mode: ProcessStartMode.detached);
      return;
    } catch (_) {}
  }
}

/// Runs [command] in the user's terminal (the location bar's `!!command`):
/// the terminal stays open afterwards.
Future<void> runInTerminal(String dir, String command, String template) async {
  final shell = "sh -c 'cd \"$dir\" && ($command); exec sh'";
  final tmpl = template.trim();
  if (tmpl.isNotEmpty) {
    final t = tmpl.replaceAll('%d', "'$dir'");
    try {
      await Process.start('/bin/sh', ['-c', '"$t" "$shell"'],
          mode: ProcessStartMode.detached);
      return;
    } catch (_) {}
  }
  final candidates = <List<String>>[
    ['gnome-terminal', '--working-directory=$dir', '-e', shell],
    if (Platform.isMacOS) ['open', '-a', 'Terminal', dir],
    ['konsole', '--workdir', dir, '-e', 'sh', '-c', shell],
    ['xfce4-terminal', '--working-directory=$dir', '-e', shell],
    ['xterm', '-e', 'sh', '-c', shell],
  ];
  for (final c in candidates) {
    try {
      await Process.start(c.first, c.sublist(1),
          mode: ProcessStartMode.detached);
      return;
    } catch (_) {}
  }
}

/// Runs `command` in [dir] with its output streamed to [onOutput]
/// (the location bar's `!command` runner). Terminal-keeping `!!` variants are
/// handled by [openTerminal].
Future<Process> runShell(String command, String dir,
    {void Function(String line)? onOutput}) async {
  final proc = await Process.start('/bin/sh', ['-c', command],
      workingDirectory: dir, mode: ProcessStartMode.normal);
  proc.stdout
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) => onOutput?.call(line));
  proc.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter())
      .listen((line) => onOutput?.call(line));
  return proc;
}

/// Sets [imagePath] as the current wallpaper (GNOME/gsettings when present).
Future<void> setWallpaper(String imagePath) async {
  if (!Platform.isLinux) return;
  final uri = 'file://${Uri.encodeFull(imagePath)}';
  try {
    await Process.run('gsettings', [
      'set', 'org.gnome.desktop.background', 'picture-uri', uri,
    ]);
  } catch (_) {
    // Not GNOME; leave the wallpaper untouched.
  }
}

String _substitute(String cmd, String dir) {
  var out = cmd;
  out = out.replaceAll('%d', "'$dir'");
  out = out.replaceAll('%D', "'$dir'");
  return out;
}
