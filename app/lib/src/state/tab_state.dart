//! One tab = one or two panes (dual-pane split view, F3).

import 'package:flutter/foundation.dart';

import 'pane_state.dart';

class TabState extends ChangeNotifier {
  final String id;
  final List<PaneState> panes;
  int activePaneIndex = 0;
  bool split = false;
  double splitFraction = 0.5;

  TabState({required this.id, required PaneState firstPane})
      : panes = <PaneState>[firstPane];

  PaneState get activePane => panes[activePaneIndex];

  PaneState? get otherPane => split && panes.length > 1
      ? panes[1 - activePaneIndex]
      : null;

  void setActivePane(int index) {
    if (index < 0 || index >= panes.length || index == activePaneIndex) return;
    activePaneIndex = index;
    notifyListeners();
  }

  /// Toggle dual-pane mode. The second pane starts at the same folder.
  void toggleSplit() {
    if (split) {
      // Close the inactive pane (keep the active one).
      final keep = activePaneIndex;
      final removed = panes[1 - keep];
      panes.removeAt(1 - keep);
      activePaneIndex = 0;
      removed.dispose();
      split = false;
    } else {
      final second = PaneState(
        api: activePane.api,
        onVisited: activePane.onVisited,
        initialPath: activePane.cwd,
      )..showHidden = activePane.showHidden;
      second.onOpenFile = activePane.onOpenFile;
      panes.add(second);
      split = true;
      second.load();
    }
    notifyListeners();
  }

  /// Focus the other pane (F6).
  void focusOtherPane() {
    if (!split) return;
    setActivePane(1 - activePaneIndex);
  }

  @override
  void dispose() {
    for (final p in panes) {
      p.dispose();
    }
    super.dispose();
  }
}
