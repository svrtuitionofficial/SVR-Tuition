import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';

import '../core/disk_cache.dart';
import '../core/retry.dart';
import '../core/storage.dart';
import '../lib/device_tier.dart';

class _Entry {
  final int at;
  final Object? value;
  const _Entry(this.at, this.value);
  Map<String, dynamic> toJson() => {'at': at, 'value': value};
}

// Process-lifetime layer over DiskCache: revisiting a screen paints synchronously, no disk read, no spinner.
// Bounded LRU (LinkedHashMap keeps insertion order): admin payloads are tens of MB; a 2 GB phone cannot hold every screen ever visited.
final _mem = <String, _Entry>{};
final int _memMax = {DeviceTier.high: 120, DeviceTier.mid: 60, DeviceTier.low: 25}[deviceTier]!;

void _memSet(String key, _Entry entry) {
  _mem.remove(key);
  _mem[key] = entry;
  if (_mem.length > _memMax) _mem.remove(_mem.keys.first);
}

/// Sign-out: the next account must not paint the previous account's screens.
int _session = 0;

void clearMemoryCache() {
  _session++;
  _mem.clear();
  _inflight.clear();
}

/// Warms the in-memory LRU cache from DiskCache in the background.
/// Calling this on parent screens (e.g. Dashboard) ensures that when the user
/// navigates to a child screen (e.g. Payments), the screen paints instantly
/// on frame 1 from memory with zero disk read and zero skeleton flash.
Future<void> warmMemoryCache(String cacheKey) async {
  final session = _session;
  final mk = _memKey(cacheKey);
  if (_mem.containsKey(mk)) return;
  try {
    final raw = await DiskCache.get(mk);
    if (session == _session && !_mem.containsKey(mk) && raw is Map) {
      final entry = _Entry((raw['at'] as num?)?.toInt() ?? 0, raw['value']);
      _memSet(mk, entry);
    }
  } catch (_) {}
}

// One network call per cacheKey at a time: five parent tabs mounting `useLinkedStudents` share one request
// instead of five; a resume storm across live tabs collapses the same way.
final _inflight = <String, Future<Object?>>{};

/// Runs [fetch] unless a fetch for [key] is already in flight, in which case its future is shared.
Future<T> sharedInflight<T>(String key, Future<T> Function() fetch) {
  // Block body on purpose: `() => _inflight.remove(key)` would hand whenComplete the very future being
  // completed (Map.remove returns it), and whenComplete waits on a returned future — a self-deadlock.
  final session = _session;
  return (_inflight[key] ??= fetch().whenComplete(() {
    if (session == _session) _inflight.remove(key);
  })).then((v) => v as T);
}

// A refocus/resume within this window paints the cached data and skips the round trip.
const _freshFor = 30 * 1000;

String _memKey(String k) => '${StorageKeys.cachePrefix}$k';

/// Returned by [useAsyncData]. Mirrors the RN hook 1:1.
class AsyncData<T> {
  final T? data;
  final bool loading;
  final bool refreshing;
  final Object? error;
  /// true when data came from the offline cache because the network fetch failed.
  final bool fromCache;
  /// true only when a live network fetch failed and fell back to the cached copy.
  final bool staleFallback;
  final Future<void> Function() refetch;
  final Future<void> Function() refresh;
  /// Optimistic edits write through to the cache so leaving and returning does not flash the pre-edit data.
  final void Function(T? Function(T? prev)) setData;

  const AsyncData({
    required this.data,
    required this.loading,
    required this.refreshing,
    required this.error,
    required this.fromCache,
    this.staleFallback = false,
    required this.refetch,
    required this.refresh,
    required this.setData,
  });

  bool get hasData => data != null;
}

