/// Fuzzy matcher for type-to-select and the command palette. A port of the
/// vendored fzy scorer in `src/core/fuzzy-match.ts` (itself a port of
/// jhawthorn/fzy's `match.c`): a Smith-Waterman-style dynamic program,
/// rewarding word-boundary / camelCase matches and penalising gaps.
library mariner.fuzzy_match;

import 'dart:typed_data';

/// A match result: a higher [score] is better; [positions] are the text
/// indices the query matched, in order.
class FuzzyMatch {
  const FuzzyMatch(this.score, this.positions);
  final double score;
  final List<int> positions;
}

/// Query-independent precompute for a candidate text.
class FuzzyPrepared {
  FuzzyPrepared(this.text) : lowerText = text.toLowerCase() {
    final n = text.length;
    bonus = Float64List(n);
    var prev = '/';
    for (var i = 0; i < n; i++) {
      bonus[i] = _charBonus(prev, text[i]);
      prev = text[i];
    }
  }

  final String text;
  final String lowerText;
  late final Float64List bonus;

  double _charBonus(String prev, String cur) {
    switch (prev) {
      case '/':
      case r'\':
        return 0.9;
      case '-':
      case '_':
      case ' ':
      case ':':
        return 0.8;
      case '.':
        return 0.6;
    }
    if (prev.isNotEmpty &&
        (RegExp(r'[a-z0-9]').hasMatch(prev) && RegExp(r'[A-Z]').hasMatch(cur))) {
      return 0.7;
    }
    return 0;
  }
}

const double _scoreMin = double.negativeInfinity;
const double _scoreMax = double.infinity;
const double _gapLeading = -0.005;
const double _gapTrailing = -0.005;
const double _gapInner = -0.01;
const double _matchConsecutive = 1.0;
const double _matchSlash = 0.9;
const double _matchWord = 0.8;
const double _matchCapital = 0.7;
const double _matchDot = 0.6;
const double _boostPrimary = 0.4;
const double _typoPenalty = -1.0;

class FuzzyOptions {
  const FuzzyOptions({
    this.smartcase = true,
    this.boostFrom,
    this.maxTypos = 0,
    this.ignoreTail = false,
  });

  final bool smartcase;
  final int? boostFrom;
  final int maxTypos;
  final bool ignoreTail;
}

/// Scores [text] against [query], returning null when the query cannot be
/// matched (even allowing skipped query chars when [FuzzyOptions.maxTypos]).
FuzzyMatch? fuzzyMatch(String query, String text, [FuzzyOptions options = const FuzzyOptions()]) {
  if (query.isEmpty) return const FuzzyMatch(0, []);
  final caseSensitive = options.smartcase && RegExp(r'[A-Z]').hasMatch(query);
  final needle = caseSensitive ? query : query.toLowerCase();
  return fuzzyMatchPrepared(
      needle, FuzzyPrepared(text), caseSensitive, options);
}

/// Core matcher over a precomputed [FuzzyPrepared]. [needle] must already be
/// in the caller's chosen case.
FuzzyMatch? fuzzyMatchPrepared(
    String needle, FuzzyPrepared prepared, bool caseSensitive, [FuzzyOptions options = const FuzzyOptions()]) {
  if (needle.isEmpty) return const FuzzyMatch(0, []);
  final exact = _fzyMatch(needle, prepared, caseSensitive, options);
  if (exact != null) return exact;
  if (options.maxTypos <= 0) return null;
  return _approxMatch(needle, prepared, caseSensitive, options);
}

FuzzyMatch? _fzyMatch(
    String needle, FuzzyPrepared prepared, bool caseSensitive, FuzzyOptions options) {
  final haystack = caseSensitive ? prepared.text : prepared.lowerText;
  final m = needle.length, n = haystack.length;
  if (m > n) return null;

  // Cheap subsequence reject before touching the DP matrices.
  var j = 0;
  for (var i = 0; i < m; i++) {
    while (j < n && haystack.codeUnitAt(j) != needle.codeUnitAt(i)) {
      j++;
    }
    if (j == n) return null;
    j++;
  }
  if (m == n) {
    return FuzzyMatch(_scoreMax, [for (var i = 0; i < m; i++) i]);
  }

  final bonus = prepared.bonus;
  final boostFrom = options.boostFrom ?? 1 << 30;
  final ignoreTail = options.ignoreTail;
  final size = m * n;
  final D = Float64List(size);
  final M = Float64List(size);

  for (var i = 0; i < m; i++) {
    var prevScore = _scoreMin;
    final gap = i == m - 1 ? (ignoreTail ? 0 : _gapTrailing) : _gapInner;
    final iBase = i * n;
    final pBase = iBase - n;

    for (var k = 0; k < n; k++) {
      if (needle.codeUnitAt(i) == haystack.codeUnitAt(k)) {
        var score = _scoreMin;
        if (i == 0) {
          score = k * _gapLeading + bonus[k];
        } else if (k > 0) {
          final restart = M[pBase + k - 1] + bonus[k];
          final extend = D[pBase + k - 1] + _matchConsecutive;
          score = restart > extend ? restart : extend;
        }
        if (score != _scoreMin && k >= boostFrom) score += _boostPrimary;
        D[iBase + k] = score;
        prevScore = score > prevScore + gap ? score : prevScore + gap;
        M[iBase + k] = prevScore;
      } else {
        D[iBase + k] = _scoreMin;
        prevScore = prevScore + gap;
        M[iBase + k] = prevScore;
      }
    }
  }

  // Backtrack to recover matched positions.
  final positions = List<int>.filled(m, 0);
  var matchRequired = false;
  var k = n - 1;
  for (var i = m - 1; i >= 0; i--) {
    final iBase = i * n;
    final pBase = iBase - n;
    for (; k >= 0; k--) {
      if (D[iBase + k] != _scoreMin &&
          (!matchRequired || D[iBase + k] == M[iBase + k])) {
        matchRequired = i > 0 &&
            k > 0 &&
            M[iBase + k] ==
                D[pBase + k - 1] + _matchConsecutive + (k >= boostFrom ? _boostPrimary : 0);
        positions[i] = k;
        k--;
        break;
      }
    }
  }

  return FuzzyMatch(M[(m - 1) * n + (n - 1)], positions);
}

FuzzyMatch? _approxMatch(
    String needle, FuzzyPrepared prepared, bool caseSensitive, FuzzyOptions options) {
  FuzzyMatch? best;
  for (var k = 0; k < needle.length; k++) {
    final reduced = needle.substring(0, k) + needle.substring(k + 1);
    if (reduced.isEmpty) continue;
    final match = options.maxTypos > 1
        ? (_fzyMatch(reduced, prepared, caseSensitive, options) ??
            _approxMatch(reduced, prepared, caseSensitive,
                FuzzyOptions(maxTypos: options.maxTypos - 1, ignoreTail: options.ignoreTail, boostFrom: options.boostFrom, smartcase: options.smartcase)))
        : _fzyMatch(reduced, prepared, caseSensitive, options);
    if (match != null && (best == null || match.score > best.score)) {
      best = match;
    }
  }
  if (best == null) return null;
  return FuzzyMatch(best.score + _typoPenalty, best.positions);
}
