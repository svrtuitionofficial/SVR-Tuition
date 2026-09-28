/// Per-user push preferences (`profiles.notification_prefs`, times in IST). Pure Dart mirror of the backend's
/// src/lib/notification-prefs.ts — keep the category regexes identical so the server and the foreground
/// banner agree on what "muted" means.
library;

import '../core/storage.dart';
import 'date_utils.dart';

enum NotificationCategory { chat, academic, fees, announcements }

/// Local copy for instant paint and the foreground push check (no network, no Riverpod).
const kNotificationPrefsKey = 'svr:notification-prefs';

class NotificationPrefs {
  final Set<NotificationCategory> muted;
  final bool quietEnabled;
  final String quietStart; // 'HH:mm' IST
  final String quietEnd;

  const NotificationPrefs({this.muted = const {}, this.quietEnabled = false, this.quietStart = '21:00', this.quietEnd = '07:00'});

  /// Tolerates anything (missing column, `{}`, hand-edited jsonb): malformed parts fall back to defaults.
  factory NotificationPrefs.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final mute = j['mute'] is Map ? j['mute'] as Map : const {};
    final quiet = j['quiet'] is Map ? j['quiet'] as Map : const {};
    String time(Object? v, String fallback) => v is String && minutesOfDay(v) != null ? v : fallback;
    return NotificationPrefs(
      muted: {for (final c in NotificationCategory.values) if (mute[c.name] == true) c},
      quietEnabled: quiet['enabled'] == true,
      quietStart: time(quiet['start'], '21:00'),
      quietEnd: time(quiet['end'], '07:00'),
    );
  }

  Map<String, dynamic> toJson() => {
        'mute': {for (final c in NotificationCategory.values) c.name: muted.contains(c)},
        'quiet': {'enabled': quietEnabled, 'start': quietStart, 'end': quietEnd},
      };

  NotificationPrefs copyWith({Set<NotificationCategory>? muted, bool? quietEnabled, String? quietStart, String? quietEnd}) => NotificationPrefs(
        muted: muted ?? this.muted,
        quietEnabled: quietEnabled ?? this.quietEnabled,
        quietStart: quietStart ?? this.quietStart,
        quietEnd: quietEnd ?? this.quietEnd,
      );

  static NotificationPrefs loadLocal() => NotificationPrefs.fromJson(Storage.getJSONSync<Object?>(kNotificationPrefsKey, null));
  Future<void> saveLocal() => Storage.setJSON(kNotificationPrefsKey, toJson());
}

final _chat = RegExp(r'\b(chat|message)');
final _fees = RegExp(r'\bfees?\b|\b(payment|dues|invoice|receipt)');
final _academic = RegExp(r'\b(homework|tests?\b|quiz|class|attendance|result|mark|exam|summary|report|assignment|doubt|material|grade)');

NotificationCategory? _match(String v) => _chat.hasMatch(v)
    ? NotificationCategory.chat
    : _fees.hasMatch(v)
        ? NotificationCategory.fees
        : _academic.hasMatch(v)
            ? NotificationCategory.academic
            : null;

/// `null` = critical (type `security*` or priority `critical`): never suppressed.
/// Otherwise the type (or push tag) decides first, then the deep link; unknown = announcements.
NotificationCategory? categoryFor({String? type, String? link, String? priority}) {
  final t = (type ?? '').toLowerCase();
  if (RegExp(r'\bsecurity').hasMatch(t) || (priority ?? '').toLowerCase() == 'critical') return null;
  return _match(t) ?? _match((link ?? '').toLowerCase()) ?? NotificationCategory.announcements;
}

/// `'HH:mm'` → minutes after midnight, or null when malformed.
int? minutesOfDay(String hhmm) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

/// Quiet window in IST; start > end spans midnight (21:00 → 07:00). Equal times = no window.
bool isQuietHours(NotificationPrefs p, [DateTime? now]) {
  if (!p.quietEnabled) return false;
  final start = minutesOfDay(p.quietStart), end = minutesOfDay(p.quietEnd);
  if (start == null || end == null || start == end) return false;
  final ist = getISTDateParts(now ?? DateTime.now());
  final m = ist.hour * 60 + ist.minute;
  return start < end ? m >= start && m < end : m >= start || m < end;
}

bool shouldNotify(NotificationPrefs p, {String? type, String? link, String? priority, DateTime? now}) {
  final category = categoryFor(type: type, link: link, priority: priority);
  if (category == null) return true;
  return !p.muted.contains(category) && !isQuietHours(p, now);
}
