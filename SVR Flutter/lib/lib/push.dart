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
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import '../core/api.dart';
import '../core/storage.dart';
import '../firebase_options.dart';
import 'monitoring.dart';
import 'notification_prefs.dart';

const expoPushEndpoint = 'https://exp.host/--/api/v2/push/send';
const _expoTokenExchange = 'https://exp.host/--/api/v2/push/getExpoPushToken';
const _appId = 'com.svrtuition.app';
const _easProjectId = 'cea35bea-f41e-488f-8bb4-07434bb6c21f';
const _kDeviceId = 'svr:device-id';

const _channel = AndroidNotificationChannel(
  'default',
  'SVR Tuition',
  importance: Importance.high,
  enableLights: true,
  ledColor: Color(0xFF4F46E5),
);

/// Android channels per category (users can tune each one in system settings). `default` stays: the backend
/// sends `channelId: 'default'` in FCM metadata, and critical/security alerts keep using it.
const _categoryChannels = [
  AndroidNotificationChannel('chat', 'Chat messages', description: 'Messages from tutors, students and parents.', importance: Importance.high),
  AndroidNotificationChannel('attendance', 'Attendance alerts', description: 'Absent and late-arrival alerts.', importance: Importance.high),
  AndroidNotificationChannel('academic', 'Classes & academics', description: 'Homework, tests, quizzes, marks and reports.', importance: Importance.high),
  AndroidNotificationChannel('fees', 'Fees & payments', description: 'Fee reminders, payment confirmations and receipts.', importance: Importance.defaultImportance),
  AndroidNotificationChannel('announcements', 'Announcements', description: 'Centre news, holidays and everything else.', importance: Importance.defaultImportance),
];

final _attendance = RegExp(r'attendance|\blate\b|\blate[_-]|absent');

/// Channel id for a push: attendance first (its own high-importance channel), then the same categories the
/// server mutes by (notification_prefs.dart); critical/security → `default`.
String pushChannelFor({String? type, String? link, String? priority}) {
  // Underscore types (`fee_reminder`) would defeat the word boundaries; this only picks a channel, muting is
  // still decided by the server's own rule.
  final t = (type ?? '').toLowerCase().replaceAll('_', '-');
  final l = (link ?? '').toLowerCase();
  final category = categoryFor(type: t, link: link, priority: priority);
  if (category == null) return _channel.id;
  if (_attendance.hasMatch(t) || l.contains('/attendance')) return 'attendance';
  return category.name;
}

AndroidNotificationChannel _channelById(String id) => _categoryChannels.firstWhere((c) => c.id == id, orElse: () => _channel);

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
    if (Firebase.apps.isEmpty) {
      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        );
      } catch (_) {
        await Firebase.initializeApp();
      }
    }
    _firebaseReady = true;
  } catch (e, st) {
    // Android: missing google-services.json / iOS: missing GoogleService-Info.plist. Fail soft: app works without push.
    _firebaseReady = false;
    captureException(e, stack: st, context: {'where': 'push-firebase-init'});
  }
  return _firebaseReady;
}

