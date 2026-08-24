//! Operations queue: polls the backend for operation progress, surfaces
//! conflicts and completions.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../backend/api_client.dart';
import '../models.dart';

class OperationsQueue extends ChangeNotifier {
  final BackendClient api;

  /// Called when an operation transitions into the "conflict" state.
  final void Function(OpInfo op) onConflict;

  /// Called when an operation finishes (done/error/cancelled).
  final void Function(OpInfo op) onFinished;

  final List<OpInfo> _ops = <OpInfo>[];
  Timer? _timer;
  final Map<int, String> _lastStatus = <int, String>{};

  OperationsQueue({required this.api, required this.onConflict, required this.onFinished});

  List<OpInfo> get ops => List.unmodifiable(_ops);

  List<OpInfo> get activeOps =>
      _ops.where((o) => o.isRunning || o.isConflict).toList();

  bool get hasActive => _ops.any((o) => o.isRunning || o.isConflict);

  /// Start an operation; returns its backend op id.
  Future<int> start(String endpoint, Map<String, dynamic> body) async {
    final j = await api.postJson(endpoint, body);
    final id = j['opId'] is num ? (j['opId'] as num).toInt() : -1;
    _ensurePolling();
    return id;
  }

  Future<void> cancel(int id) async {
    try {
      await api.postJson('/api/ops/$id/cancel', <String, dynamic>{});
    } on ApiException {
      // Ignore: the op may already be finished.
    }
  }

  Future<void> resolve(int id, String policy, bool applyToAll) async {
    try {
      await api.postJson('/api/ops/$id/resolve', <String, dynamic>{
        'conflict': policy,
        'applyToAll': applyToAll,
      });
    } on ApiException {
      // Ignore: the op may already be finished.
    }
  }

  void clearFinished() {
    _ops.removeWhere((o) => o.isFinished);
    for (final id in _lastStatus.keys.toList()) {
      if (!_ops.any((o) => o.id == id)) _lastStatus.remove(id);
    }
    notifyListeners();
  }

  void remove(int id) {
    _ops.removeWhere((o) => o.id == id);
    _lastStatus.remove(id);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  // -- polling --------------------------------------------------------------

  void _ensurePolling() {
    _timer ??= Timer.periodic(const Duration(milliseconds: 250), (_) => poll());
  }

  Future<void> poll() async {
    List<Map<String, dynamic>> list;
    try {
      final j = await api.getJson('/api/ops');
      list = (j['ops'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
    } on ApiException {
      return;
    } catch (_) {
      return;
    }
    final seen = <int>{};
    var changed = false;
    for (final raw in list) {
      final op = OpInfo.fromJson(raw);
      seen.add(op.id);
      final prev = _lastStatus[op.id];
      if (prev != op.status) {
        changed = true;
        _lastStatus[op.id] = op.status;
        if (op.isConflict && prev != 'conflict') {
          onConflict(op);
        } else if (op.isFinished && (prev == null || !_isFinishedStatus(prev))) {
          onFinished(op);
        }
      }
      final existing = _ops.indexWhere((o) => o.id == op.id);
      if (existing >= 0) {
        _ops[existing] = op;
      } else {
        _ops.add(op);
        changed = true;
      }
    }
    // Drop ops the backend no longer reports.
    final removed = _ops.where((o) => !seen.contains(o.id)).map((o) => o.id).toList();
    if (removed.isNotEmpty) {
      _ops.removeWhere((o) => removed.contains(o.id));
      for (final id in removed) {
        _lastStatus.remove(id);
      }
      changed = true;
    }
    if (changed) notifyListeners();
    if (!hasActive && _ops.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  bool _isFinishedStatus(String s) =>
      s == 'done' || s == 'error' || s == 'cancelled';
}
