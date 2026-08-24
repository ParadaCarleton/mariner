//! Right-click context menus for entries and the pane background.

import 'package:flutter/material.dart';

import '../models.dart';
import '../state/app_state.dart';
import 'dialogs.dart';

/// Context menu for a single entry at a global screen position.
Future<void> showEntryContextMenu(
  BuildContext context,
  AppState state,
  FsEntry entry,
  Offset globalPos,
) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final local = overlay.globalToLocal(globalPos);
  final result = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      overlay.size.width - local.dx,
      overlay.size.height - local.dy,
    ),
    items: <PopupMenuEntry<String>>[
      _item('open', Icons.open_in_new_rounded, 'Open', hint: 'Enter'),
      if (entry.isDir)
        _item('new-tab', Icons.tab_rounded, 'Open in New Tab', hint: 'Ctrl+Enter'),
      _item('preview', Icons.visibility_rounded, 'Quick Look', hint: 'Space'),
      const PopupMenuDivider(),
      _item('cut', Icons.content_cut_rounded, 'Cut', hint: 'Ctrl+X'),
      _item('copy', Icons.content_copy_rounded, 'Copy', hint: 'Ctrl+C'),
      if (state.otherPane != null) ...[
        _item('copy-other', Icons.copy_all_rounded, 'Copy to Other Pane', hint: 'Ctrl+Shift+C'),
        _item('move-other', Icons.drive_file_move_rounded, 'Move to Other Pane', hint: 'Ctrl+Shift+X'),
      ],
      _item('rename', Icons.edit_rounded, 'Rename…', hint: 'F2'),
      _item('link', Icons.link_rounded, 'Create Link', hint: 'Ctrl+M'),
      const PopupMenuDivider(),
      _item('trash', Icons.delete_rounded, 'Move to Trash', hint: 'Delete'),
      _item('delete', Icons.delete_forever_rounded, 'Delete Permanently…', hint: 'Shift+Delete'),
      const PopupMenuDivider(),
      if (entry.isDir)
        _item('du', Icons.donut_large_rounded, 'Analyze Disk Usage'),
      _item('properties', Icons.info_outline_rounded, 'Properties', hint: 'Ctrl+I'),
    ],
  );

  switch (result) {
    case 'open':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.openSelected();
    case 'new-tab':
      state.openInNewTab();
    case 'preview':
      final idx = state.activePane.sortedEntries.indexWhere((e) => e.path == entry.path);
      if (idx >= 0) state.openQuickLook(state.activePane, idx);
    case 'cut':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.cutSelection();
    case 'copy':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.copySelection();
    case 'copy-other':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.copyToOtherPane();
    case 'move-other':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.moveToOtherPane();
    case 'rename':
      final name = await showNameDialog(
        context,
        title: 'Rename',
        label: 'New name',
        initial: entry.name,
        confirmText: 'Rename',
      );
      if (name != null && name.isNotEmpty && name != entry.name) {
        await state.renameEntry(entry, name);
      }
    case 'link':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.createLink();
    case 'trash':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.trashSelected();
    case 'delete':
      state.activePane.selection
        ..clear()
        ..add(entry.path);
      state.trashSelected(permanent: true);
    case 'du':
      if (entry.isDir) state.onAnalyzeDiskUsage?.call(entry);
    case 'properties':
      state.onShowProperties?.call(<FsEntry>[entry]);
  }
}

/// Background (empty space) context menu.
Future<void> showBackgroundContextMenu(
  BuildContext context,
  AppState state,
  Offset globalPos,
) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final local = overlay.globalToLocal(globalPos);
  final result = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      overlay.size.width - local.dx,
      overlay.size.height - local.dy,
    ),
    items: <PopupMenuEntry<String>>[
      _item('new-folder', Icons.create_new_folder_rounded, 'New Folder…', hint: 'Ctrl+Shift+N'),
      if (state.clipboard != null)
        _item('paste', Icons.content_paste_rounded, 'Paste', hint: 'Ctrl+V'),
      _item('select-all', Icons.select_all_rounded, 'Select All', hint: 'Ctrl+A'),
      _item('invert', Icons.flip_rounded, 'Invert Selection'),
      const PopupMenuDivider(),
      const PopupMenuItem<String>(
        value: 'sort-header',
        enabled: false,
        child: Text('Sort by', style: TextStyle(fontWeight: FontWeight.w600)),
      ),
      CheckedPopupMenuItem<String>(
        value: 'sort-name',
        checked: state.prefs.sortKey == 'name',
        child: const Text('Name'),
      ),
      CheckedPopupMenuItem<String>(
        value: 'sort-size',
        checked: state.prefs.sortKey == 'size',
        child: const Text('Size'),
      ),
      CheckedPopupMenuItem<String>(
        value: 'sort-type',
        checked: state.prefs.sortKey == 'type',
        child: const Text('Type'),
      ),
      CheckedPopupMenuItem<String>(
        value: 'sort-modified',
        checked: state.prefs.sortKey == 'modified',
        child: const Text('Modified'),
      ),
      const PopupMenuDivider(),
      _item('view-grid', Icons.grid_view_rounded, 'Grid View', hint: 'Ctrl+2'),
      _item('view-list', Icons.view_list_rounded, 'List View', hint: 'Ctrl+1'),
      _item('hidden', Icons.visibility_off_rounded, 'Show Hidden Files', hint: 'Ctrl+H'),
      _item('refresh', Icons.refresh_rounded, 'Reload', hint: 'Ctrl+R'),
      _item('du', Icons.donut_large_rounded, 'Analyze Disk Usage'),
      _item('properties', Icons.info_outline_rounded, 'Properties'),
      const PopupMenuDivider(),
      _item('prefs', Icons.settings_rounded, 'Preferences…', hint: 'Ctrl+,'),
    ],
  );

  switch (result) {
    case 'new-folder':
      state.onNewFolder?.call();
    case 'paste':
      state.paste();
    case 'select-all':
      state.selectAll();
    case 'invert':
      state.invertSelection();
    case 'sort-name':
    case 'sort-size':
    case 'sort-type':
    case 'sort-modified':
      state.sortBy(result!.substring(5));
    case 'view-grid':
      state.updatePrefs(state.prefs.copyWith(viewMode: 'grid'));
    case 'view-list':
      state.updatePrefs(state.prefs.copyWith(viewMode: 'list'));
    case 'hidden':
      state.toggleHidden();
    case 'refresh':
      state.refreshActive();
    case 'du':
      state.analyzeDiskUsage();
    case 'properties':
      state.showProperties();
    case 'prefs':
      state.onOpenPreferences?.call();
  }
}

PopupMenuItem<String> _item(String value, IconData icon, String label, {String? hint}) {
  return PopupMenuItem<String>(
    value: value,
    child: Row(
      children: <Widget>[
        Icon(icon, size: 17),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5))),
        if (hint != null)
          Text(
            hint,
            style: const TextStyle(fontSize: 11, color: Color(0xFF9A9996)),
          ),
      ],
    ),
  );
}
