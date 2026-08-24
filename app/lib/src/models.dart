//! Domain models shared across the app. Every model mirrors a JSON payload
//! from the Rust backend (`../backend/src/api.rs`).

/// A single filesystem entry as returned by `/api/list`, `/api/stat` and
/// `/api/search`.
class FsEntry {
  final String name;
  final String path;
  final bool isDir;
  final bool isSymlink;
  final int size;
  final int mtime; // unix seconds
  final String mode; // e.g. drwxr-xr-x
  final String mime;
  final bool hidden;

  const FsEntry({
    required this.name,
    required this.path,
    required this.isDir,
    required this.isSymlink,
    required this.size,
    required this.mtime,
    required this.mode,
    required this.mime,
    required this.hidden,
  });

  factory FsEntry.fromJson(Map<String, dynamic> j) {
    return FsEntry(
      name: _str(j, 'name'),
      path: _str(j, 'path'),
      isDir: _bool(j, 'isDir'),
      isSymlink: _bool(j, 'isSymlink'),
      size: _num(j, 'size'),
      mtime: _num(j, 'mtime'),
      mode: _str(j, 'mode'),
      mime: _str(j, 'mime'),
      hidden: _bool(j, 'hidden'),
    );
  }

  String get parentPath {
    final i = path.lastIndexOf('/');
    if (i <= 0) return '/';
    return path.substring(0, i);
  }
}

/// A sidebar place (home, XDG dirs, trash, mounts).
class Place {
  final String id;
  final String name;
  final String path;
  final String kind; // place | mount | trash
  final String icon;
  final int? trashCount;
  final int? trashSize;
  final int? totalBytes;
  final int? freeBytes;

  const Place({
    required this.id,
    required this.name,
    required this.path,
    required this.kind,
    required this.icon,
    this.trashCount,
    this.trashSize,
    this.totalBytes,
    this.freeBytes,
  });

  factory Place.fromJson(Map<String, dynamic> j) {
    return Place(
      id: _str(j, 'id'),
      name: _str(j, 'name'),
      path: _str(j, 'path'),
      kind: _str(j, 'kind'),
      icon: _str(j, 'icon'),
      trashCount: j['trashCount'] is num ? (j['trashCount'] as num).toInt() : null,
      trashSize: j['trashSize'] is num ? (j['trashSize'] as num).toInt() : null,
      totalBytes: j['totalBytes'] is num ? (j['totalBytes'] as num).toInt() : null,
      freeBytes: j['freeBytes'] is num ? (j['freeBytes'] as num).toInt() : null,
    );
  }
}

/// One search hit (`/api/search`).
class SearchMatch {
  final FsEntry entry;
  final String kind; // "name" | "contents"
  final String? snippet;

  const SearchMatch({required this.entry, required this.kind, this.snippet});

  factory SearchMatch.fromJson(Map<String, dynamic> j) {
    return SearchMatch(
      entry: FsEntry.fromJson(j),
      kind: _str(j, 'kind'),
      snippet: j['snippet'] as String?,
    );
  }
}

/// A node of the disk-usage tree (`/api/du`).
class DuNode {
  final String name;
  final String path;
  final int size;
  final bool isDir;
  final List<DuNode> children;

  const DuNode({
    required this.name,
    required this.path,
    required this.size,
    required this.isDir,
    this.children = const [],
  });

  factory DuNode.fromJson(Map<String, dynamic> j) {
    final kids = j['children'];
    return DuNode(
      name: _str(j, 'name'),
      path: _str(j, 'path'),
      size: _num(j, 'size'),
      isDir: _bool(j, 'isDir'),
      children: kids is List
          ? kids
              .whereType<Map<String, dynamic>>()
              .map(DuNode.fromJson)
              .toList()
          : const [],
    );
  }
}

/// A file-conflict item reported by a paused operation.
class ConflictItem {
  final String src;
  final String dest;
  final bool isDir;

  const ConflictItem({required this.src, required this.dest, required this.isDir});

