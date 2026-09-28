import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

bool _isOnline(List<ConnectivityResult> r) => r.isNotEmpty && !r.every((x) => x == ConnectivityResult.none);

/// Connectivity as the UI should see it. A drop is reported only once it has lasted [offlineAfter]: a lift, a
/// tunnel or a Wi-Fi to mobile handover flaps for a second or two, and each flap used to flash the offline
/// banner, toast "Back online" and replay the queue. A recovery is reported at once, repeats are dropped, and
/// the first value passes straight through so a launch in airplane mode shows the banner immediately.
Stream<bool> settleConnectivity(Stream<bool> raw, {Duration offlineAfter = const Duration(seconds: 2)}) {
  late final StreamController<bool> out;
  StreamSubscription<bool>? sub;
  Timer? pending;
  bool? last;
  void emit(bool online) {
    if (online == last) return;
    last = online;
    out.add(online);
  }

  out = StreamController<bool>(
    onListen: () {
      sub = raw.listen(
        (online) {
          pending?.cancel();
          if (online || last == null) {
            emit(online);
          } else {
            pending = Timer(offlineAfter, () => emit(false));
          }
        },
        onError: out.addError,
        onDone: () {
          pending?.cancel();
          out.close();
        },
      );
    },
    onCancel: () {
      pending?.cancel();
      return sub?.cancel();
    },
  );
  return out.stream;
}

Stream<bool> _connectivity() async* {
  yield _isOnline(await Connectivity().checkConnectivity());
  yield* Connectivity().onConnectivityChanged.map(_isOnline);
}

/// window.online/offline replacement (Riverpod stream so the OfflineBanner and hooks share one subscription).
/// Settled: see [settleConnectivity].
final onlineProvider = StreamProvider<bool>((ref) => settleConnectivity(_connectivity()));

bool useOnline() {
  final online = useState(true);
  useEffect(() {
    final sub = settleConnectivity(_connectivity()).listen((v) => online.value = v, onError: (_) {});
    return sub.cancel;
  }, const []);
  return online.value;
}

Future<bool> isOnlineNow() async => _isOnline(await Connectivity().checkConnectivity());
