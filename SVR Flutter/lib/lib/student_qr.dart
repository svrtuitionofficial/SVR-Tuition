/// Parses SVR Tuition student ID card QR payloads (`svr:student:<uuid>`) and
/// short printed student codes (`SVR-<8hex>`).
///
/// Mirrors `studentQrPayload` and `studentCode` in `screens/engagement/rewards_data.dart`.
final _uuidRe = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
final _qrPrefixRe = RegExp(r'^svr:student:([0-9a-fA-F-]+)$', caseSensitive: false);
final _codeRe = RegExp(r'^SVR-([0-9a-fA-F]{8})$', caseSensitive: false);

/// Returns a normalized student UUID or 8-char uppercase hex prefix when [raw]
/// looks like an SVR student ID payload; otherwise `null`.
({String? studentId, String? codePrefix})? parseStudentQrOrCode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final qrMatch = _qrPrefixRe.firstMatch(trimmed);
  if (qrMatch != null) {
    final id = qrMatch.group(1)!.toLowerCase();
    return _uuidRe.hasMatch(id) ? (studentId: id, codePrefix: null) : null;
  }

  if (_uuidRe.hasMatch(trimmed)) {
    return (studentId: trimmed.toLowerCase(), codePrefix: null);
  }

  final codeMatch = _codeRe.firstMatch(trimmed);
  if (codeMatch != null) {
    return (studentId: null, codePrefix: codeMatch.group(1)!.toUpperCase());
  }

  return null;
}

/// Finds the matching student ID from [studentIds] for a scanned QR payload or printed code.
/// Returns `null` when nothing matches or when a short code is ambiguous.
String? matchStudentIdFromScan(String raw, Iterable<String> studentIds) {
  final parsed = parseStudentQrOrCode(raw);
  if (parsed == null) return null;

  if (parsed.studentId != null) {
    for (final id in studentIds) {
      if (id.toLowerCase() == parsed.studentId) return id;
    }
    return null;
  }

  final prefix = parsed.codePrefix!;
  String? found;
  for (final id in studentIds) {
    final hex = id.replaceAll('-', '').toUpperCase();
    if (hex.startsWith(prefix)) {
      if (found != null && found != id) return null; // Ambiguous short code.
      found = id;
    }
  }
  return found;
}
