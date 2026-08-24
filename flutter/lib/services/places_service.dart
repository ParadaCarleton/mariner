/// Sidebar places: fixed special dirs, GTK bookmarks and mounted devices,
/// mirroring `src/services/places-service.ts`.
library mariner.places_service;

import 'dart:io';

import 'package:flutter/material.dart';

import '../core/drives.dart';
import '../core/format.dart' show homeDir;
import '../core/types.dart'
    show Partition, computerUri, recentUri, trashUri;

/// A sidebar entry.
class Place {
  const Place({
    required this.id,
    required this.label,
    required this.icon,
    required this.location,
    this.bookmark = false,
    this.partition,
  });

  final String id;
  final String label;
  final IconData icon;
  final String location;

  /// True for user bookmarks (removable from the context menu).
  final bool bookmark;

  final Partition? partition;
}

const _folderIcon = Icons.folder_outlined;

IconData iconForDirectoryPath(String path) {
  if (path == homeDir) return Icons.home_outlined;
  return _folderIcon;
}

/// Fixed places in sidebar order: Recent, Home, XDG user dirs, Trash.
List<Place> fixedPlaces() {
  final dirs = xdgUserDirs();
  final places = <Place>[
    const Place(
        id: 'recent',
        label: 'Recent',
        icon: Icons.history,
        location: recentUri),
    const Place(
        id: 'home', label: 'Home', icon: Icons.home_outlined, location: homeDir),
    const Place(
        id: 'documents',
        label: 'Documents',
        icon: Icons.description_outlined,
        location: ''),
    const Place(
        id: 'downloads',
        label: 'Downloads',
        icon: Icons.download_outlined,
        location: ''),
    const Place(
        id: 'music',
        label: 'Music',
        icon: Icons.music_note_outlined,
        location: ''),
    const Place(
        id: 'pictures',
        label: 'Pictures',
        icon: Icons.image_outlined,
        location: ''),
    const Place(
        id: 'videos',
        label: 'Videos',
        icon: Icons.video_library_outlined,
        location: ''),
    const Place(
        id: 'trash', label: 'Trash', icon: Icons.delete_outline, location: trashUri),
  ];
  final byId = {for (final p in places) p.id: p};
  final special = <String, String>{
    'documents': 'documents',
    'downloads': 'download',
    'music': 'music',
    'pictures': 'pictures',
    'videos': 'videos',
  };
  for (final entry in special.entries) {
    final path = dirs[entry.value];
    if (path == null || path.isEmpty || path == homeDir) continue;
    if (!Directory(path).existsSync()) continue;
    final id = entry.key;
    places[places.indexWhere((p) => p.id == id)] = Place(
        id: id, label: byId[id]!.label, icon: byId[id]!.icon, location: path);
  }
  // Drop XDG dirs that resolved to nothing (not configured on this system).
  places.removeWhere((p) =>
      p.location.isNotEmpty &&
      p.location != recentUri &&
      p.location != trashUri &&
      !Directory(p.location).existsSync());
  return places;
}

const Place computerPlace = Place(
  id: 'computer',
  label: 'Computer',
  icon: Icons.computer_outlined,
  location: computerUri,
);

/// User bookmarks (compatible with the GTK bookmarks file used by Nautilus
/// and the GTK file chooser).
List<Place> bookmarks() {
  final out = <Place>[];
  final file = File('$homeDir/.config/gtk-3.0/bookmarks');
  if (!file.existsSync()) return out;
  try {
    for (final line in file.readAsLinesSync()) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final space = trimmed.indexOf(' ');
      final uri = space < 0 ? trimmed : trimmed.substring(0, space);
      final label = space < 0 ? '' : trimmed.substring(space + 1).trim();
      String path;
      if (uri.startsWith('file://')) {
        path = Uri.decodeFull(uri.substring(7));
      } else {
        path = uri;
      }
      if (path.isEmpty) continue;
      out.add(Place(
        id: 'bookmark:$path',
        label: label.isEmpty ? _baseName(path) : label,
        icon: _folderIcon,
        location: path,
        bookmark: true,
      ));
    }
  } catch (_) {}
  return out;
}

bool isBookmarked(String location) =>
    bookmarks().any((p) => p.location == location);

/// Adds [location] to the GTK bookmarks file. Returns false if it already
/// exists or writing failed.
bool addBookmark(String location) {
  final file = File('$homeDir/.config/gtk-3.0/bookmarks');
  final uri = 'file://${Uri.encodeFull(location)}';
  final existing = file.existsSync() ? file.readAsLinesSync() : <String>[];
  if (existing.any((l) => l.trim().startsWith('file://') &&
      Uri.decodeFull(l.trim().substring(7)) == location)) {
    return false;
  }
  try {
    file.createSync(recursive: true);
    final lines = [...existing, uri];
    file.writeAsStringSync('${lines.join('\n')}\n');
    return true;
  } catch (_) {
    return false;
  }
}

/// Removes every bookmark pointing at [location].
bool removeBookmark(String location) {
  final file = File('$homeDir/.config/gtk-3.0/bookmarks');
  if (!file.existsSync()) return false;
  final kept = file.readAsLinesSync().where((line) {
    final uri = line.trim();
    if (!uri.startsWith('file://')) return true;
    return Uri.decodeFull(uri.substring(7)) != location;
  }).toList();
  if (kept.length == file.readAsLinesSync().length) return false;
  file.writeAsStringSync(kept.join('\n'));
  return true;
}

/// Mounted devices/volumes for the sidebar Devices section.
Future<List<Place>> devices() async {
  final partitions = await mountedPartitions();
  return [
    for (final p in partitions)
      if (p.mountPoint != '/' && p.mountPoint != homeDir)
        Place(
          id: 'device:${p.mountPoint}',
          label: _baseName(p.mountPoint).isEmpty ? p.mountPoint : _baseName(p.mountPoint),
          icon: Icons.storage_outlined,
          location: p.mountPoint,
          partition: p,
        ),
  ];
}

String _baseName(String path) {
  final idx = path.lastIndexOf(Platform.pathSeparator);
  return idx < 0 ? path : path.substring(idx + 1);
}
