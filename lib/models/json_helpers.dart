/// Lenient JSON scalar coercion shared by all models (PostgREST may send
/// numerics as int, double or string).
int? asInt(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
double? asDouble(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
Map<String, dynamic>? asMap(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
List<dynamic>? asList(Object? v) => v is List ? List<dynamic>.from(v) : null;
List<String>? asStringList(Object? v) => v is List ? v.map((e) => e.toString()).toList() : null;
