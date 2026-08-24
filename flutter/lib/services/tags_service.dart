/// Cross-folder colored file tags, stored in a small JSON sidecar store
/// (`~/.local/share/mariner/tags.json`), mirroring the tags feature of the
/// original (which used `user.xdg.tags` xattrs — see the README differences).
library mariner.tags_service;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'config.dart';

class TagService extends ChangeNotifier {
  TagService() {
    final json = loadJson('tags.json', data: true);
    if (json == null) return;
    final map = json['paths']; // {path: [tag, ...]}
    if (map is Map) {
      for (final entry in map.entries) {
        final value = entry.value;
        if (value is List) {
          byPath[entry.key as String] = value.cast<String>();
        }
      }
    }
  }

  /// path → tag names.
  final Map<String, List<String>> byPath = {};

  bool get enabled => true;

  void _save() {
    saveJson('tags.json', {'paths': byPath}, data: true);
  }

  List<String> tagsFor(String path) => List.unmodifiable(byPath[path] ?? const []);

  /// All known tag names, alpha sorted.
  List<String> allTags() {
    final tags = <String>{};
    for (final list in byPath.values) {
      tags.addAll(list);
    }
    final sorted = tags.toList()..sort();
    return sorted;
  }

  /// Files carrying [tag] (paths that still exist), sorted by name.
  List<String> pathsForTag(String tag) {
    final out = <String>[];
    byPath.forEach((path, tags) {
      if (tags.contains(tag)) out.add(path);
    });
    out.sort();
    return out;
  }

  void setTag(String path, String tag) {
    final name = tag.trim();
    if (name.isEmpty) return;
    final list = byPath.putIfAbsent(path, () => []);
    if (!list.contains(name)) {
      list.add(name);
      list.sort();
      _save();
      notifyListeners();
    }
  }

  void removeTag(String path, String tag) {
    final list = byPath[path];
    if (list == null) return;
    list.remove(tag);
    if (list.isEmpty) {
      byPath.remove(path);
    }
    _save();
    notifyListeners();
  }

  void removeAllTags(String path) {
    if (byPath.remove(path) != null) {
      _save();
      notifyListeners();
    }
  }

  /// Stable color for a tag name (used by the sidebar dots and tag menus).
  static Color colorFor(String tag) {
    const palette = [
      Color(0xFFE01B24), Color(0xFF26A269), Color(0xFF1C71D8),
      Color(0xFFC01C28), Color(0xFF9A5A1F), Color(0xFF613583),
      Color(0xFF005A88), Color(0xFFB2672E), Color(0xFFC7942D),
      Color(0xFF2E3C6F),
    ];
    var hash = 0;
    for (final c in tag.codeUnits) {
      hash = (hash * 31 + c) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }
}
