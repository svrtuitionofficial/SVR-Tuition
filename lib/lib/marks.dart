final _floatPrefix = RegExp(r'^\s*[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?');
final _intPrefix = RegExp(r'^\s*[+-]?\d+');

/// JS `parseFloat`: leading numeric prefix, else NaN (null).
double? _parseFloat(String s) {
  final m = _floatPrefix.firstMatch(s);
  return m == null ? null : double.tryParse(m[0]!.trim());
}

/// JS `parseInt(s, 10)`: leading integer prefix, else NaN (null).
int? _parseInt(String s) {
  final m = _intPrefix.firstMatch(s);
  return m == null ? null : int.tryParse(m[0]!.trim());
}

/// Parses a score input string which can be a plain number or a fraction.
/// If a fraction is provided (e.g., "46/60"), it calculates the percentage out of 100.
///
/// Returns the calculated numeric score (percentage) or null if invalid.
int? parseScoreExpression(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) return null;

  // Handle fraction like 46/60
  if (trimmed.contains('/')) {
    final parts = trimmed.split('/');
    if (parts.length == 2) {
      final num = _parseFloat(parts[0]);
      final den = _parseFloat(parts[1]);
      if (num != null && den != null && den != 0) {
        return ((num / den) * 100).round();
      }
    }
    return null;
  }

  // Handle normal number
  return _parseInt(trimmed);
}
