/// Human-friendly formatting helpers, mirroring `src/core/format.ts`.
library mariner.format;

import 'dart:io';

import 'types.dart';

/// The user's home directory, resolved once.
final String homeDir = Platform.environment['HOME'] ??
    (Platform.isWindows
        ? Platform.environment['USERPROFILE'] ?? ''
        : Directory.current.path);

/// Formats a byte count the way GLib's `g_format_size` does (binary steps,
/// one decimal below ten).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB', 'PB'];
  double value = bytes.toDouble();
  int unit = -1;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text =
      value >= 10 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}

/// Formats a file size cell for an entry. Directories show nothing (their
/// recursive size is computed on demand by the DirSizeService); pending
/// scans show an ellipsis.
String formatEntrySize(FsEntry e, {int? dirSize, bool dirSizePending = false}) {
  if (e.isDir) {
    if (dirSize != null) return formatBytes(dirSize);
    return dirSizePending ? '…' : '';
  }
  return formatBytes(e.size);
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Human-friendly timestamp: time only for today, "Yesterday" for the day
/// before, month/day + time within the current year, and the full date for
/// anything older (matches the original, which follows nautilus).
String formatDateTime(DateTime? dt) {
  if (dt == null) return '';
  final local = dt.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final daysAgo = today.difference(day).inDays;
  final hhmm =
      '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  if (daysAgo == 0) return hhmm;
  if (daysAgo == 1) return 'Yesterday';
  final md = '${_months[local.month - 1]} ${local.day}';
  if (local.year == now.year) return '$md $hhmm';
  return '$md ${local.year}';
}

/// Looks up a MIME-ish type from a file name. A tiny, dependency-free table
/// that mirrors what the original gets from Gio's content-type detection.
String contentTypeForName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  final ext = name.substring(dot + 1).toLowerCase();
  const map = <String, String>{
    'txt': 'text/plain', 'md': 'text/markdown', 'json': 'application/json',
    'xml': 'application/xml', 'html': 'text/html', 'htm': 'text/html',
    'css': 'text/css', 'js': 'text/javascript', 'ts': 'text/typescript',
    'dart': 'text/dart', 'py': 'text/x-python', 'sh': 'text/x-shellscript',
    'c': 'text/x-c', 'h': 'text/x-c', 'cpp': 'text/x-c++', 'hpp': 'text/x-c++',
    'java': 'text/x-java', 'rs': 'text/rust', 'go': 'text/x-go',
    'yaml': 'text/yaml', 'yml': 'text/yaml', 'log': 'text/plain',
    'png': 'image/png', 'jpg': 'image/jpeg', 'jpeg': 'image/jpeg',
    'gif': 'image/gif', 'webp': 'image/webp', 'svg': 'image/svg+xml',
    'bmp': 'image/bmp', 'ico': 'image/x-icon', 'tiff': 'image/tiff',
    'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'ogg': 'audio/ogg',
    'flac': 'audio/flac', 'm4a': 'audio/mp4', 'aac': 'audio/aac',
    'mp4': 'video/mp4', 'mkv': 'video/x-matroska', 'avi': 'video/x-msvideo',
    'mov': 'video/quicktime', 'webm': 'video/webm', 'm4v': 'video/mp4',
    'pdf': 'application/pdf', 'doc': 'application/msword',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint', 'odt': 'application/vnd.oasis.opendocument.text',
    'ods': 'application/vnd.oasis.opendocument.spreadsheet', 'odp': 'application/vnd.oasis.opendocument.presentation',
    'zip': 'application/zip', 'tar': 'application/x-tar',
    'gz': 'application/gzip', 'bz2': 'application/x-bzip2',
    'xz': 'application/x-xz', '7z': 'application/x-7z-compressed',
    'rar': 'application/x-rar-compressed', 'deb': 'application/vnd.debian.binary-package',
    'apk': 'application/vnd.android.package-archive', 'iso': 'application/x-iso9660-image',
    'exe': 'application/x-ms-dos-executable', 'dll': 'application/x-msdownload',
  };
  return map[ext] ?? '';
}

/// Human label for a content type (used by the Type column).
String formatType(FsEntry e) {
  if (e.isDir) return 'Folder';
  if (e.isLink) return 'Link';
  if (e.contentType.isEmpty) return 'Unknown';
  final ct = e.contentType;
  if (ct.startsWith('image/')) return 'Image';
  if (ct.startsWith('audio/')) return 'Audio';
  if (ct.startsWith('video/')) return 'Video';
  if (ct.startsWith('text/')) {
    if (ct == 'text/plain') return 'Text';
    if (ct == 'text/markdown') return 'Markdown';
    if (ct == 'text/html') return 'HTML';
    if (ct == 'text/css') return 'CSS';
    if (ct == 'text/javascript') return 'JavaScript';
    return 'Text';
  }
  if (ct == 'application/pdf') return 'PDF';
  if (ct == 'application/zip' || ct == 'application/x-7z-compressed' ||
      ct == 'application/x-rar-compressed') {
    return 'Archive';
  }
  if (ct == 'application/x-tar') return 'Tar Archive';
  return ct;
}

const _perms = ['---', '--x', '-w-', '-wx', 'r--', 'r-x', 'rw-', 'rwx'];

/// Unix permissions as a 10-character string (`drwxr-xr-x`), like `ls -l`.
String formatPermissions(FsEntry e) {
  if (e.mode == 0) return '';
  final type = e.isDir
      ? 'd'
      : e.isLink
          ? 'l'
          : '-';
  return '${type}${_perms[(e.mode >> 6) & 7]}${_perms[(e.mode >> 3) & 7]}${_perms[e.mode & 7]}';
}

/// Path with `$HOME` abbreviated to `~`.
String tildePath(String path) {
  if (path == homeDir) return '~';
  if (path.startsWith('$homeDir/')) return '~${path.substring(homeDir.length)}';
  return path;
}

/// Human label for a location (tab title / nav button), like `locationName`.
String locationName(String location) {
  if (location == trashUri) return 'Trash';
  if (location == computerUri) return 'Computer';
  if (location == recentUri) return 'Recent';
  final tag = tagFromUri(location);
  if (tag != null) return tag == ',hidden' ? 'Hidden Tags' : tag;
  final name = location.split(Platform.pathSeparator).where((s) => s.isNotEmpty).lastOrNull;
  if (location == homeDir) return 'Home';
  if (name != null) return name;
  return location;
}

/// Splits a path into its breadcrumb segments: `['/', 'home', 'user', 'dir']`.
List<String> pathSegments(String path) {
  String p = path;
  if (!Platform.isWindows && p.startsWith('/')) p = p.substring(1);
  final parts = p.split(Platform.pathSeparator).where((s) => s.isNotEmpty).toList();
  final out = <String>[];
  var current = Platform.isWindows ? '' : '/';
  for (final part in parts) {
    current = Platform.isWindows
        ? (current.isEmpty ? '$part' : '$current${Platform.pathSeparator}$part')
        : '$current$part';
    out.add(current);
  }
  if (out.isEmpty) out.add(Platform.isWindows ? homeDir : '/');
  return out;
}

/// Resolves `~` and relative paths against [cwd].
String resolveLocation(String input, String cwd) {
  var s = input.trim();
  if (s.isEmpty) return cwd;
  if (Platform.isWindows) {
    return s.replaceAll('\\', '/');
  }
  if (s == '~') return homeDir;
  if (s.startsWith('~/')) s = '$homeDir/${s.substring(2)}';
  if (s.startsWith('/')) return s;
  return '$cwd/$s';
}
