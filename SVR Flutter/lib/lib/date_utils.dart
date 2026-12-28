/// Comprehensive Date & Calendar Utility for Asia/Kolkata (IST) Timezone Semantics.
///
/// Used across Student, Tutor, Parent, and Admin dashboards, attendance systems,
/// tuition timings, homework deadlines, test schedules, and database queries.
library;

import 'package:intl/intl.dart';

const istTimezone = 'Asia/Kolkata';
const _istOffset = Duration(hours: 5, minutes: 30);
final _isoDateRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');

typedef ISTDateParts = ({int year, int month, int day, int hour, int minute, int second});

/// Helper to ensure a safe DateTime. Accepts DateTime / ISO string / epoch ms / null.
/// Returns null if the input cannot be parsed into a valid DateTime.
DateTime? _toDate(Object? input) {
  if (input == null || input == '') return DateTime.now();
  if (input is DateTime) return input;
  if (input is String) {
    // If it is already a pure YYYY-MM-DD calendar date string,
    // construct with T12:00:00Z (midday UTC) to avoid any edge boundary shifts across any timezone.
    if (_isoDateRegex.hasMatch(input)) return DateTime.tryParse('${input}T12:00:00.000Z');
    return DateTime.tryParse(input);
  }
  if (input is num) return DateTime.fromMillisecondsSinceEpoch(input.toInt(), isUtc: true);
  return null;
}

/// Wall-clock in IST for [d] (manual +05:30 offset; India has no DST).
DateTime _ist(DateTime d) => d.toUtc().add(_istOffset);

String _pad2(int n) => n.toString().padLeft(2, '0');

/// Extracts numeric components of a date in the Asia/Kolkata (IST) timezone.
ISTDateParts getISTDateParts([Object? dateInput]) {
  final d = _ist(_toDate(dateInput) ?? DateTime.now());
  return (year: d.year, month: d.month, day: d.day, hour: d.hour, minute: d.minute, second: d.second);
}

/// Formats any Date or timestamp into a YYYY-MM-DD calendar date string in IST.
/// Returns empty string if the date is invalid.
String formatDateIST([Object? dateInput]) {
  if (dateInput is String && _isoDateRegex.hasMatch(dateInput.trim())) return dateInput.trim();
  final d = _toDate(dateInput);
  if (d == null) return '';
  final p = getISTDateParts(d);
  return '${p.year}-${_pad2(p.month)}-${_pad2(p.day)}';
}

/// Alias for formatDateIST.
String getCalendarDateIST([Object? dateInput]) => formatDateIST(dateInput);

/// Returns today's calendar date in Asia/Kolkata (IST) timezone formatted as YYYY-MM-DD.
String getTodayIST() => formatDateIST(DateTime.now());

/// Returns yesterday's date in IST formatted as YYYY-MM-DD.
String getYesterdayIST([Object? baseDate]) => addDaysIST(-1, baseDate);

/// Returns tomorrow's date in IST formatted as YYYY-MM-DD.
String getTomorrowIST([Object? baseDate]) => addDaysIST(1, baseDate);

/// Returns the date `days` ago in IST formatted as YYYY-MM-DD.
String getDaysAgoIST(int days, [Object? baseDate]) => addDaysIST(-days, baseDate);

/// Adds (or subtracts) days relative to a base date in IST and returns YYYY-MM-DD.
String addDaysIST(int days, [Object? baseDate]) {
  final d = _toDate(baseDate) ?? DateTime.now();
  return formatDateIST(d.toUtc().add(Duration(days: days)));
}

/// Returns the start of the week (Monday) in IST as YYYY-MM-DD.
String getStartOfWeekIST([Object? baseDate]) {
  final p = getISTDateParts(_toDate(baseDate) ?? DateTime.now());
  // Construct noon UTC Date for the day to avoid boundary shifts
  final istDate = DateTime.utc(p.year, p.month, p.day, 12);
  final diffToMonday = 1 - istDate.weekday; // Monday=1 … Sunday=7 → -6
  return formatDateIST(istDate.add(Duration(days: diffToMonday)));
}

/// Returns the start of the month (1st of month) in IST as YYYY-MM-DD.
String getStartOfMonthIST([Object? baseDate]) {
  final p = getISTDateParts(_toDate(baseDate) ?? DateTime.now());
  return '${p.year}-${_pad2(p.month)}-01';
}

/// Returns the last day of the month in IST as YYYY-MM-DD.
String getEndOfMonthIST([Object? baseDate]) {
  final p = getISTDateParts(_toDate(baseDate) ?? DateTime.now());
  // Day 0 of next month is the last day of the current month
  final lastDay = DateTime(p.year, p.month + 1, 0).day;
  return '${p.year}-${_pad2(p.month)}-${_pad2(lastDay)}';
}

final _amRe = RegExp(r'\bAM\b');
final _pmRe = RegExp(r'\bPM\b');
final _dateFmtCache = <String, DateFormat>{};

DateFormat _dateFormat(String pattern) {
  final hit = _dateFmtCache[pattern];
  if (hit != null) return hit;
  final created = DateFormat(pattern);
  if (_dateFmtCache.length < 32) _dateFmtCache[pattern] = created;
  return created;
}

/// Formats a Date/timestamp into a localized human-readable string in Asia/Kolkata.
/// [pattern] is an intl DateFormat pattern (RN: Intl.DateTimeFormatOptions). Default "29 Aug 2026".
/// am/pm is lower-cased to match the `en-IN` locale output.
String formatDisplayDateIST([Object? dateInput, String pattern = 'd MMM y']) {
  final d = _toDate(dateInput);
  if (d == null) return '';
  return _lowerAmPm(_dateFormat(pattern).format(_ist(d)));
}