/// Replaces useDataCache + server-component fetching.
/// Stale-while-revalidate: cached data shown immediately, fetch runs in background.
///
/// [cacheKey]: persist last good result under this key (offline read-cache). Cached values must be JSON
/// encodable — pass [decode] to turn the raw JSON back into [T] (identity when T is already JSON-like).
/// [keys]: re-run fetcher when any changes (React `deps`).
/// [enabled]: skip fetching while false.
/// [refetchOnFocus]: silently re-run when the app returns to the foreground (default true).
AsyncData<T> useAsyncData<T>(
  Future<T> Function() fetcher, {
  String? cacheKey,
  List<Object?> keys = const [],
  bool enabled = true,
  bool refetchOnFocus = true,
  T Function(Object? json)? decode,
  Object? Function(T value)? encode,
}) {
  final initial = cacheKey != null ? _mem[_memKey(cacheKey)] : null;
  T? dec(Object? v) {
    if (v == null) return null;
    try {
      return decode != null ? decode(v) : v as T;
    } catch (_) {
      return null;
    }
  }

  // Decode the cached copy once: useState ignores its argument after the first build, and fromJson on a
  // large cached payload every rebuild (keystroke, presence tick) was pure UI-thread waste.
  final data = useState<T?>(useMemoized(() => initial != null ? dec(initial.value) : null));
  final loading = useState<bool>(enabled && initial == null);
  final refreshing = useState<bool>(false);
  final error = useState<Object?>(null);
  final fromCache = useState<bool>(initial != null);
  final staleFallback = useState<bool>(false);
  final ctx = useContext();
  final session = _session;
  bool mounted() => ctx.mounted && session == _session;
  final fetcherRef = useRef(fetcher);
  fetcherRef.value = fetcher;
  final hydrated = useRef<bool>(initial != null);
  final runId = useRef<int>(0);
  final cacheKeyRef = useRef(cacheKey);
  cacheKeyRef.value = cacheKey;

  void persist(String key, T value) {
    final entry = _Entry(DateTime.now().millisecondsSinceEpoch, encode != null ? encode(value) : value);
    _memSet(_memKey(key), entry);
    DiskCache.set(_memKey(key), entry.toJson());
  }

  Future<T> fetchShared() => cacheKey == null ? fetcherRef.value() : sharedInflight(cacheKey, fetcherRef.value);

  final run = useCallback((bool isRefresh) async {
    if (!enabled || !mounted()) return;
    final id = ++runId.value;
    if (isRefresh) {
      refreshing.value = true;
    } else if (!hydrated.value) {
      loading.value = true;
    }
    try {
      final result = await fetchShared();
      if (!mounted() || id != runId.value) return;
      data.value = result;
      error.value = null;
      fromCache.value = false;
      staleFallback.value = false;
      hydrated.value = true;
      if (cacheKey != null) persist(cacheKey, result);
    } catch (e) {
      if (!mounted() || id != runId.value) return;
      if (cacheKey != null && isNetworkError(e)) {
        var cached = _mem[_memKey(cacheKey)];
        if (cached == null) {
          final raw = await DiskCache.get(_memKey(cacheKey));
          if (!mounted() || id != runId.value) return;
          if (raw is Map) cached = _Entry((raw['at'] as num?)?.toInt() ?? 0, raw['value']);
        }
        if (cached != null) {
          final v = dec(cached.value);
          if (v != null) {
            data.value = v;
            fromCache.value = true;
            staleFallback.value = true;
            hydrated.value = true;
            error.value = null;
            return;
          }
        }
      }
      error.value = e;
    } finally {
      if (mounted() && id == runId.value) {
        loading.value = false;
        refreshing.value = false;
      }
    }
  }, [session, enabled, cacheKey, ...keys]);

  // Initial: hydrate from memory (sync) or disk (async) for an instant paint, then fetch.
  useEffect(() {
    final hydration = ++runId.value;
    final hit = cacheKey != null ? _mem[_memKey(cacheKey)] : null;
    // deps/cacheKey changed after a previous load: show the new key's cached data, or nothing, never the old key's.
    if (hydrated.value || hit != null) {
      hydrated.value = hit != null;
      data.value = hit != null ? dec(hit.value) : null;
      error.value = null;
      fromCache.value = hit != null;
      staleFallback.value = false;
      if (hit != null) loading.value = false;
    }
    () async {
      if (cacheKey != null && hit == null) {
        final raw = await DiskCache.get(_memKey(cacheKey));
        if (raw is Map && hydration == runId.value && mounted()) {
          final entry = _Entry((raw['at'] as num?)?.toInt() ?? 0, raw['value']);
          final v = dec(entry.value);
          if (v != null) {
            _memSet(_memKey(cacheKey), entry);
            data.value = v;
            fromCache.value = true;
            loading.value = false;
            hydrated.value = true;
          }
        }
      }
      if (hydration == runId.value && mounted()) run(false);
    }();
    return () { runId.value++; };
  }, [run, cacheKey]);

  // Skip the round trip when the cached copy is seconds old (tab A → B → A, or a notification-shade dismiss
  // that Android reports as a resume). A submission on a child screen still refetches: its own write updates
  // the cache's `at`, and the parent's entry is older than the window by the time the user is back.
  bool fresh() {
    final e = cacheKey == null ? null : _mem[_memKey(cacheKey)];
    return e != null && DateTime.now().millisecondsSinceEpoch - e.at < _freshFor;
  }

  // Tab bodies stay mounted in the shell's IndexedStack, so without this every hook on every visited tab
  // refetched on each foreground (≈28 requests per resume for a student), not just the visible one.
  final ownPath = useRef<String?>(null);
  useEffect(() {
    try {
      ownPath.value = GoRouter.of(ctx).routerDelegate.currentConfiguration.uri.path;
    } catch (_) {}
    return null;
  }, const []);

  bool visible() {
    final path = ownPath.value;
    if (path == null) return true;
    try {
      return GoRouter.of(ctx).routerDelegate.currentConfiguration.uri.path == path;
    } catch (_) {
      return true;
    }
  }

  // Focus revalidation: when the app returns to the foreground, silently refetch (RN useFocusEffect + refetchOnFocus).
  useOnAppResume(() {
    if (refetchOnFocus && hydrated.value && visible() && !fresh()) run(false);
  });
  // RN useFocusEffect: also refetch when this screen becomes the visible route again (tab switch back,
  // or a pushed screen popping) so a submission made on a child screen shows up on return.
  useRouteRefocus(() {
    if (refetchOnFocus && hydrated.value && !fresh()) run(false);
  });

  final setData = useCallback((T? Function(T? prev) next) {
    if (!mounted()) return;
    final value = next(data.value);
    // Patchers return the same instance when nothing changed: skip the rebuild and the disk write.
    if (identical(value, data.value)) return;
    data.value = value;
    final key = cacheKeyRef.value;
    if (key != null && value != null) persist(key, value);
  }, [session]);

  return AsyncData<T>(
    data: data.value,
    loading: loading.value,
    refreshing: refreshing.value,
    error: error.value,
    fromCache: fromCache.value,
    staleFallback: staleFallback.value,
    refetch: () => run(false),
    refresh: () => run(true),
    setData: setData,
  );
}

