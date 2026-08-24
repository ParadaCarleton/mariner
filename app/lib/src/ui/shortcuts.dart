//! Keyboard shortcuts: shell-level bindings + the shortcuts reference table.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../state/app_state.dart';

/// Build the shell-level shortcut bindings. Keys typed into text fields are
/// handled by the focused text field first (Flutter resolves the nearest
/// Shortcuts widget), so editing stays safe.
Map<ShortcutActivator, VoidCallback> buildShortcutBindings(AppState state) {
  return <ShortcutActivator, VoidCallback>{
    // Navigation
    SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): state.goBack,
    SingleActivator(LogicalKeyboardKey.arrowRight, alt: true): state.goForward,
    SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): state.goUp,
    SingleActivator(LogicalKeyboardKey.home, alt: true): state.goHome,
    SingleActivator(LogicalKeyboardKey.keyR, control: true): state.refreshActive,
    LogicalKeyboardKey.f5: state.refreshActive,
    // Tabs / panes
    SingleActivator(LogicalKeyboardKey.keyT, control: true): () => state.newTab(),
    SingleActivator(LogicalKeyboardKey.keyW, control: true): () => state.closeTab(state.activeTabIndex),
    SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
        state.paletteOpen ? state.closePalette() : state.openPalette(),
    LogicalKeyboardKey.f3: state.toggleSplit,
    LogicalKeyboardKey.f6: state.focusOtherPane,
    SingleActivator(LogicalKeyboardKey.keyL, control: true): state.toggleLocationMode,
    SingleActivator(LogicalKeyboardKey.keyF, control: true): () => state.activePane.startSearch(''),
    SingleActivator(LogicalKeyboardKey.keyH, control: true): state.toggleHidden,
    // Selection
    SingleActivator(LogicalKeyboardKey.keyA, control: true): state.selectAll,
    SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
        state.onShowSelectMatching?.call(),
    // Clipboard
    SingleActivator(LogicalKeyboardKey.keyC, control: true): state.copySelection,
    SingleActivator(LogicalKeyboardKey.keyX, control: true): state.cutSelection,
    SingleActivator(LogicalKeyboardKey.keyV, control: true): () => state.paste(),
    SingleActivator(LogicalKeyboardKey.keyC, control: true, shift: true): () =>
        state.copyToOtherPane(),
    SingleActivator(LogicalKeyboardKey.keyX, control: true, shift: true): () =>
        state.moveToOtherPane(),
    // Undo / redo
    SingleActivator(LogicalKeyboardKey.keyZ, control: true): () => state.undo(),
    SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () => state.redo(),
    // Files
    SingleActivator(LogicalKeyboardKey.keyN, control: true, shift: true): () =>
        state.onNewFolder?.call(),
    LogicalKeyboardKey.f2: () => state.onRenameSelected?.call(),
    LogicalKeyboardKey.delete: () => state.trashSelected(),
    SingleActivator(LogicalKeyboardKey.delete, shift: true): () =>
        state.trashSelected(permanent: true),
    SingleActivator(LogicalKeyboardKey.keyM, control: true): () => state.createLink(),
    // View
    SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
        state.updatePrefs(state.prefs.copyWith(viewMode: 'list')),
    SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
        state.updatePrefs(state.prefs.copyWith(viewMode: 'grid')),
    SingleActivator(LogicalKeyboardKey.equal, control: true): state.zoomIn,
    SingleActivator(LogicalKeyboardKey.add, control: true): state.zoomIn,
    SingleActivator(LogicalKeyboardKey.minus, control: true): state.zoomOut,
    SingleActivator(LogicalKeyboardKey.digit0, control: true): state.zoomReset,
    // Dialogs / app
    SingleActivator(LogicalKeyboardKey.keyI, control: true): state.showProperties,
    SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
        state.onOpenPreferences?.call(),
    SingleActivator(LogicalKeyboardKey.slash, control: true): () =>
        state.onShowShortcuts?.call(),
    SingleActivator(LogicalKeyboardKey.keyQ, control: true): () {
      // Quit on desktop.
      // ignore: avoid_print
      SystemNavigator.pop();
    },
  };
}

/// Shortcut reference for the shortcuts dialog.
class ShortcutRow {
  final String action;
  final String keys;
  const ShortcutRow(this.action, this.keys);
}

const List<ShortcutRow> kShortcuts = <ShortcutRow>[
  ShortcutRow('Back', 'Alt+←'),
  ShortcutRow('Forward', 'Alt+→'),
  ShortcutRow('Parent folder', 'Alt+↑'),
  ShortcutRow('Home folder', 'Alt+Home'),
  ShortcutRow('Reload', 'Ctrl+R / F5'),
  ShortcutRow('New tab', 'Ctrl+T'),
  ShortcutRow('Close tab', 'Ctrl+W'),
  ShortcutRow('Command palette', 'Ctrl+P'),
  ShortcutRow('Toggle split view', 'F3'),
  ShortcutRow('Focus other pane', 'F6'),
  ShortcutRow('Location bar', 'Ctrl+L'),
  ShortcutRow('Search', 'Ctrl+F'),
  ShortcutRow('Show hidden files', 'Ctrl+H'),
  ShortcutRow('Select all', 'Ctrl+A'),
  ShortcutRow('Select items matching…', 'Ctrl+S'),
  ShortcutRow('Copy', 'Ctrl+C'),
  ShortcutRow('Cut', 'Ctrl+X'),
  ShortcutRow('Paste', 'Ctrl+V'),
  ShortcutRow('Copy to other pane', 'Ctrl+Shift+C'),
  ShortcutRow('Move to other pane', 'Ctrl+Shift+X'),
  ShortcutRow('Undo', 'Ctrl+Z'),
  ShortcutRow('Redo', 'Ctrl+Shift+Z'),
  ShortcutRow('New folder', 'Ctrl+Shift+N'),
  ShortcutRow('Rename', 'F2'),
  ShortcutRow('Move to trash', 'Delete'),
  ShortcutRow('Delete permanently', 'Shift+Delete'),
  ShortcutRow('Create link', 'Ctrl+M'),
  ShortcutRow('List view', 'Ctrl+1'),
  ShortcutRow('Grid view', 'Ctrl+2'),
  ShortcutRow('Zoom in / out / reset', 'Ctrl++ / Ctrl+− / Ctrl+0'),
  ShortcutRow('Quick Look preview', 'Space'),
  ShortcutRow('Open', 'Enter'),
  ShortcutRow('Properties', 'Ctrl+I'),
  ShortcutRow('Preferences', 'Ctrl+,'),
  ShortcutRow('Keyboard shortcuts', 'Ctrl+/'),
  ShortcutRow('Type to select', 'Type any characters'),
];
