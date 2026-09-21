/// Port of `src/types/timings.ts`.
library;

import 'tuition_timing.dart';

class TimingPreset {
  final String label;
  final String startTime;
  final String endTime;
  const TimingPreset({required this.label, required this.startTime, required this.endTime});
}

const List<TimingPreset> morningPresets = [
  TimingPreset(label: '06:00 AM – 08:00 AM', startTime: '06:00', endTime: '08:00'),
  TimingPreset(label: '06:30 AM – 08:30 AM', startTime: '06:30', endTime: '08:30'),
  TimingPreset(label: '07:00 AM – 08:30 AM', startTime: '07:00', endTime: '08:30'),
  TimingPreset(label: '07:00 AM – 09:00 AM', startTime: '07:00', endTime: '09:00'),
];

const List<TimingPreset> eveningPresets = [
  TimingPreset(label: '05:00 PM – 07:00 PM', startTime: '17:00', endTime: '19:00'),
  TimingPreset(label: '05:30 PM – 08:30 PM', startTime: '17:30', endTime: '20:30'),
  TimingPreset(label: '06:00 PM – 08:30 PM', startTime: '18:00', endTime: '20:30'),
  TimingPreset(label: '06:30 PM – 09:00 PM', startTime: '18:30', endTime: '21:00'),
];

class BatchOption {
  final String id;
  final String name;
  final String subject;
  final int? studentCount;
  const BatchOption({required this.id, required this.name, required this.subject, this.studentCount});
}

class DayTimingData {
  /// YYYY-MM-DD
  final String date;
  final int dayNumber;
  final String dayName;
  final bool isToday;
  final bool isPast;
  final bool isWeekend;
  final TuitionTiming? timing;
  const DayTimingData({
    required this.date,
    required this.dayNumber,
    required this.dayName,
    required this.isToday,
    required this.isPast,
    required this.isWeekend,
    this.timing,
  });
}

final _timeRe = RegExp(r'^(\d{1,2}):(\d{2})');

/// `'17:30:00'` → `'5:30 PM'`; null/empty → `'--:--'`; unparseable → input unchanged.
String formatTimeDisplay(String? timeStr) {
  if (timeStr == null || timeStr.isEmpty) return '--:--';
  final m = _timeRe.firstMatch(timeStr);
  if (m == null) return timeStr;
  var hour = int.parse(m.group(1)!);
  final minute = m.group(2)!;
  final period = hour >= 12 ? 'PM' : 'AM';
  if (hour == 0) {
    hour = 12;
  } else if (hour > 12) {
    hour -= 12;
  }
  return '$hour:$minute $period';
}

String formatTimeRange(String? startTime, String? endTime, {String fallback = 'Not scheduled'}) {
  if (startTime == null || startTime.isEmpty) return fallback;
  if (endTime == null || endTime.isEmpty) return formatTimeDisplay(startTime);
  return '${formatTimeDisplay(startTime)} – ${formatTimeDisplay(endTime)}';
}
