/// Native push (replaces Web Push / service worker in src/lib/push-notifications.ts).
/// Registers an Expo push token with the existing `/api/push/subscribe` route:
///   `endpoint = https://exp.host/--/api/v2/push/send#<token>`, `keys.p256dh = <token>`
/// The backend (src/lib/send-push.ts) delivers those rows through the Expo Push API. Expo relays to FCM /
/// APNs, so here the FCM (or APNs) device token is exchanged for an ExponentPushToken first.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import '../core/env.dart';
import '../core/storage.dart';
import 'monitoring.dart';

const expoPushEndpoint = 'https://exp.host/--/api/v2/push/send';
const _expoTokenExchange = 'https://exp.host/--/api/v2/push/getExpoPushToken';
String get _appId => Env.androidPackageName;
String get _easProjectId => Env.easProjectId;
const _kDeviceId = 'svr:device-id';

const _channel = AndroidNotificationChannel(
  'default',
  'SVR Tuition',
  importance: Importance.high,
  enableLights: true,
  ledColor: Color(0xFF4F46E5),
);

enum PushStatus { granted, denied, undetermined, unsupported }

final _fln = FlutterLocalNotificationsPlugin();
bool? _isDevice;
bool _firebaseReady = false;

/// Emulators / simulators cannot receive push (RN `Device.isDevice`).
Future<bool> _physicalDevice() async {
  if (_isDevice != null) return _isDevice!;
  try {
    if (Platform.isAndroid) {
      _isDevice = (await DeviceInfoPlugin().androidInfo).isPhysicalDevice;
    } else if (Platform.isIOS) {
      _isDevice = (await DeviceInfoPlugin().iosInfo).isPhysicalDevice;
    } else {
      _isDevice = false;
    }
  } catch (_) {
    _isDevice = true;
  }
  return _isDevice!;
}

Future<bool> _ensureFirebase() async {
  if (_firebaseReady) return true;
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    _firebaseReady = true;
  } catch (e, st) {
    // Android: missing google-services.json / iOS: missing GoogleService-Info.plist. Fail soft: app works without push.
    _firebaseReady = false;
    captureException(e, stack: st, context: {'where': 'push-firebase-init'});
  }
  return _firebaseReady;
}

Future<PushStatus> getPermissionStatus() async {
  if (Env.isPushSandboxed) return PushStatus.unsupported;
  if (!await _physicalDevice()) return PushStatus.unsupported;
  if (!await _ensureFirebase()) return PushStatus.unsupported;
  try {
    final s = await FirebaseMessaging.instance.getNotificationSettings();
    return switch (s.authorizationStatus) {
      AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushStatus.granted,
      AuthorizationStatus.denied || AuthorizationStatus.deniedPermanently => PushStatus.denied,
      AuthorizationStatus.notDetermined => PushStatus.undetermined,
    };
  } catch (_) {
    return PushStatus.undetermined;
  }
}

Future<void> _ensureAndroidChannel() async {
  if (!Platform.isAndroid) return;
  try {
    await _fln.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(
          AndroidNotificationChannel(
            _channel.id,
            _channel.name,
            importance: _channel.importance,
            vibrationPattern: Int64List.fromList([0, 250, 250, 250]),
            enableLights: true,
            ledColor: _channel.ledColor,
          ),
        );
  } catch (_) {}
}

Future<String> _deviceId() async {
  final existing = await Storage.getJSON<String?>(_kDeviceId, null);
  if (existing != null && existing.isNotEmpty) return existing;
  final id = const Uuid().v4();
  await Storage.setJSON(_kDeviceId, id);
  return id;
}

