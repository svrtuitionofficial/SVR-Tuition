import 'package:flutter/widgets.dart';

/// Remembers the current location across process death. Android reclaims a backgrounded app under memory
/// pressure (routinely on 2 GB phones); coming back through Recents used to restart at the dashboard. The
/// location lives in the OS restoration bundle, which only exists for a kill the system initiated: a normal
/// launch, or an app the user swiped away, still starts at the role root.
///
/// Its own [RootRestorationScope], placed beside the router rather than around it: enabling restoration on
/// `MaterialApp` would also replay go_router's whole match list, `extra` objects included, before the auth gate
/// has a session. Here the saved path goes through [onRestore] (the same door as a notification tap), which
/// waits for sign-in and validates the path against the role.
class RouteMemory extends StatelessWidget {
  /// Fires when the location may have changed (the router delegate).
  final Listenable changes;

  /// The location worth coming back to, or null (signed out, splash, auth screens).
  final String? Function() current;
  final void Function(String path) onRestore;
  const RouteMemory({super.key, required this.changes, required this.current, required this.onRestore});

  @override
  Widget build(BuildContext context) => RootRestorationScope(
        restorationId: 'svr-route-memory',
        child: _Memory(changes: changes, current: current, onRestore: onRestore),
      );
}

class _Memory extends StatefulWidget {
  final Listenable changes;
  final String? Function() current;
  final void Function(String path) onRestore;
  const _Memory({required this.changes, required this.current, required this.onRestore});

  @override
  State<_Memory> createState() => _MemoryState();
}

class _MemoryState extends State<_Memory> with RestorationMixin {
  final _path = RestorableStringN(null);

  @override
  String? get restorationId => 'route';

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_path, 'path');
    final saved = _path.value;
    if (!initialRestore || saved == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRestore(saved);
    });
  }

  void _remember() {
    final now = widget.current();
    if (now != _path.value) _path.value = now;
  }

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_remember);
  }

  @override
  void didUpdateWidget(_Memory old) {
    super.didUpdateWidget(old);
    if (old.changes == widget.changes) return;
    old.changes.removeListener(_remember);
    widget.changes.addListener(_remember);
  }

  @override
  void dispose() {
    widget.changes.removeListener(_remember);
    _path.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
