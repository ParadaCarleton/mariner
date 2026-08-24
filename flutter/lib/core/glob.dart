/// Shell-style glob matching for "Select Items Matching", mirroring
/// `src/core/glob.ts`. Supports `*` and `?`; matching is case-insensitive and
/// anchored; every other character matches literally.
library mariner.glob;

/// Compiles [glob] to an anchored, case-insensitive RegExp, or null when it
/// is empty/whitespace (which should match nothing).
RegExp? globToRegExp(String glob) {
  final pattern = glob.trim();
  if (pattern.isEmpty) return null;
  final sb = StringBuffer();
  for (final ch in pattern.split('')) {
    if (ch == '*') {
      sb.write('.*');
    } else if (ch == '?') {
      sb.write('.');
    } else if (RegExp(r'[.*+?^${}()|[\]\\]').hasMatch(ch)) {
      sb.write(r'\');
      sb.write(ch);
    } else {
      sb.write(ch);
    }
  }
  try {
    return RegExp('^${sb.toString()}\$', caseSensitive: false);
  } catch (_) {
    return null;
  }
}

/// A predicate testing a name against [pattern] (empty pattern → reject all).
bool Function(String) globMatcher(String pattern) {
  final re = globToRegExp(pattern);
  return re == null ? (name) => false : (name) => re.hasMatch(name);
}