String _lowerAmPm(String s) => s.replaceAll(_amRe, 'am').replaceAll(_pmRe, 'pm');

/// Validates whether a string is in valid YYYY-MM-DD calendar format.
bool isValidDateString(Object? value) {
  if (value is! String) return false;
  if (!_isoDateRegex.hasMatch(value)) return false;
  final parts = value.split('-').map(int.parse).toList();
  final y = parts[0], m = parts[1], d = parts[2];
  if (m < 1 || m > 12) return false;
  if (d < 1 || d > 31) return false;
  final date = DateTime.utc(y, m, d);
  return date.year == y && date.month == m && date.day == d;
}

/// Local-calendar YYYY-MM-DD from a Date picked in the native date picker.
String formatDateISO(DateTime d) => '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';

/// "29 Aug 2026" for a YYYY-MM-DD / ISO input.
String formatDisplayDate([Object? dateInput, String pattern = 'd MMM y']) => formatDisplayDateIST(dateInput, pattern);

/// "29 Aug 2026, 10:15 am"
String formatDateTime([Object? dateInput]) => formatDisplayDateIST(dateInput, 'd MMM y, h:mm a');

/// Relative time used in notification feeds: Just now / 5m ago / 3h ago / Yesterday / 12 Mar
String formatRelativeTime(Object dateInput) {
  final d = _toDate(dateInput) ?? DateTime.fromMillisecondsSinceEpoch(0);
  final diff = DateTime.now().difference(d);
  final m = diff.inMinutes;
  if (m < 1) return 'Just now';
  if (m < 60) return '${m}m ago';
  final h = m ~/ 60;
  if (h < 24) return '${h}h ago';
  final days = h ~/ 24;
  if (days == 1) return 'Yesterday';
  final sameYear = d.toLocal().year == DateTime.now().year;
  return formatDisplayDateIST(d, sameYear ? 'd MMM' : 'd MMM y');
}

/// JS `Number(str)` for the pieces of a "HH:MM" string: '' → 0, non-numeric → null (NaN).
num? _jsNumber(String s) => s.trim().isEmpty ? 0 : num.tryParse(s.trim());

/// "06:00" -> "06:00 AM"
String formatTime12h(String? time) {
  if (time == null || time.isEmpty) return '';
  final parts = time.split(':');
  final h = _jsNumber(parts[0]);
  if (h == null) return time;
  final m = parts.length > 1 ? _jsNumber(parts[1]) : null;
  final suffix = h >= 12 ? 'PM' : 'AM';
  final hour12 = h % 12 == 0 ? 12 : h % 12;
  return '${_numStr(hour12).padLeft(2, '0')}:${_numStr(m ?? 0).padLeft(2, '0')} $suffix';
}

String _numStr(num n) => n == n.truncate() ? n.toInt().toString() : n.toString();

String formatTimeRange(String? start, String? end) {
  if (start == null || start.isEmpty || end == null || end.isEmpty) return '';
  return '${formatTime12h(start)} – ${formatTime12h(end)}';
}

const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// `Number.toLocaleString('en-IN', {minimumFractionDigits, maximumFractionDigits})`:
/// Indian digit grouping (₹12,34,567.89), rounding half away from zero, trailing zeros trimmed down to [minFractionDigits].
String formatIndianNumber(num value, {int minFractionDigits = 0, int maxFractionDigits = 3}) {
  final neg = value < 0;
  var fixed = value.abs().toStringAsFixed(maxFractionDigits);
  var intPart = fixed;
  var frac = '';
  final dot = fixed.indexOf('.');
  if (dot >= 0) {
    intPart = fixed.substring(0, dot);
    frac = fixed.substring(dot + 1);
    while (frac.length > minFractionDigits && frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
  }
  // Indian grouping: last 3 digits, then groups of 2.
  final buf = StringBuffer();
  if (intPart.length > 3) {
    final head = intPart.substring(0, intPart.length - 3);
    final tail = intPart.substring(intPart.length - 3);
    final groups = <String>[];
    var i = head.length;
    while (i > 0) {
      final from = i - 2 < 0 ? 0 : i - 2;
      groups.insert(0, head.substring(from, i));
      i = from;
    }
    buf.write('${groups.join(',')},$tail');
  } else {
    buf.write(intPart);
  }
  if (frac.isNotEmpty) buf.write('.$frac');
  final out = buf.toString();
  return neg && out != '0' ? '-$out' : out;
}

/// Paise -> "₹1,250" (web: ₹{(amount/100).toLocaleString('en-IN')})
String formatRupees(num? paise, {bool decimals = false}) {
  final rupees = (paise ?? 0) / 100;
  return '₹${decimals ? formatIndianNumber(rupees, minFractionDigits: 2, maxFractionDigits: 2) : formatIndianNumber(rupees, maxFractionDigits: 0)}';
}

/// QuickNotificationsPanel: "Today, 10:15 am" / "Yesterday, 10:15 am" / "12 Mar • 10:15 am" (device-local time).
String formatNotificationTime(String? value) {
  if (value == null || value.isEmpty) return 'Date unavailable';
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return 'Date unavailable';
  final now = DateTime.now();
  bool sameDay(DateTime a, DateTime b) => a.day == b.day && a.month == b.month && a.year == b.year;
  final yesterday = now.subtract(const Duration(days: 1));
  final timeStr = _lowerAmPm(_dateFormat('h:mm a').format(date));
  if (sameDay(date, now)) return 'Today, $timeStr';
  if (sameDay(date, yesterday)) return 'Yesterday, $timeStr';
  return '${_dateFormat('d MMM').format(date)} • $timeStr';
}
