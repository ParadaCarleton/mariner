//! The pane area: one pane, or two panes side-by-side with a draggable split.

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../state/tab_state.dart';
import 'pane_view.dart';

class PaneArea extends StatelessWidget {
  final AppState state;
  final TabState tab;
  const PaneArea({super.key, required this.state, required this.tab});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tab,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    if (!tab.split) {
      return PaneView(state: state, pane: tab.panes[0], focused: true);
    }
    return Row(
      children: <Widget>[
        Expanded(
          flex: (tab.splitFraction * 1000).round(),
          child: PaneView(
            state: state,
            pane: tab.panes[0],
            focused: tab.activePaneIndex == 0,
          ),
        ),
        _Splitter(
          onDrag: (delta) {
            final width = MediaQuery.of(context).size.width;
            if (width <= 0) return;
            final next = tab.splitFraction + delta.dx / width;
            tab.splitFraction = next.clamp(0.15, 0.85).toDouble();
            tab.notifyListeners();
          },
        ),
        Expanded(
          flex: ((1.0 - tab.splitFraction) * 1000).round(),
          child: PaneView(
            state: state,
            pane: tab.panes[1],
            focused: tab.activePaneIndex == 1,
          ),
        ),
      ],
    );
  }
}

class _Splitter extends StatelessWidget {
  final ValueChanged<DragUpdateDetails> onDrag;
  const _Splitter({required this.onDrag});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: onDrag,
        child: Container(
          width: 5,
          color: Colors.transparent,
          child: Center(
            child: Container(
              width: 2,
              height: 48,
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
