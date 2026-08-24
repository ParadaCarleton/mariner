//! Human-readable formatting helpers.

/// Format a byte count: 512 → "512 B", 2048 → "2.0 KB", …
String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB', 'PB'];
  double v = bytes / 1024;
  int i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  final s = v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);
  return '$s ${units[i]}';
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Format a unix timestamp as "Aug 24, 2026, 14:30".
String formatDate(int unixSecs) {
  if (unixSecs <= 0) return '—';
  final d = DateTime.fromMillisecondsSinceEpoch(unixSecs * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${_months[d.month - 1]} ${d.day}, ${d.year}, ${two(d.hour)}:${two(d.minute)}';
}

/// Relative time: "just now", "5 minutes ago", "2 hours ago", "3 days ago".
String formatRelative(int unixSecs) {
  final diff = DateTime.now().millisecondsSinceEpoch ~/ 1000 - unixSecs;
  if (diff < 60) return 'just now';
  if (diff < 3600) return '${diff ~/ 60} minute${diff ~/ 60 == 1 ? '' : 's'} ago';
  if (diff < 86400) return '${diff ~/ 3600} hour${diff ~/ 3600 == 1 ? '' : 's'} ago';
  if (diff < 86400 * 30) return '${diff ~/ 86400} day${diff ~/ 86400 == 1 ? '' : 's'} ago';
  return formatDate(unixSecs);
}

/// Human-readable type label derived from the MIME type.
String typeLabel(String mime) {
  if (mime == 'inode/directory') return 'Folder';
  final slash = mime.indexOf('/');
  if (slash < 0) return mime;
  var sub = mime.substring(slash + 1);
  if (sub.startsWith('x-')) sub = sub.substring(2);
  if (sub == 'empty') return 'Empty';
  if (sub.isEmpty) return mime;
  final words = sub.replaceAll('-', ' ').replaceAll('+', ' ').split(' ');
  final cap = words.map((w) {
    if (w.isEmpty) return w;
    return w[0].toUpperCase() + w.substring(1);
  }).join(' ');
  return cap;
}

/// Short label for the last path segment ("Home" for the home dir).
String pathLabel(String path, String homePath) {
  if (path == '/' || path.isEmpty) return 'Root';
  final trimmed = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  final name = trimmed.substring(trimmed.lastIndexOf('/') + 1);
  if (name.isEmpty) return 'Root';
  if (path == homePath) return 'Home';
  return name;
}