/// Runs [cb] every time the app comes back to the foreground.
void useOnAppResume(VoidCallback cb) {
  final cbRef = useRef(cb);
  cbRef.value = cb;
  useEffect(() {
    final observer = _ResumeObserver(() => cbRef.value());
    WidgetsBinding.instance.addObserver(observer);
    return () => WidgetsBinding.instance.removeObserver(observer);
  }, const []);
}

class _ResumeObserver extends WidgetsBindingObserver {
  final VoidCallback onResume;
  _ResumeObserver(this.onResume);
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }

  // Android trim-memory: drop the screen LRU and decoded images rather than be killed. Disk copies remain,
  // so the next paint of each screen hydrates from file instead of showing a spinner.
  @override
  void didHaveMemoryPressure() {
    _mem.clear();
    PaintingBinding.instance.imageCache.clear();
  }
}

/// Refetch when this screen becomes the visible location again: a pushed screen popped back to it, or the
/// user switched back to its tab. Works with go_router shell branches (where `ModalRoute` of a tab body is the
/// branch's own route, so a plain `RouteObserver` never fires) by watching the router's current location.
void useRouteRefocus(VoidCallback onFocus) {
  final context = useContext();
  final cbRef = useRef(onFocus);
  cbRef.value = onFocus;
  useEffect(() {
    GoRouter router;
    String own;
    try {
      router = GoRouter.of(context);
      own = router.routerDelegate.currentConfiguration.uri.path;
    } catch (_) {
      return null; // not under a GoRouter (tests / previews)
    }
    var away = false;
    void listener() {
      final loc = router.routerDelegate.currentConfiguration.uri.path;
      if (loc != own) {
        away = true;
      } else if (away) {
        away = false;
        if (context.mounted) cbRef.value();
      }
    }

    router.routerDelegate.addListener(listener);
    return () => router.routerDelegate.removeListener(listener);
  }, const []);
}

/// Kept for `GoRouter.observers`; per-screen refocus is handled by [useRouteRefocus] above.
final routeObserver = RouteObserver<ModalRoute<void>>();

