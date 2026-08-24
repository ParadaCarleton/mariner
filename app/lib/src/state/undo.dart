//! Undo/redo stack. Each entry records enough to run the inverse of an
//! operation (the backend itself is stateless about history).

class UndoEntry {
  /// copy | move | trash | rename | mkdir
  final String kind;

  /// Original source paths (before the operation).
  final List<String> sources;

  /// Destination directory (for copy/move) or the created path (mkdir).
  final String dest;

  /// Names as they exist at the destination after the operation.
  final List<String> names;

  /// For rename: from/to full paths.
  final String? from;
  final String? to;

  const UndoEntry({
    required this.kind,
    this.sources = const [],
    this.dest = '',
    this.names = const [],
    this.from,
    this.to,
  });

  String describe() {
    switch (kind) {
      case 'copy':
        return 'Copy ${names.length} item(s)';
      case 'move':
        return 'Move ${names.length} item(s)';
      case 'trash':
        return 'Move ${sources.length} item(s) to trash';
      case 'rename':
        return 'Rename to "${from == null ? '' : from!.split('/').last}"';
      case 'mkdir':
        return 'Create folder "${dest.split('/').last}"';
      default:
        return kind;
    }
  }
}

class UndoStack {
  final List<UndoEntry> _undo = <UndoEntry>[];
  final List<UndoEntry> _redo = <UndoEntry>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void push(UndoEntry entry) {
    _undo.add(entry);
    _redo.clear();
  }

  UndoEntry? pop() => _undo.isEmpty ? null : _undo.removeLast();

  void pushRedo(UndoEntry entry) => _redo.add(entry);

  UndoEntry? popRedo() => _redo.isEmpty ? null : _redo.removeLast();

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
