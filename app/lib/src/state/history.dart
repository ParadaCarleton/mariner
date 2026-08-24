//! Back/forward navigation history for a pane.

class History {
  final List<String> _back = <String>[];
  final List<String> _fwd = <String>[];

  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _fwd.isNotEmpty;

  void push(String path) {
    _back.add(path);
    _fwd.clear();
  }

  String? back() => _back.isEmpty ? null : _back.removeLast();

  String? forward() => _fwd.isEmpty ? null : _fwd.removeLast();

  void clearForward() => _fwd.clear();

  void clear() {
    _back.clear();
    _fwd.clear();
  }
}
