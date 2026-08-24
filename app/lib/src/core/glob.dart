//! Glob matching for "Select Items Matching" (Ctrl+S): `*`, `?`, `[...]`.

bool globMatch(String pattern, String name) {
  return _match(pattern, name);
}

bool _match(String p, String s) {
  int pi = 0, si = 0;
  int star = -1, mark = -1;
  while (si < s.length) {
    if (pi < p.length) {
      final pc = p[pi];
      if (pc == '*') {
        star = pi++;
        mark = si;
        continue;
      }
      if (pc == '?') {
        pi++;
        si++;
        continue;
      }
      if (pc == '[' && pi + 1 < p.length) {
        // Character class: [abc], [a-z], [!abc]
        final negate = p[pi + 1] == '!' || p[pi + 1] == '^';
        var j = pi + (negate ? 2 : 1);
        var matched = false;
        while (j < p.length && p[j] != ']') {
          if (j + 2 < p.length && p[j + 1] == '-') {
            if (s[si].codeUnitAt(0) >= p[j].codeUnitAt(0) &&
                s[si].codeUnitAt(0) <= p[j + 2].codeUnitAt(0)) {
              matched = true;
            }
            j += 3;
          } else {
            if (p[j] == s[si]) matched = true;
            j++;
          }
        }
        if (matched == negate) {
          // no match: backtrack to last star if any
          if (star >= 0) {
            mark++;
            si = mark;
            pi = star + 1;
            continue;
          }
          return false;
        }
        pi = j + 1;
        si++;
        continue;
      }
      if (pc == s[si]) {
        pi++;
        si++;
        continue;
      }
    }
    // Mismatch: backtrack to last star if any.
    if (star >= 0) {
      mark++;
      si = mark;
      pi = star + 1;
      continue;
    }
    return false;
  }
  while (pi < p.length && p[pi] == '*') {
    pi++;
  }
  return pi == p.length;
}
