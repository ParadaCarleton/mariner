/// Icon helpers: maps an entry to a Material icon (no asset bundle needed).
library mariner.icons;

import 'package:flutter/material.dart';

import '../core/types.dart';
import '../services/trash_service.dart';

IconData iconForEntry(FsEntry e) {
  if (e.isDir) return _folderFor(e);
  final ct = e.contentType;
  if (ct.startsWith('image/')) return Icons.image_outlined;
  if (ct.startsWith('audio/')) return Icons.music_note_outlined;
  if (ct.startsWith('video/')) return Icons.movie_outlined;
  if (ct.startsWith('text/')) {
    if (ct == 'text/html') return Icons.language_outlined;
    return Icons.description_outlined;
  }
  switch (ct) {
    case 'application/pdf':
      return Icons.picture_as_pdf_outlined;
    case 'application/zip':
    case 'application/x-7z-compressed':
    case 'application/x-rar-compressed':
    case 'application/x-tar':
      return Icons.archive_outlined;
    case 'application/json':
    case 'text/x-python':
    case 'text/javascript':
      return Icons.code_outlined;
    default:
      return Icons.insert_drive_file_outlined;
  }
}

IconData _folderFor(FsEntry e) =>
    e.isHidden ? Icons.folder_outlined : Icons.folder_outlined;

/// Icon for a sidebar [Place] is carried by the place itself; this is the
/// fallback for trash rows.
IconData iconForTrash(TrashEntry t) => Icons.delete_outline;
