/// Shared domain types for the Mariner Flutter rewrite.
///
/// Mirrors `src/core/types.ts` of the original node-gtk implementation, but
/// with plain Dart values instead of GObject wrappers.
library mariner.types;

/// Kind of a filesystem entry, kept shallow so a directory listing can render
/// before per-entry metadata (size, dates, mode) arrives.
enum EntryKind { directory, file, symlink, special }

/// A single filesystem entry (file, folder or symlink).
///
/// [path] is the absolute path of the real location (for trash entries it is
/// the path inside the trash directory and [originalPath] holds the location
/// the item was trashed from).
class FsEntry {
  const FsEntry({
    required this.path,
    required this.name,
    required this.kind,
    this.size = 0,
    this.modified,
    this.accessed,
    this.created,
    this.contentType = '',
    this.owner = '',
    this.group = '',
    this.mode = 0,
    this.originalPath,
    this.deletedAt,
  });

  final String path;
  final String name;
  final EntryKind kind;
  final int size;
  final DateTime? modified;
  final DateTime? accessed;
  final DateTime? created;

  /// MIME-ish type derived from the extension (e.g. `image/png`).
  final String contentType;

  final String owner;
  final String group;
  final int mode;

  /// Original location of a trashed item (null outside the trash view).
  final String? originalPath;

  /// When the item was trashed (null outside the trash view).
  final DateTime? deletedAt;

  bool get isDir => kind == EntryKind.directory;
  bool get isLink => kind == EntryKind.symlink;
  bool get isHidden => name.startsWith('.');

  FsEntry copyWith({
    EntryKind? kind,
    String? contentType,
    int? size,
    DateTime? modified,
    DateTime? accessed,
    DateTime? created,
    String? owner,
    String? group,
    int? mode,
  }) {
    return FsEntry(
      path: path,
      name: name,
      kind: kind ?? this.kind,
      size: size ?? this.size,
      modified: modified ?? this.modified,
      accessed: accessed ?? this.accessed,
      created: created ?? this.created,
      contentType: contentType ?? this.contentType,
      owner: owner ?? this.owner,
      group: group ?? this.group,
      mode: mode ?? this.mode,
      originalPath: originalPath,
      deletedAt: deletedAt,
    );
  }
}

/// Sort key for directory listings (mirrors the original SortKey type).
enum SortKey { name, size, type, modified }

/// Grid vs list rendering mode.
enum ViewMode { grid, list }

/// Kind of location a pane is showing.
enum LocationKind {
  directory,
  computer,
  trash,
  recent,
  tags,
  search,
}

/// Virtual URI constants for non-filesystem locations.
const computerUri = 'computer://';
const trashUri = 'trash://';
const recentUri = 'recent://';
const tagUriPrefix = 'tag://';

/// Builds the virtual location for a tag view.
String tagUri(String tag) => '$tagUriPrefix$tag';

/// Returns the tag name for a tag URI, or null when [location] is not one.
String? tagFromUri(String location) {
  if (!location.startsWith(tagUriPrefix)) return null;
  return location.substring(tagUriPrefix.length);
}

/// Sort direction.
enum SortDirection { asc, desc }

/// A pollable state for listings and searches.
enum LoadState { idle, loading, ready, error }

/// A partition/mount reported by the platform (Computer view, devices).
class Partition {
  const Partition({
    required this.mountPoint,
    required this.fsType,
    required this.totalBytes,
    required this.usedBytes,
    required this.availableBytes,
    required this.device,
  });

  final String mountPoint;
  final String fsType;
  final int totalBytes;
  final int usedBytes;
  final int availableBytes;
  final String device;

  double get fraction =>
      totalBytes == 0 ? 0 : usedBytes.clamp(0, totalBytes) / totalBytes;
}

/// User preferences, persisted as JSON (mirrors the original `Prefs` type).
class Prefs {
  Prefs({
    this.showHidden = false,
    this.sortKey = SortKey.name,
    this.sortDesc = false,
    this.viewMode = ViewMode.grid,
    this.iconSize = 64,
    this.terminal = '',
    this.dirSizes = false,
    this.dirSizesTtlMinutes = 10,
    this.tagsEnabled = true,
    Set<String>? sidebarHidden,
  }) : sidebarHidden = sidebarHidden ?? <String>{};

  bool showHidden;
  SortKey sortKey;
  bool sortDesc;
  ViewMode viewMode;
  int iconSize;

  /// Terminal command template; empty means auto-detect.
  String terminal;

  /// Opt-in recursive folder sizes in the list view.
  bool dirSizes;
  int dirSizesTtlMinutes;

  /// Whether the tags feature is enabled at all.
  bool tagsEnabled;

  /// Ids of sidebar sections the user hid.
  Set<String> sidebarHidden;

  Map<String, dynamic> toJson() => {
        'showHidden': showHidden,
        'sortKey': sortKey.name,
        'sortDesc': sortDesc,
        'viewMode': viewMode.name,
        'iconSize': iconSize,
        'terminal': terminal,
        'dirSizes': dirSizes,
        'dirSizesTtlMinutes': dirSizesTtlMinutes,
        'tagsEnabled': tagsEnabled,
        'sidebarHidden': sidebarHidden.toList(),
      };

  static Prefs fromJson(Map<String, dynamic> json) {
    final p = Prefs(
      showHidden: json['showHidden'] as bool? ?? false,
      sortKey: sortKeyFromName(json['sortKey'] as String?),
      sortDesc: json['sortDesc'] as bool? ?? false,
      viewMode: viewModeFromName(json['viewMode'] as String?),
      iconSize: json['iconSize'] as int? ?? 64,
      terminal: json['terminal'] as String? ?? '',
      dirSizes: json['dirSizes'] as bool? ?? false,
      dirSizesTtlMinutes: json['dirSizesTtlMinutes'] as int? ?? 10,
      tagsEnabled: json['tagsEnabled'] as bool? ?? true,
      sidebarHidden: (json['sidebarHidden'] as List<dynamic>? ?? [])
          .cast<String>()
          .toSet(),
    );
    return p;
  }

  static SortKey sortKeyFromName(String? name) {
    switch (name) {
      case 'size':
        return SortKey.size;
      case 'type':
        return SortKey.type;
      case 'modified':
        return SortKey.modified;
      default:
        return SortKey.name;
    }
  }

  static ViewMode viewModeFromName(String? name) =>
      name == 'list' ? ViewMode.list : ViewMode.grid;
}