/// Native device token: FCM on Android, APNs on iOS (may take a moment to arrive after launch).
Future<({String type, String token})?> _nativeToken() async {
  final m = FirebaseMessaging.instance;
  if (Platform.isIOS) {
    for (var i = 0; i < 6; i++) {
      final t = await m.getAPNSToken();
      if (t != null && t.isNotEmpty) return (type: 'apns', token: t);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }
  final t = await m.getToken();
  if (t == null || t.isEmpty) return null;
  return (type: 'fcm', token: t);
}

/// Exchange the native token for an ExponentPushToken via Expo's push service.
Future<String?> _exchangeForExpoToken(String type, String deviceToken) async {
  if (Env.isPushSandboxed || _easProjectId.isEmpty) return null;
  final res = await http
      .post(
        Uri.parse(_expoTokenExchange),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'type': type,
          'deviceToken': deviceToken,
          'appId': _appId,
          'deviceId': await _deviceId(),
          'projectId': _easProjectId,
          'development': false,
        }),
      )
      .timeout(const Duration(seconds: 20));
  if (res.statusCode < 200 || res.statusCode >= 300) return null;
  final j = jsonDecode(utf8.decode(res.bodyBytes));
  final data = j is Map ? j['data'] : null;
  final token = data is Map ? data['expoPushToken'] : null;
  if (token is String && token.isNotEmpty) return token;
  return null;
}

/// Ask permission + fetch the Expo push token. Returns null when unavailable or sandboxed in staging.
Future<String?> subscribeToPush() async {
  if (Env.isPushSandboxed) return null;
  if (!await _physicalDevice()) return null;
  if (!await _ensureFirebase()) return null;
  await _ensureAndroidChannel();
  try {
    var status = (await FirebaseMessaging.instance.getNotificationSettings()).authorizationStatus;
    if (status != AuthorizationStatus.authorized && status != AuthorizationStatus.provisional) {
      status = (await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true)).authorizationStatus;
    }
    if (status != AuthorizationStatus.authorized && status != AuthorizationStatus.provisional) return null;
    final native = await _nativeToken();
    if (native == null) return null;
    return await _exchangeForExpoToken(native.type, native.token);
  } catch (_) {
    // Missing FCM credentials / no network: fail soft, app works without push.
    return null;
  }
}

