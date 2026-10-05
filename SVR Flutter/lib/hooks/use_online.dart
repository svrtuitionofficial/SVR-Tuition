import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

bool _isOnline(List<ConnectivityResult> r) => r.isNotEmpty && !r.every((x) => x == ConnectivityResult.none);

/// window.online/offline replacement (Riverpod stream so the OfflineBanner and hooks share one subscription).
final onlineProvider = StreamProvider<bool>((ref) async* {
  yield _isOnline(await Connectivity().checkConnectivity());
  yield* Connectivity().onConnectivityChanged.map(_isOnline);
});

bool useOnline() {
  final online = useState(true);
  useEffect(() {
    Connectivity().checkConnectivity().then((r) => online.value = _isOnline(r));
    final sub = Connectivity().onConnectivityChanged.listen((r) => online.value = _isOnline(r));
    return sub.cancel;
  }, const []);
  return online.value;
}

Future<bool> isOnlineNow() async => _isOnline(await Connectivity().checkConnectivity());