  factory ConflictItem.fromJson(Map<String, dynamic> j) {
    return ConflictItem(
      src: _str(j, 'src'),
      dest: _str(j, 'dest'),
      isDir: _bool(j, 'isDir'),
    );
  }
}

/// Snapshot of a backend operation (`/api/ops/{id}`).
class OpInfo {
  final int id;
  final String kind; // copy | move | trash | delete | search | empty-trash
  final String status; // running | conflict | done | cancelled | error
  final int totalItems;
  final int doneItems;
  final int totalBytes;
  final int doneBytes;
  final String message;
  final String? error;
  final List<ConflictItem> conflicts;
  final Map<String, dynamic>? result;

  const OpInfo({
    required this.id,
    required this.kind,
    required this.status,
    required this.totalItems,
    required this.doneItems,
    required this.totalBytes,
    required this.doneBytes,
    required this.message,
    this.error,
    this.conflicts = const [],
    this.result,
  });

  bool get isRunning => status == 'running';
  bool get isConflict => status == 'conflict';
  bool get isDone => status == 'done';
  bool get isFinished => status == 'done' || status == 'error' || status == 'cancelled';

  double get progress =>
      totalItems > 0 ? doneItems / totalItems : (totalBytes > 0 ? doneBytes / totalBytes : 0.0);

  factory OpInfo.fromJson(Map<String, dynamic> j) {
    return OpInfo(
      id: _num(j, 'id'),
      kind: _str(j, 'kind'),
      status: _str(j, 'status'),
      totalItems: _num(j, 'totalItems'),
      doneItems: _num(j, 'doneItems'),
      totalBytes: _num(j, 'totalBytes'),
      doneBytes: _num(j, 'doneBytes'),
      message: _str(j, 'message'),
      error: j['error'] as String?,
      conflicts: (j['conflicts'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .map(ConflictItem.fromJson)
              .toList() ??
          const [],
      result: j['result'] is Map<String, dynamic> ? j['result'] as Map<String, dynamic> : null,
    );
  }
}

/// View + behavior preferences, persisted through the backend config store.
class Prefs {
  final String viewMode; // "grid" | "list"
  final String sortKey; // "name" | "size" | "type" | "modified"
  final bool sortAsc;
  final bool showHidden;
  final double zoom; // 0.5 .. 2.0
  final bool confirmDelete;
  final String themeMode; // "system" | "light" | "dark"
  final bool showSizeColumn;
  final bool showTypeColumn;
  final bool showModifiedColumn;
  final String conflictPolicy; // "ask" | "replace" | "skip" | "keep-both"

  const Prefs({
    this.viewMode = 'grid',
    this.sortKey = 'name',
    this.sortAsc = true,
    this.showHidden = false,
    this.zoom = 1.0,
    this.confirmDelete = true,
    this.themeMode = 'system',
    this.showSizeColumn = true,
    this.showTypeColumn = true,
    this.showModifiedColumn = true,
    this.conflictPolicy = 'ask',
  });

  Prefs copyWith({
    String? viewMode,
    String? sortKey,
    bool? sortAsc,
    bool? showHidden,
    double? zoom,
    bool? confirmDelete,
    String? themeMode,
    bool? showSizeColumn,
    bool? showTypeColumn,
    bool? showModifiedColumn,
    String? conflictPolicy,
  }) {
    return Prefs(
      viewMode: viewMode ?? this.viewMode,
      sortKey: sortKey ?? this.sortKey,
      sortAsc: sortAsc ?? this.sortAsc,
      showHidden: showHidden ?? this.showHidden,
      zoom: zoom ?? this.zoom,
      confirmDelete: confirmDelete ?? this.confirmDelete,
      themeMode: themeMode ?? this.themeMode,
      showSizeColumn: showSizeColumn ?? this.showSizeColumn,
      showTypeColumn: showTypeColumn ?? this.showTypeColumn,
      showModifiedColumn: showModifiedColumn ?? this.showModifiedColumn,
      conflictPolicy: conflictPolicy ?? this.conflictPolicy,
    );
  }

  Map<String, dynamic> toJson() => {
        'viewMode': viewMode,
        'sortKey': sortKey,
        'sortAsc': sortAsc,
        'showHidden': showHidden,
        'zoom': zoom,
        'confirmDelete': confirmDelete,
        'themeMode': themeMode,
        'showSizeColumn': showSizeColumn,
        'showTypeColumn': showTypeColumn,
        'showModifiedColumn': showModifiedColumn,
        'conflictPolicy': conflictPolicy,
      };

  factory Prefs.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const Prefs();
    double zoom = (j['zoom'] is num) ? (j['zoom'] as num).toDouble() : 1.0;
    if (zoom < 0.5) zoom = 0.5;
    if (zoom > 2.0) zoom = 2.0;
    return Prefs(
      viewMode: j['viewMode'] is String ? j['viewMode'] as String : 'grid',
      sortKey: j['sortKey'] is String ? j['sortKey'] as String : 'name',
      sortAsc: j['sortAsc'] is bool ? j['sortAsc'] as bool : true,
      showHidden: j['showHidden'] is bool ? j['showHidden'] as bool : false,
      zoom: zoom,
      confirmDelete: j['confirmDelete'] is bool ? j['confirmDelete'] as bool : true,
      themeMode: j['themeMode'] is String ? j['themeMode'] as String : 'system',
      showSizeColumn: j['showSizeColumn'] is bool ? j['showSizeColumn'] as bool : true,
      showTypeColumn: j['showTypeColumn'] is bool ? j['showTypeColumn'] as bool : true,
      showModifiedColumn: j['showModifiedColumn'] is bool ? j['showModifiedColumn'] as bool : true,
      conflictPolicy: j['conflictPolicy'] is String ? j['conflictPolicy'] as String : 'ask',
    );
  }
}

/// A visited folder, ranked by frecency for the command palette.
class RecentFolder {
  final String path;
  final String name;
  final int visits;
  final int lastVisited; // unix seconds