Future<bool> saveSubscriptionToServer(String token) async {
  try {
    await api<Object?>('/api/push/subscribe', body: {
      'subscription': {
        'endpoint': '$expoPushEndpoint#$token',
        'keys': {'p256dh': token, 'auth': 'expo'},
        'expirationTime': null,
      },
      'enabled': true,
    });
    await Storage.setJSON(StorageKeys.pushToken, token);
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> disablePushOnServer() async {
  try {
    final token = await Storage.getJSON<String?>(StorageKeys.pushToken, null);
    // A missing local token must never disable the user's other devices.
    if (token == null || token.isEmpty) return true;
    await api<Object?>('/api/push/subscribe', timeout: const Duration(seconds: 5), body: {
      'enabled': false,
      'subscription': {'endpoint': '$expoPushEndpoint#$token'},
    });
    await Storage.remove(StorageKeys.pushToken);
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool?> getServerPushStatus() async {
  try {
    final r = await api<Map<String, dynamic>?>('/api/push/subscribe');
    return r?['enabled'] == true;
  } catch (_) {
    return null;
  }
}

/// Silent sync used after login when permission is already granted.
Future<bool> syncPushRegistration() async {
  final status = await getPermissionStatus();
  if (status != PushStatus.granted) return false;
  final token = await subscribeToPush();
  return token != null ? saveSubscriptionToServer(token) : false;
}

// ---------------------------------------------------------------------------------------------
// Receiving + tap handling
// ---------------------------------------------------------------------------------------------

final _opened = StreamController<String>.broadcast(onListen: _flushPending);
final _pending = <String>[];
String? _lastHandledId;

/// Web paths from tapped notifications (`data.url`), for the router to consume. Events that arrive before
/// the first listener (cold start) are buffered.
Stream<String> get pushOpenedUrls => _opened.stream;

void _flushPending() {
  for (final u in _pending) {
    _opened.add(u);
  }
  _pending.clear();
}

void _emitOpened(String? url, {String? id}) {
  if (url == null || url.isEmpty) return;
  if (id != null && _lastHandledId == id) return;
  if (id != null) _lastHandledId = id;
  if (_opened.hasListener) {
    _opened.add(url);
  } else {
    if (_pending.length >= 20) _pending.removeAt(0);
    _pending.add(url);
  }
}

/// Expo relays `data` either as top-level keys or as a JSON string under `body`.
String? _urlOf(RemoteMessage m) {
  final d = m.data;
  final direct = d['url'];
  if (direct is String && direct.isNotEmpty) return direct;
  final body = d['body'];
  if (body is String) {
    try {
      final j = jsonDecode(body);
      final u = j is Map ? j['url'] : null;
      if (u is String && u.isNotEmpty) return u;
    } catch (_) {}
  }
  return null;
}

String? _titleOf(RemoteMessage m) => m.notification?.title ?? m.data['title']?.toString();
String? _bodyOf(RemoteMessage m) => m.notification?.body ?? m.data['message']?.toString();

Future<void> _showLocal(RemoteMessage m) async {
  final title = _titleOf(m);
  final body = _bodyOf(m);
  if (title == null && body == null) return;
  await _fln.show(
    id: m.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(_channel.id, _channel.name, importance: Importance.high, priority: Priority.high, vibrationPattern: Int64List.fromList([0, 250, 250, 250]), ledColor: _channel.ledColor, ledOnMs: 1000, ledOffMs: 500),
      iOS: const DarwinNotificationDetails(),
    ),
    payload: _urlOf(m),
  );
}

Future<void> _initLocalNotifications() async {
  await _fln.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
    ),
    onDidReceiveNotificationResponse: (r) => _emitOpened(r.payload, id: 'local:${r.id}'),
  );
}

/// Data-only messages (Expo → FCM) carry no `notification` block, so Android shows nothing unless we do.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    if (message.notification != null || !Platform.isAndroid) return;
    await _initLocalNotifications();
    await _ensureAndroidChannel();
    await _showLocal(message);
  } catch (_) {}
}

/// Call once at app start. Never requests permission (PushPrompt does that lazily via [subscribeToPush]).
Future<void> initPush({void Function(String url)? onOpened}) async {
  if (onOpened != null) _opened.stream.listen(onOpened);
  if (Env.isPushSandboxed) {
    debugPrint('[STAGING SANDBOX] Push registration disabled in staging sandbox');
    return;
  }
  if (!await _ensureFirebase()) return;
  try {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _initLocalNotifications();
    await _ensureAndroidChannel();
    final m = FirebaseMessaging.instance;
    // iOS shows FCM notifications in the foreground natively; Android needs a local notification.
    await m.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
    FirebaseMessaging.onMessage.listen((msg) {
      if (Platform.isAndroid || msg.notification == null) _showLocal(msg).catchError((_) {});
    });
    FirebaseMessaging.onMessageOpenedApp.listen((msg) => _emitOpened(_urlOf(msg), id: msg.messageId));
    final initial = await m.getInitialMessage();
    if (initial != null) _emitOpened(_urlOf(initial), id: initial.messageId);
    final launch = await _fln.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) _emitOpened(launch!.notificationResponse?.payload, id: 'local:${launch.notificationResponse?.id}');
    // Token rotated: re-register only if this device was subscribed before.
    m.onTokenRefresh.listen((_) async {
      try {
        final saved = await Storage.getJSON<String?>(StorageKeys.pushToken, null);
        if (saved != null) await syncPushRegistration();
      } catch (e, st) {
        captureException(e, stack: st, context: {'where': 'push-token-refresh'});
      }
    });
  } catch (e, st) {
    // Never let push setup take the app down at startup.
    captureException(e, stack: st, context: {'where': 'push-init'});
  }
}
