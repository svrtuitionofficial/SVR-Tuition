import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/notification_prefs.dart';

// 22:30 IST = 17:00 UTC, 12:00 IST = 06:30 UTC, 06:59 IST = 01:29 UTC
DateTime _at(String utc) => DateTime.parse('2026-09-27T$utc:00Z');
const _quiet = NotificationPrefs(quietEnabled: true, quietStart: '21:00', quietEnd: '07:00');

void main() {
  group('categoryFor (same cases as src/lib/notification-prefs.test.ts)', () {
    test('maps the tags and types every sender uses today', () {
      expect(categoryFor(type: 'chat-9b2c', link: '/student/chat'), NotificationCategory.chat);
      expect(categoryFor(type: 'batch-message', link: '/student/chat'), NotificationCategory.chat);
      expect(categoryFor(type: 'homework-submission', link: '/tutor/homework'), NotificationCategory.academic);
      expect(categoryFor(type: 'test', link: '/student/exams'), NotificationCategory.academic);
      expect(categoryFor(type: 'summary', link: '/parent'), NotificationCategory.academic);
      expect(categoryFor(type: 'payment-3f2a', link: '/parent/payments'), NotificationCategory.fees);
      expect(categoryFor(type: 'announcement', link: '/student/notifications'), NotificationCategory.announcements);
      expect(categoryFor(), NotificationCategory.announcements);
    });

    test('falls back to the link, ignores substrings inside words', () {
      expect(categoryFor(type: 'daily-reminder-2026-09-27', link: '/student/homework'), NotificationCategory.academic);
      expect(categoryFor(type: 'feedback', link: '/student/latest'), NotificationCategory.announcements);
    });

    test('security and critical priority are never categorised (never muted)', () {
      expect(categoryFor(type: 'security'), isNull);
      expect(categoryFor(type: 'chat', priority: 'critical'), isNull);
    });
  });

  group('quiet hours in IST', () {
    test('window spanning midnight', () {
      expect(isQuietHours(_quiet, _at('17:00')), isTrue); // 22:30
      expect(isQuietHours(_quiet, _at('01:29')), isTrue); // 06:59
      expect(isQuietHours(_quiet, _at('01:30')), isFalse); // 07:00
      expect(isQuietHours(_quiet, _at('06:30')), isFalse); // 12:00
      expect(isQuietHours(_quiet, _at('15:30')), isTrue); // 21:00
    });

    test('same-day window, disabled, equal times', () {
      const lunch = NotificationPrefs(quietEnabled: true, quietStart: '12:00', quietEnd: '14:00');
      expect(isQuietHours(lunch, _at('06:30')), isTrue);
      expect(isQuietHours(lunch, _at('08:30')), isFalse);
      expect(isQuietHours(_quiet.copyWith(quietEnabled: false), _at('17:00')), isFalse);
      expect(isQuietHours(_quiet.copyWith(quietEnd: '21:00'), _at('17:00')), isFalse);
    });
  });

  group('shouldNotify', () {
    test('mutes only the chosen category, critical always passes', () {
      const p = NotificationPrefs(muted: {NotificationCategory.chat});
      expect(shouldNotify(p, type: 'message', now: _at('06:30')), isFalse);
      expect(shouldNotify(p, type: 'payment', now: _at('06:30')), isTrue);
      expect(shouldNotify(_quiet, type: 'announcement', now: _at('17:00')), isFalse);
      expect(shouldNotify(_quiet.copyWith(muted: NotificationCategory.values.toSet()), type: 'security', now: _at('17:00')), isTrue);
    });
  });

  group('json', () {
    test('round-trips and tolerates junk', () {
      const p = NotificationPrefs(muted: {NotificationCategory.fees}, quietEnabled: true, quietStart: '22:15', quietEnd: '06:45');
      final back = NotificationPrefs.fromJson(p.toJson());
      expect(back.muted, {NotificationCategory.fees});
      expect((back.quietEnabled, back.quietStart, back.quietEnd), (true, '22:15', '06:45'));
      expect(p.toJson()['mute'], {'chat': false, 'academic': false, 'fees': true, 'announcements': false});

      for (final junk in [null, 'x', 3, <String, dynamic>{}, {'mute': 'all', 'quiet': {'enabled': 'yes', 'start': '25:00'}}]) {
        final d = NotificationPrefs.fromJson(junk);
        expect(d.muted, isEmpty);
        expect((d.quietEnabled, d.quietStart, d.quietEnd), (false, '21:00', '07:00'));
      }
    });
  });
}
