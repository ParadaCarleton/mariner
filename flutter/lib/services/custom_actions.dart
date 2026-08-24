/// User-defined context-menu actions loaded from
/// `~/.config/mariner/actions.json`, mirroring the custom-actions feature of
/// the original (same file format, shell quoting included).
library mariner.custom_actions;

import 'dart:convert';
import 'dart:io';

import '../core/types.dart';
import 'config.dart';

class CustomAction {
  CustomAction({
    required this.label,
    required this.command,
    this.selection = 'any',
    this.extensions = const [],
    this.directories = true,
    this.files = true,
  });

  final String label;
  final String command;
  final String selection; // none | single | multiple | any
  final List<String> extensions; // e.g. ['.png']
  final bool directories;
  final bool files;

  /// Whether the action applies to the given selection context.
  bool appliesTo(List<FsEntry> selection, {bool background = false}) {
    if (selection.isEmpty) return selection == 'none' || background;
    if (selection == 'none') return false;
    if (selection == 'single' && selection.length != 1) return false;
    if (selection == 'multiple' && selection.length < 2) return false;
    if (extensions.isNotEmpty) {
      for (final e in selection) {
        final name = e.name.toLowerCase();
        final ok = extensions.any((ext) =>
            name.endsWith(ext.toLowerCase().replaceAll('*', '')));
        if (!ok) return false;
      }
    }
    for (final e in selection) {
      if (e.isDir && !directories) return false;
      if (!e.isDir && !files) return false;
    }
    return true;
  }
}

class CustomActionsService {
  /// Reads the actions file fresh on every call (edits take effect without a
  /// restart, as in the original).
  List<CustomAction> load() {
    final json = loadJson('actions.json');
    if (json == null) return [];
    final list = json['actions'];
    if (list is! List) return [];
    final out = <CustomAction>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      try {
        out.add(CustomAction(
          label: raw['label'] as String? ?? '',
          command: raw['command'] as String? ?? '',
          selection: raw['selection'] as String? ?? 'any',
          extensions: (raw['extensions'] as List<dynamic>? ?? [])
              .cast<String>(),
          directories: raw['directories'] as bool? ?? true,
          files: raw['files'] as bool? ?? true,
        ));
      } catch (_) {}
    }
    return out.where((a) => a.label.isNotEmpty && a.command.isNotEmpty).toList();
  }

  /// Builds the shell command with token substitution. Each path token is
  /// shell-quoted; `%d` is the current folder; `%%` is a literal percent.
  /// With no selection, `%f/%F/%u/%U` fall back to the current folder.
  String expand(CustomAction action, List<FsEntry> selection, String cwd) {
    var cmd = action.command;
    final paths = selection.isEmpty ? [cwd] : [for (final e in selection) e.path];
    String quote(String p) => "'${p.replaceAll("'", r"'\''")}'";
    final first = quote(paths.first);
    final all = paths.map(quote).join(' ');
    cmd = cmd.replaceAll('%F', all);
    cmd = cmd.replaceAll('%f', first);
    cmd = cmd.replaceAll('%N', paths.map((p) => quote(_baseName(p))).join(' '));
    cmd = cmd.replaceAll('%n', quote(_baseName(paths.first)));
    cmd = cmd.replaceAll('%U', all);
    cmd = cmd.replaceAll('%u', first);
    cmd = cmd.replaceAll('%d', quote(cwd));
    cmd = cmd.replaceAll('%%', '%');
    return cmd;
  }

  /// Runs the action in [cwd] via /bin/sh, streaming output to [onOutput].
  Future<Process> run(
      CustomAction action, List<FsEntry> selection, String cwd,
      {void Function(String line)? onOutput, void Function(int code)? onExit}) async {
    final command = expand(action, selection, cwd);
    final proc = await Process.start('/bin/sh', ['-c', command],
        workingDirectory: cwd);
    proc.stdout.transform(const SystemEncoding().decoder).transform(LineSplitter()).listen(
        (line) => onOutput?.call(line));
    proc.stderr.transform(const SystemEncoding().decoder).transform(LineSplitter()).listen(
        (line) => onOutput?.call(line));
    proc.exitCode.then((code) => onExit?.call(code));
    return proc;
  }
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}
