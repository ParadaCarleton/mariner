/// Pure back/forward history over location strings, mirroring
/// `src/core/navigation.ts`.
library mariner.navigation;

class History {
  final List<String> _back = [];
  final List<String> _forward = [];

  bool get canGoBack => _back.isNotEmpty;
  bool get canGoForward => _forward.isNotEmpty;

  /// Record a departure from [from] (clears the forward stack).
  void visit(String? from) {
    if (from != null) {
      _back.add(from);
      _forward.clear();
    }
  }

  /// Returns the location to go back to, or null.
  String? goBack(String current) {
    if (_back.isEmpty) return null;
    _forward.add(current);
    return _back.removeLast();
  }

  /// Returns the location to go forward to, or null.
  String? goForward(String current) {
    if (_forward.isEmpty) return null;
    _back.add(current);
    return _forward.removeLast();
  }

  void clear() {
    _back.clear();
    _forward.clear();
  }
}
