import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/date_utils.dart';

void main() {
  test('formatRupees uses Indian grouping like toLocaleString("en-IN")', () {
    expect(formatRupees(125000), '₹1,250');
    expect(formatRupees(12345600), '₹1,23,456');
    expect(formatRupees(1234567890), '₹1,23,45,679'); // 12345678.9 → rounds
    expect(formatRupees(150), '₹2'); // half away from zero
    expect(formatRupees(null), '₹0');
    expect(formatRupees(12345600, decimals: true), '₹1,23,456.00');
    expect(formatRupees(123456, decimals: true), '₹1,234.56');
    expect(formatRupees(-125000), '₹-1,250');
    expect(formatIndianNumber(1234.5), '1,234.5'); // default max 3 fraction digits, trailing zeros trimmed
    expect(formatIndianNumber(100000), '1,00,000');
  });

  test('IST helpers use a fixed +05:30 offset', () {
    // 2026-03-31T20:00:00Z is 2026-04-01 01:30 IST
    final d = DateTime.utc(2026, 3, 31, 20);
    expect(getISTDateParts(d), (year: 2026, month: 4, day: 1, hour: 1, minute: 30, second: 0));
    expect(formatDateIST(d), '2026-04-01');
    expect(formatDateIST('2026-03-31'), '2026-03-31');
    expect(formatDateIST('garbage'), '');
    expect(addDaysIST(-1, d), '2026-03-31');
    expect(getStartOfWeekIST(d), '2026-03-30'); // Wed 1 Apr → Mon 30 Mar
    expect(getStartOfMonthIST(d), '2026-04-01');
    expect(getEndOfMonthIST('2024-02-10'), '2024-02-29');
    expect(formatDisplayDateIST(d), '1 Apr 2026');
    expect(formatDateTime(d), '1 Apr 2026, 1:30 am');
  });

  test('misc formatters', () {
    expect(isValidDateString('2024-02-29'), isTrue);
    expect(isValidDateString('2023-02-29'), isFalse);
    expect(isValidDateString('2024-13-01'), isFalse);
    expect(isValidDateString(42), isFalse);
    expect(formatTime12h('06:00'), '06:00 AM');
    expect(formatTime12h('18:30'), '06:30 PM');
    expect(formatTime12h('00:00'), '12:00 AM');
    expect(formatTime12h('abc'), 'abc');
    expect(formatTime12h(null), '');
    expect(formatTimeRange('06:00', '08:00'), '06:00 AM – 08:00 AM');
    expect(formatTimeRange('06:00', null), '');
    expect(formatNotificationTime(null), 'Date unavailable');
    expect(formatNotificationTime('nope'), 'Date unavailable');
    expect(formatNotificationTime(DateTime.now().toIso8601String()), startsWith('Today, '));
    expect(formatRelativeTime(DateTime.now().toIso8601String()), 'Just now');
    expect(formatRelativeTime(DateTime.now().subtract(const Duration(hours: 30)).toIso8601String()), 'Yesterday');
  });
}