Future<PushStatus> getPermissionStatus() async {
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

bool _channelsReady = false;

Future<void> _ensureAndroidChannel() async {
  if (!Platform.isAndroid || _channelsReady) return;
  try {
    final android = _fln.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    for (final ch in [_channel, ..._categoryChannels]) {
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          ch.id,
          ch.name,
          description: ch.description,
          importance: ch.importance,
          vibrationPattern: ch.importance == Importance.high ? Int64List.fromList([0, 250, 250, 250]) : null,
          enableVibration: ch.importance == Importance.high,
          enableLights: true,
          ledColor: _channel.ledColor,
        ),
      );
    }
    _channelsReady = true;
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

/// Ask permission + fetch the Expo push token. Returns null when unavailable.
Future<String?> subscribeToPush() async {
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
    await api<Object?>('/api/push/subscribe', body: {
      'enabled': false,
      if (token != null) 'subscription': {'endpoint': '$expoPushEndpoint#$token'},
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
String? _dataField(RemoteMessage m, String key) {
  final d = m.data;
  final direct = d[key];
  if (direct is String && direct.isNotEmpty) return direct;
  final body = d['body'];
  if (body is String) {
    try {
      final j = jsonDecode(body);
      final v = j is Map ? j[key] : null;
      if (v is String && v.isNotEmpty) return v;
    } catch (_) {}
  }
  return null;
}

String? _urlOf(RemoteMessage m) => _dataField(m, 'url');

/// Same rule as the server (src/lib/send-push.ts): no foreground banner for a muted category or during quiet hours.
bool _allowedByPrefs(RemoteMessage m) => shouldNotify(
      NotificationPrefs.loadLocal(),
      type: _dataField(m, 'type') ?? _dataField(m, 'tag'),
      link: _urlOf(m),
      priority: _dataField(m, 'priority'),
    );

/// A push that arrived while the app was in the foreground.
typedef ForegroundPush = ({String? title, String? body, String? url, String channel});

// iOS presents FCM alerts in the foreground natively; while the in-app banner listens that would be a duplicate.
void _presentNatively(bool alert) {
  if (!_firebaseReady || !Platform.isIOS) return;
  FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert: alert, badge: true, sound: alert).catchError((_) {});
}

final _foreground = StreamController<ForegroundPush>.broadcast(onListen: () => _presentNatively(false), onCancel: () => _presentNatively(true));

/// Pushes received while the app is open. While anything listens (the in-app banner), no system notification is
/// posted for them; with no listener they fall back to a normal system notification.
Stream<ForegroundPush> get foregroundPushes => _foreground.stream;

String? _titleOf(RemoteMessage m) => m.notification?.title ?? m.data['title']?.toString();
String? _bodyOf(RemoteMessage m) => m.notification?.body ?? m.data['message']?.toString();

/// Posted notifications per channel (this process only): drives the group summary line.
final _posted = <String, List<String>>{};

Future<void> _showLocal(RemoteMessage m) async {
  final title = _titleOf(m);
  final body = _bodyOf(m);
  if (title == null && body == null) return;
  final ch = _channelById(pushChannelFor(type: _dataField(m, 'type') ?? _dataField(m, 'tag'), link: _urlOf(m), priority: _dataField(m, 'priority')));
  final high = ch.importance == Importance.high;
  // One bundle per channel: a burst (a class marked absent, a chat flurry) collapses under one summary.
  final group = 'svr.${ch.id}';
  final android = AndroidNotificationDetails(
    ch.id,
    ch.name,
    channelDescription: ch.description,
    importance: ch.importance,
    priority: high ? Priority.high : Priority.defaultPriority,
    vibrationPattern: high ? Int64List.fromList([0, 250, 250, 250]) : null,
    ledColor: _channel.ledColor,
    ledOnMs: 1000,
    ledOffMs: 500,
    color: _channel.ledColor,
    groupKey: group,
    // Long bodies expand instead of being cut at one line.
    styleInformation: body != null && body.length > 40 ? BigTextStyleInformation(body, contentTitle: title) : null,
    category: ch.id == 'chat' ? AndroidNotificationCategory.message : null,
  );
  await _fln.show(
    id: m.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(android: android, iOS: DarwinNotificationDetails(threadIdentifier: group)),
    payload: _urlOf(m),
  );
  if (!Platform.isAndroid) return;
  final lines = (_posted[group] ??= [])..add(title ?? body!);
  if (lines.length > 6) lines.removeAt(0);
  if (lines.length < 2) return;
  // The summary only shows once the group has 2+ children; it is silent so the burst alerts once per child.
  await _fln.show(
    id: group.hashCode,
    title: ch.name,
    body: '${lines.length} new',
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        ch.id,
        ch.name,
        channelDescription: ch.description,
        importance: ch.importance,
        groupKey: group,
        setAsGroupSummary: true,
        onlyAlertOnce: true,
        groupAlertBehavior: GroupAlertBehavior.children,
        color: _channel.ledColor,
        styleInformation: InboxStyleInformation(lines.reversed.toList(), contentTitle: ch.name, summaryText: '${lines.length} new'),
      ),
    ),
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
  if (!await _ensureFirebase()) return;
  try {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    await _initLocalNotifications();
    await _ensureAndroidChannel();
    final m = FirebaseMessaging.instance;
    // iOS shows FCM notifications in the foreground natively; Android needs a local notification.
    await m.setForegroundNotificationPresentationOptions(alert: !_foreground.hasListener, badge: true, sound: !_foreground.hasListener);
    FirebaseMessaging.onMessage.listen((msg) {
      if (!_allowedByPrefs(msg)) return;
      if (_foreground.hasListener) {
        final type = _dataField(msg, 'type') ?? _dataField(msg, 'tag');
        _foreground.add((title: _titleOf(msg), body: _bodyOf(msg), url: _urlOf(msg), channel: pushChannelFor(type: type, link: _urlOf(msg), priority: _dataField(msg, 'priority'))));
        return;
      }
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
