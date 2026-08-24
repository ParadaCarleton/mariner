/// Opt-in recursive folder sizes for the Size column (and Properties),
/// mirroring `src/services/dir-size-service.ts`. Cached with a TTL so
/// revisits are instant.
library mariner.dir_size_service;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/disk_usage.dart';
import 'preferences.dart';

class DirInfo {
  DirInfo(this.size, this.at);
  final int size;
  final DateTime at;
}

class DirSizeService extends ChangeNotifier {
  DirSizeService(this._prefs);

  final PreferencesService _prefs;
  final Map<String, DirInfo> _cache = {};
  final Set<String> _pending = {};

  bool isLoading(String path) => _pending.contains(path);
  int? cachedSize(String path) => _cache[path]?.size;

  /// Returns the recursive size of [path], using the cache when fresh.
  /// Returns null when unknown (and not currently being scanned).
  Future<int?> sizeOf(String path, {bool force = false}) async {
    final cached = _cache[path];
    final ttl = Duration(minutes: _prefs.prefs.dirSizesTtlMinutes);
    if (!force &&
        cached != null &&
        DateTime.now().difference(cached.at) < ttl) {
      return cached.size;
    }
    if (_pending.contains(path)) return null;
    _pending.add(path);
    notifyListeners();
    try {
      final size = await measurePath(path);
      _cache[path] = DirInfo(size, DateTime.now());
      return size;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(path);
      notifyListeners();
    }
  }

  void invalidate(String path) {
    _cache.remove(path);
    notifyListeners();
  }

  void clear() {
    _cache.clear();
    _pending.clear();
    notifyListeners();
  }
}
