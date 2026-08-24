//! MIME → icon/color mapping. Pure Material icons, no image assets.

import 'package:flutter/material.dart';

import '../models.dart';

IconData iconForEntry(FsEntry e) {
  if (e.isSymlink) return Icons.link;
  if (e.isDir) return Icons.folder_rounded;
  final m = e.mime;
  if (m.startsWith('image/')) return Icons.image_rounded;
  if (m.startsWith('video/')) return Icons.movie_rounded;
  if (m.startsWith('audio/')) return Icons.music_note_rounded;
  if (m.contains('pdf')) return Icons.picture_as_pdf_rounded;
  if (m.contains('zip') ||
      m.contains('tar') ||
      m.contains('gzip') ||
      m.contains('compressed') ||
      m.contains('rar') ||
      m.contains('7z') ||
      m.contains('iso')) {
    return Icons.folder_zip_rounded;
  }
  if (m.contains('shellscript') || m == 'application/x-desktop') {
    return Icons.terminal_rounded;
  }
  if (m.startsWith('text/') ||
      m.contains('json') ||
      m.contains('xml') ||
      m.contains('javascript') ||
      m.contains('typescript') ||
      m.contains('yaml') ||
      m.contains('toml') ||
      m.contains('x-')) {
    return Icons.description_rounded;
  }
  if (m.contains('officedocument') || m.contains('msword') || m.contains('ms-excel') ||
      m.contains('ms-powerpoint') || m.contains('opendocument')) {
    return Icons.table_chart_rounded;
  }
  if (m == 'application/x-deb' || m == 'application/x-rpm' || m == 'application/vnd.android.package-archive') {
    return Icons.inventory_2_rounded;
  }
  return Icons.insert_drive_file_rounded;
}

/// Folder colour in light/dark variants (Nautilus-style).
Color folderColor(Brightness brightness) =>
    brightness == Brightness.dark ? const Color(0xFFE3A008) : const Color(0xFFE3A008);

Color entryTint(FsEntry e, Brightness brightness) {
  if (e.isDir) return folderColor(brightness);
  final m = e.mime;
  if (m.startsWith('image/')) return const Color(0xFF2E9E5B);
  if (m.startsWith('video/')) return const Color(0xFF8A5BD8);
  if (m.startsWith('audio/')) return const Color(0xFFD8753A);
  if (m.contains('pdf')) return const Color(0xFFC01C28);
  if (m.contains('zip') || m.contains('tar') || m.contains('gzip') || m.contains('rar') || m.contains('7z')) {
    return const Color(0xFF6B7280);
  }
  if (m.startsWith('text/') || m.contains('json') || m.contains('xml') || m.contains('x-')) {
    return const Color(0xFF3A6ED8);
  }
  return brightness == Brightness.dark
      ? const Color(0xFF9A9996)
      : const Color(0xFF77767B);
}

/// Icon for a sidebar place id.
IconData iconForPlace(Place p) {
  switch (p.icon) {
    case 'home':
      return Icons.home_rounded;
    case 'computer':
      return Icons.computer_rounded;
    case 'hard_drive':
      return Icons.hard_drive_rounded;
    case 'delete':
      return Icons.delete_rounded;
    default:
      return Icons.folder_rounded;
  }
}
