import 'package:flutter_hooks/flutter_hooks.dart';

/// Double-submit guard for an async action (save, pay, send, approve). While one run is in flight every further
/// call returns null at once, so a double tap, or a tap repeated because a 2G request looks stuck, never starts
/// a second request. The flag flips synchronously: two taps delivered in the same frame are covered too, which
/// a `saving` state checked after a rebuild is not.
class SubmitGuard {
  bool _busy = false;
  bool get busy => _busy;

  /// Runs [action] unless one is already running. Errors pass through; the guard is released either way.
  Future<T?> run<T>(Future<T> Function() action) async {
    if (_busy) return null;
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }
}

/// Returned by [useSubmitGuard].
class SubmitGuardHandle {
  /// true while an action runs: pass to `AppButton(loading:)`.
  final bool busy;
  final Future<T?> Function<T>(Future<T> Function() action) run;
  const SubmitGuardHandle(this.busy, this.run);
}

/// ```dart
/// final submit = useSubmitGuard();
/// AppButton(title: 'Save', loading: submit.busy, onPressed: () => submit.run(() => api('/api/x', body: form)));
/// ```
/// For a button that owns nothing else, `AppButton(onPressedAsync:)` does the same without the hook.
SubmitGuardHandle useSubmitGuard() {
  final guard = useMemoized(SubmitGuard.new);
  final busy = useState(false);
  final context = useContext();
  Future<T?> run<T>(Future<T> Function() action) => guard.run(() async {
        busy.value = true;
        try {
          return await action();
        } finally {
          if (context.mounted) busy.value = false;
        }
      });
  return SubmitGuardHandle(busy.value, run);
}
