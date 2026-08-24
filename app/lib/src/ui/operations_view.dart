//! Bottom sheet listing all file operations with progress + cancel.

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/app_state.dart';

Future<void> showOperationsSheet(BuildContext context, AppState state) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (context) => _OperationsSheet(state: state),
  );
}

class _OperationsSheet extends StatelessWidget {
  final AppState state;
  const _OperationsSheet({required this.state});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ops = state.ops.ops;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            child: Row(
              children: <Widget>[
                const Text(
                  'Operations',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const Spacer(),
                if (ops.any((o) => o.isFinished))
                  TextButton(
                    onPressed: () => state.ops.clearFinished(),
                    child: const Text('Clear finished'),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Flexible(
            child: ops.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      'No operations yet',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: ops.length,
                    itemBuilder: (context, index) => _OpTile(state: state, op: ops[index]),
                  ),
          ),
        ],
      ),
    );
  }
}

class _OpTile extends StatelessWidget {
  final AppState state;
  final OpInfo op;
  const _OpTile({required this.state, required this.op});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = _label(op);
    final running = op.isRunning || op.isConflict;
    final isConflict = op.isConflict;
    return ListTile(
      dense: true,
      leading: Icon(
        _icon(op),
        size: 20,
        color: isConflict
            ? scheme.error
            : op.status == 'done'
                ? const Color(0xFF2E9E5B)
                : scheme.primary,
      ),
      title: Text(label, style: const TextStyle(fontSize: 13)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (running && op.totalItems > 0) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: op.progress.clamp(0.0, 1.0).toDouble(),
                minHeight: 4,
                backgroundColor: scheme.surfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${op.doneItems} / ${op.totalItems}'
              '${op.message.isNotEmpty ? ' — ${op.message}' : ''}',
              style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
            ),
          ] else if (op.message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                op.message,
                style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
      trailing: running
          ? IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              tooltip: 'Cancel',
              onPressed: () => state.ops.cancel(op.id),
            )
          : IconButton(
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
              tooltip: 'Dismiss',
              onPressed: () => state.ops.remove(op.id),
            ),
    );
  }

  String _label(OpInfo op) {
    final kind = op.kind;
    final status = op.status;
    String base;
    switch (kind) {
      case 'copy':
        base = 'Copy';
        break;
      case 'move':
        base = 'Move';
        break;
      case 'trash':
        base = 'Move to trash';
        break;
      case 'delete':
        base = 'Delete';
        break;
      case 'empty-trash':
        base = 'Empty trash';
        break;
      case 'search':
        base = 'Search';
        break;
      default:
        base = kind;
    }
    String statusLabel;
    switch (status) {
      case 'running':
        statusLabel = 'Running';
        break;
      case 'conflict':
        statusLabel = 'Needs attention';
        break;
      case 'done':
        statusLabel = 'Finished';
        break;
      case 'cancelled':
        statusLabel = 'Cancelled';
        break;
      case 'error':
        statusLabel = 'Failed';
        break;
      default:
        statusLabel = status;
    }
    return '$base — $statusLabel';
  }

  IconData _icon(OpInfo op) {
    switch (op.kind) {
      case 'copy':
        return Icons.content_copy_rounded;
      case 'move':
        return Icons.drive_file_move_rounded;
      case 'trash':
      case 'delete':
        return Icons.delete_rounded;
      case 'empty-trash':
        return Icons.delete_sweep_rounded;
      case 'search':
        return Icons.search_rounded;
      default:
        return Icons.settings_rounded;
    }
  }
}
