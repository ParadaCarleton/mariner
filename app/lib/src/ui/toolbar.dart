//! Shared toolbar: history buttons, path bar (or location/search field),
//! view controls and the app menu.

import 'dart:io';

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/pane_state.dart';
import 'pathbar.dart';

class Toolbar extends StatefulWidget {
  final AppState state;
  const Toolbar({super.key, required this.state});

  @override
  State<Toolbar> createState() => _ToolbarState();
}

class _ToolbarState extends State<Toolbar> {
  final TextEditingController _location = TextEditingController();
  final TextEditingController _search = TextEditingController();
  FocusNode? _locationFocus;
  FocusNode? _searchFocus;

  @override
  void initState() {
    super.initState();
    _locationFocus = FocusNode();
    _searchFocus = FocusNode();
  }

  @override
  void dispose() {
    _location.dispose();
    _search.dispose();
    _locationFocus?.dispose();
    _searchFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final pane = state.activePane;
    final scheme = Theme.of(context).colorScheme;

    // Keep search field in sync with the pane's search state (post-frame to
    // avoid mutating controllers during build).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!pane.searching && _search.text.isNotEmpty) {
        _search.text = '';
      } else if (pane.searching && _search.text != pane.searchQuery) {
        _search.text = pane.searchQuery;
        _search.selection = TextSelection.collapsed(offset: _search.text.length);
      }
    });

    return Material(
      color: scheme.surfaceVariant,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          children: <Widget>[
            _iconButton(context, Icons.arrow_back_rounded, 'Back (Alt+←)',
                pane.canGoBack, () => state.goBack()),
            _iconButton(context, Icons.arrow_forward_rounded, 'Forward (Alt+→)',
                pane.canGoForward, () => state.goForward()),
            _iconButton(context, Icons.arrow_upward_rounded, 'Parent folder (Alt+↑)',
                pane.cwd != '/', () => state.goUp()),
            _iconButton(context, Icons.home_rounded, 'Home (Alt+Home)', true,
                () => state.goHome()),
            const SizedBox(width: 4),
            Expanded(
              child: state.locationMode
                  ? _buildLocationBar(context, pane)
                  : _buildPathOrSearch(context, pane),
            ),
            if (!state.locationMode && !pane.searching) ...[
              _iconButton(context, Icons.search_rounded, 'Search (Ctrl+F)', true, () {
                setState(() {
                  pane.startSearch('');
                });
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _searchFocus?.requestFocus();
                });
              }),
            ],
            _iconButton(
              context,
              pane.showHidden ? Icons.visibility_rounded : Icons.visibility_off_rounded,
              'Show hidden files (Ctrl+H)',
              true,
              () => state.toggleHidden(),
            ),
            _iconButton(
              context,
              state.prefs.viewMode == 'grid'
                  ? Icons.view_list_rounded
                  : Icons.grid_view_rounded,
              state.prefs.viewMode == 'grid' ? 'List view (Ctrl+1)' : 'Grid view (Ctrl+2)',
              true,
              () => state.toggleViewMode(),
            ),
            _overflowMenu(context),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationBar(BuildContext context, PaneState pane) {
    final scheme = Theme.of(context).colorScheme;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _location.text != pane.cwd) {
        _location.text = pane.cwd;
      }
    });
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: TextField(
        controller: _location,
        focusNode: _locationFocus,
        autofocus: true,
        style: const TextStyle(fontSize: 13),
        decoration: const InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        ),
        onSubmitted: (value) {
          widget.state.navigate(value.trim());
          widget.state.toggleLocationMode();
        },
        onTapOutside: (_) => widget.state.toggleLocationMode(),
      ),
    );
  }

  Widget _buildPathOrSearch(BuildContext context, PaneState pane) {
    if (pane.searching) {
      return Container(
        height: 30,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Row(
          children: <Widget>[
            const SizedBox(width: 8),
            Icon(Icons.search_rounded, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                style: const TextStyle(fontSize: 13),
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Search in this folder…',
                  contentPadding: EdgeInsets.symmetric(vertical: 6),
                ),
                onChanged: (q) => pane.startSearch(q),
                onSubmitted: (q) => pane.runSearch(q),
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.text_fields_rounded,
                size: 18,
                color: pane.searchContents
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              tooltip: pane.searchContents
                  ? 'Searching file contents — click for file names only'
                  : 'Searching file names — click to search contents too',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: () => pane.toggleSearchContents(),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 18),
              tooltip: 'Close search (Esc)',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: () => pane.cancelSearch(),
            ),
            const SizedBox(width: 4),
          ],
        ),
      );
    }
    return PathBar(state: widget.state, pane: pane);
  }

  Widget _overflowMenu(BuildContext context) {
    final state = widget.state;
    return PopupMenuButton<String>(
      tooltip: 'Menu',
      icon: const Icon(Icons.more_vert_rounded, size: 20),
      onSelected: (value) {
        switch (value) {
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
            state.sortBy(value.substring(5));
          case 'zoom-in':
            state.zoomIn();
          case 'zoom-out':
            state.zoomOut();
          case 'zoom-reset':
            state.zoomReset();
          case 'refresh':
            state.refreshActive();
          case 'du':
            state.analyzeDiskUsage();
          case 'prefs':
            state.onOpenPreferences?.call();
          case 'shortcuts':
            state.onShowShortcuts?.call();
          case 'about':
            state.onShowAbout?.call();
          case 'quit':
            // ignore: avoid_print
            exitApp();
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'new-folder',
          child: _menuRow(Icons.create_new_folder_rounded, 'New Folder…', 'Ctrl+Shift+N'),
        ),
        PopupMenuItem<String>(
          value: 'paste',
          child: _menuRow(Icons.content_paste_rounded, 'Paste', 'Ctrl+V'),
        ),
        PopupMenuItem<String>(
          value: 'select-all',
          child: _menuRow(Icons.select_all_rounded, 'Select All', 'Ctrl+A'),
        ),
        PopupMenuItem<String>(
          value: 'invert',
          child: _menuRow(Icons.flip_rounded, 'Invert Selection', 'Ctrl+Shift+I'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'sort-name',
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
        PopupMenuItem<String>(
          value: 'zoom-in',
          child: _menuRow(Icons.zoom_in_rounded, 'Zoom In', 'Ctrl++'),
        ),
        PopupMenuItem<String>(
          value: 'zoom-out',
          child: _menuRow(Icons.zoom_out_rounded, 'Zoom Out', 'Ctrl+−'),
        ),
        PopupMenuItem<String>(
          value: 'zoom-reset',
          child: _menuRow(Icons.zoom_out_map_rounded, 'Reset Zoom', 'Ctrl+0'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'du',
          child: _menuRow(Icons.donut_large_rounded, 'Analyze Disk Usage…'),
        ),
        PopupMenuItem<String>(
          value: 'refresh',
          child: _menuRow(Icons.refresh_rounded, 'Reload', 'Ctrl+R'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'prefs',
          child: _menuRow(Icons.settings_rounded, 'Preferences…', 'Ctrl+,'),
        ),
        PopupMenuItem<String>(
          value: 'shortcuts',
          child: _menuRow(Icons.keyboard_rounded, 'Keyboard Shortcuts', 'Ctrl+/'),
        ),
        PopupMenuItem<String>(
          value: 'about',
          child: _menuRow(Icons.info_outline_rounded, 'About Mariner'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: 'quit',
          child: _menuRow(Icons.exit_to_app_rounded, 'Quit', 'Ctrl+Q'),
        ),
      ],
    );
  }

  Widget _menuRow(IconData icon, String label, [String? hint]) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 17),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 13.5))),
        if (hint != null)
          Text(
            hint,
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
      ],
    );
  }

  Widget _iconButton(
    BuildContext context,
    IconData icon,
    String tooltip,
    bool enabled,
    VoidCallback onPressed,
  ) {
    return IconButton(
      icon: Icon(icon, size: 19),
      tooltip: tooltip,
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      onPressed: enabled ? onPressed : null,
    );
  }

  void exitApp() {
    // Desktop: close the window. dart:io exit is the reliable way on desktop.
    // ignore: avoid_print
    exit(0);
  }
}
