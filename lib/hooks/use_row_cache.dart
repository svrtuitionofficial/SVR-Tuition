import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

/// Hands back the *same* widget instance for a row whose inputs did not change, so Flutter skips that
/// subtree entirely (`updateChild` short-circuits on an identical widget). A 40-row roster in a plain
/// Column then rebuilds only the toggled row. Callbacks baked into a cached row must read live state
/// through stable notifiers (`useState` objects), never through values captured at build time.
Widget Function(Object key, List<Object?> deps, Widget Function() build) useRowCache() {
  final cache = useRef(<Object, (List<Object?>, Widget)>{});
  final seen = <Object>{};
  // Drop rows that left the list this build (filter / window change) so the cache cannot grow unbounded.
  useEffect(() {
    cache.value.removeWhere((k, _) => !seen.contains(k));
    return null;
  });
  return (key, deps, build) {
    seen.add(key);
    final hit = cache.value[key];
    if (hit != null && _same(hit.$1, deps)) return hit.$2;
    final w = build();
    cache.value[key] = (deps, w);
    return w;
  };
}

bool _same(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
