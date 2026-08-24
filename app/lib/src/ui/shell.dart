//! The main application shell: sidebar + tab bar + pane area + status bar,
//! plus overlays (Quick Look, command palette) and the app-level hooks.

import 'dart:io';

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/app_state.dart';
import '../state/operations.dart';
import 'command_palette.dart';
import 'context_menu.dart';
import 'dialogs.dart';
import 'operations_view.dart';
import 'panes.dart';
import 'quick_look.dart';
import 'shortcuts.dart';
import 'sidebar.dart';
import 'status_bar.dart';
import 'tab_bar.dart';
import 'toolbar.dart';

class Shell extends StatefulWidget {
  final AppState state;
  const Shell({super.key, required this.state});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    final state = widget.state;
    // Wire the UI hooks.
    state.onToast = _toast;
    state.onOpConflict = _showConflictDialog;
    state.onOpFinished = _onOpFinished;
    state.onConfirmTrash = _confirmTrash;
    state.onShowProperties = (entries) => showPropertiesDialog(context, state, entries);
    state.onAnalyzeDiskUsage = (entry) => showDiskUsageDialog(context, state, entry);
    state.onOpenPreferences = () => showPreferencesDialog(context, state);
    state.onShowShortcuts = () => showShortcutsDialog(context);
    state.onShowAbout = () => showAboutDialog(context, state);
    state.onShowCommandRunner = () => showCommandRunnerDialog(context, state);
    state.onShowBatchRename = () => showBatchRenameDialog(context, state);
    state.onShowSelectMatching = () => showSelectMatchingDialog(context, state);
    state.onNewFolder = () => _newFolderDialog();
    state.onRenameSelected = () => _renameDialog();
    state.onShowOperations = () => showOperationsSheet(context, state);
    state.init();
  }

  @override
  void dispose() {
    widget.state.dispose();
    super.dispose();
  }

  void _toast(String message) {
    _messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ));
  }

  void _onOpFinished(OpInfo op) {
    if (!mounted) return;
    if (op.kind == 'search') return; // the pane manages its own search state
    switch (op.status) {
      case 'done':
        _toast('${_opLabel(op.kind)} finished');
        widget.state.refreshAll();
      case 'error':
        _toast('${_opLabel(op.kind)} failed: ${op.error ?? 'unknown error'}');
        widget.state.refreshAll();
      case 'cancelled':
        _toast('${_opLabel(op.kind)} cancelled');
        widget.state.refreshAll();
      default:
        break;
    }
  }

  String _opLabel(String kind) {
    switch (kind) {
      case 'copy':
        return 'Copy';
      case 'move':
        return 'Move';
      case 'trash':
        return 'Move to trash';
      case 'delete':
        return 'Delete';
      case 'empty-trash':
        return 'Empty trash';
      default:
        return kind;
    }
  }

  void _showConflictDialog(OpInfo op) {
    if (!mounted) return;
    showConflictDialog(context, widget.state, op);
  }

  Future<bool> _confirmTrash(List<FsEntry> entries, bool permanent) async {
    if (!widget.state.prefs.confirmDelete) return true;
    final result = await showDeleteConfirmDialog(context, entries, permanent: permanent);
    return result == true;
  }

  Future<void> _newFolderDialog() async {
    final name = await showNameDialog(
      context,
      title: 'New Folder',
      label: 'Folder name',
      initial: 'New Folder',
      confirmText: 'Create',
    );
    if (name != null && name.isNotEmpty) {
      await widget.state.newFolder(name);
    }
  }

  Future<void> _renameDialog() async {
    final entries = widget.state.activePane.selectedEntries;
    if (entries.length != 1) return;
    final name = await showNameDialog(
      context,
      title: 'Rename',
      label: 'New name',
      initial: entries.first.name,
      confirmText: 'Rename',
    );
    if (name != null && name.isNotEmpty && name != entries.first.name) {
      await widget.state.renameEntry(entries.first, name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return ScaffoldMessenger(
      key: _messengerKey,
      child: Scaffold(
        body: CallbackShortcuts(
          bindings: buildShortcutBindings(state),
          child: Focus(
            autofocus: true,
            child: ListenableBuilder(
              listenable: state,
              builder: (context, _) {
                return Stack(
                  children: <Widget>[
                    Column(
                      children: <Widget>[
                        Toolbar(state: state),
                        TabBarStrip(state: state),
                        Expanded(
                          child: IndexedStack(
                            index: state.activeTabIndex,
                            children: <Widget>[
                              for (final tab in state.tabs) PaneArea(state: state, tab: tab),
                            ],
                          ),
                        ),
                        StatusBar(state: state),
                      ],
                    ),
                    if (state.quickLookOpen)
                      Positioned(
                        top: 0,
                        right: 0,
                        bottom: 0,
                        width: MediaQuery.of(context).size.width * 0.55,
                        child: QuickLookPanel(state: state),
                      ),
                    if (state.paletteOpen)
                      Positioned.fill(child: CommandPalette(state: state)),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
