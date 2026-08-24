/// Undo/redo stack of inverse operations, mirroring
/// `src/services/undo-service.ts`.
library mariner.undo_service;

import 'package:flutter/foundation.dart';

/// A reversable operation: [undo] must exactly reverse what [redo] did.
class UndoAction {
  UndoAction({required this.label, required this.undo, required this.redo});

  final String label;
  final Future<void> Function() undo;
  final Future<void> Function() redo;
}

class UndoService extends ChangeNotifier {
  final List<UndoAction> _undoStack = [];
  final List<UndoAction> _redoStack = [];

  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  String? get undoLabel => _undoStack.isEmpty ? null : _undoStack.last.label;

  void push(UndoAction action) {
    _undoStack.add(action);
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
    notifyListeners();
  }

  Future<bool> undo() async {
    if (_undoStack.isEmpty) return false;
    final action = _undoStack.removeLast();
    await action.undo();
    _redoStack.add(action);
    notifyListeners();
    return true;
  }

  Future<bool> redo() async {
    if (_redoStack.isEmpty) return false;
    final action = _redoStack.removeLast();
    await action.redo();
    _undoStack.add(action);
    notifyListeners();
    return true;
  }
}
