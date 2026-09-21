/// Only absolute http(s) URLs may reach a WebView / the in-app browser. Anything else (null, empty, malformed,
/// relative, file:, content:, intent:, javascript:, data:) returns null so callers fail gracefully.
String? safeWebUrl(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  final u = Uri.tryParse(value.trim());
  if (u == null || (u.scheme != 'https' && u.scheme != 'http') || u.host.isEmpty) return null;
  // WHATWG URL serialises an empty path as "/" (http://example.com → http://example.com/).
  return (u.path.isEmpty ? u.replace(path: '/') : u).toString();
}