  const RecentFolder({
    required this.path,
    required this.name,
    required this.visits,
    required this.lastVisited,
  });

  Map<String, dynamic> toJson() =>
      {'path': path, 'name': name, 'visits': visits, 'lastVisited': lastVisited};

  factory RecentFolder.fromJson(Map<String, dynamic> j) {
    return RecentFolder(
      path: _str(j, 'path'),
      name: _str(j, 'name'),
      visits: _num(j, 'visits'),
      lastVisited: _num(j, 'lastVisited'),
    );
  }

  /// Frecency-ish score: visits weighted by recency.
  double get score {
    final hours = (DateTime.now().millisecondsSinceEpoch ~/ 3600000) -
        (lastVisited ~/ 3600);
    return visits * (1.0 / (1.0 + hours / 24.0));
  }
}

/// The whole persisted config blob (window, prefs, recent folders).
class ConfigData {
  final Prefs prefs;
  final List<RecentFolder> recent;
  final Map<String, dynamic> window;

  const ConfigData({required this.prefs, this.recent = const [], this.window = const {}});

  Map<String, dynamic> toJson() => {
        'prefs': prefs.toJson(),
        'recent': recent.map((r) => r.toJson()).toList(),
        'window': window,
      };

  factory ConfigData.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const ConfigData(prefs: Prefs());
    return ConfigData(
      prefs: Prefs.fromJson(j['prefs'] is Map<String, dynamic>
          ? j['prefs'] as Map<String, dynamic>
          : null),
      recent: (j['recent'] as List?)
              ?.whereType<Map<String, dynamic>>()
              .map(RecentFolder.fromJson)
              .toList() ??
          const [],
      window: j['window'] is Map<String, dynamic>
          ? j['window'] as Map<String, dynamic>
          : const {},
    );
  }
}

// -- JSON helpers -----------------------------------------------------------

String _str(Map<String, dynamic> j, String key) =>
    j[key] is String ? j[key] as String : '';

bool _bool(Map<String, dynamic> j, String key) =>
    j[key] is bool ? j[key] as bool : false;

int _num(Map<String, dynamic> j, String key) =>
    j[key] is num ? (j[key] as num).toInt() : 0;
