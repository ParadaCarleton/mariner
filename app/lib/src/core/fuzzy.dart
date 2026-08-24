//! Fuzzy matching (fzy-flavoured) for type-ahead selection and the command
//! palette. Returns 0..1 scores; 0 means no match.

double fuzzyScore(String query, String text) {
  if (query.isEmpty) return 1.0;
  final q = query.toLowerCase();
  final t = text.toLowerCase();
  if (t.contains(q)) {
    // Prefer matches at the start of the string.
    final idx = t.indexOf(q);
    return 0.9 - idx * 0.02;
  }
  // Subsequence match: characters of q appear in order in t.
  final qc = q.codeUnits;
  final tc = t.codeUnits;
  int qi = 0;
  int runs = 0;
  int? prev;
  for (var i = 0; i < tc.length && qi < qc.length; i++) {
    if (tc[i] == qc[qi]) {
      if (prev != null && i == prev + 1) runs++;
      prev = i;
      qi++;
    }
  }
  if (qi < qc.length) return 0.0;
  // Score: coverage + consecutive-run bonus, small penalty for length.
  final coverage = qi / (t.length + 4);
  return (0.4 + coverage * 0.5 + runs * 0.05).clamp(0.0, 1.0).toDouble();
}
