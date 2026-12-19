/// Android home-screen widget (S9) + the daily streak check-in (S10). Both are app-lifecycle hooks the shell calls:
///
///   * [recordDailyActivity] on sign-in / app start / resume (students only; once per IST day, then a no-op).
///   * [syncHomeWidget] on app start / resume and after homework, payment or attendance changes
///     (students and parents; throttled to once per 2 min unless `force: true`).
///   * [clearHomeWidget] on sign-out, so the widget never shows the previous user's day.
///
/// The widget is native (android/app/src/main/kotlin/.../SvrHomeWidgetProvider.kt) and only reads the strings
/// written here through `home_widget`; tapping a row opens `svrtuition://<role>/<page>`, which the existing
/// app_links deep-link handler routes. iOS has no widget (out of scope): every call is a no-op there.
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../auth/auth_provider.dart';
import '../core/env.dart';
import '../core/storage.dart';
import '../core/supabase.dart';
import '../models/profile.dart';
import '../screens/parent/hooks/use_linked_students.dart' show fetchLinkedStudents;
import 'calendar_events.dart';
import 'date_utils.dart';
import 'tuition_dues.dart';

const _provider = 'com.svrtuition.app.SvrHomeWidgetProvider';

bool get _supported => !kIsWeb && Platform.isAndroid;

// ------------------------------------------------------------------------------------------------ daily activity

final _checkedIn = <String>{};

/// Counts today for the student's streak (+1 point) via `record_daily_activity()`. Returns the current streak,
/// or null when nothing was sent (not a student, already done today, offline, migration not run).
Future<int?> recordDailyActivity(WidgetRef ref) async {
  if (ref.read(roleProvider) != UserRole.student) return null;
  final uid = ref.read(userIdProvider);
  if (uid == null) return null;
  final today = getTodayIST();
  final key = 'svr:daily-activity:$uid';
  if (_checkedIn.contains('$uid:$today') || Storage.getJSONSync<String?>(key, null) == today) return null;
  try {
    final res = await supabase.rpc('record_daily_activity');
    _checkedIn.add('$uid:$today');
    await Storage.setJSON(key, today);
    return res is Map ? (res['current_streak'] as num?)?.toInt() : null;
  } catch (_) {
    return null; // offline or not migrated yet: try again on the next resume
  }
}

// ------------------------------------------------------------------------------------------------ widget payload

class WidgetHomework {
  final String title;
  final bool dueToday;
  const WidgetHomework(this.title, {required this.dueToday});
}

/// The strings the native widget shows (pure, unit-tested). Keys match SvrHomeWidgetProvider.kt.
Map<String, String> widgetPayload({
  required String role,
  required String name,
  required DateTime now,
  required List<String> classes,
  String? holiday,
  required List<WidgetHomework> homework,
  required int feeDuePaise,
  bool feeVerifying = false,
  int? streak,
}) {
  final classText = holiday != null
      ? 'Holiday: $holiday'
      : classes.isEmpty
      ? 'No classes today'
      : classes.take(3).join('\n') + (classes.length > 3 ? '\n+${classes.length - 3} more' : '');
  final dueToday = homework.where((h) => h.dueToday).length;
  final hwText = homework.isEmpty
      ? 'No homework due today or tomorrow'
      : [
          for (final h in homework.take(3)) '${h.dueToday ? 'Today' : 'Tomorrow'}: ${h.title}',
          if (homework.length > 3) '+${homework.length - 3} more',
        ].join('\n');
  final fee = feeDuePaise > 0 ? '${formatRupees(feeDuePaise)} fee due' : (feeVerifying ? 'Payment being verified' : 'Fees paid ✓');
  return {
    'svr_signed_in': '1',
    'svr_base': '${Env.deepLinkScheme}://$role',
    'svr_title': '${name.isEmpty ? 'Today' : name} · ${formatDisplayDateIST(now, 'EEE d MMM')}',
    'svr_classes': classText,
    'svr_homework': hwText,
    'svr_homework_count': homework.isEmpty ? '0' : (dueToday > 0 ? '$dueToday due today' : '${homework.length} due tomorrow'),
    'svr_fee': fee,
    'svr_fee_due': feeDuePaise > 0 ? '1' : '0',
    'svr_streak': streak == null ? '' : '🔥 $streak',
    'svr_updated': 'Updated ${formatDisplayDateIST(now, 'h:mm a')}',
    // The widget shows "open the app" instead of yesterday's plan once this is not today (IST).
    'svr_date': formatDateIST(now),
  };
}

// ------------------------------------------------------------------------------------------------ sync

int _lastSync = 0;
bool _syncing = false;

/// Rebuilds the widget for the signed-in student (or the parent's selected child). Never throws.
Future<void> syncHomeWidget(WidgetRef ref, {bool force = false}) async {
  if (!_supported || _syncing) return;
  final now = DateTime.now();
  if (!force && now.millisecondsSinceEpoch - _lastSync < 2 * 60 * 1000) return;
  final role = ref.read(roleProvider);
  final uid = ref.read(userIdProvider);
  if (uid == null || (role != UserRole.student && role != UserRole.parent)) {
    await clearHomeWidget();
    return;
  }
  _syncing = true;
  try {
    Profile? student = role == UserRole.student ? ref.read(profileProvider) : null;
    if (role == UserRole.parent) {
      final kids = await fetchLinkedStudents(uid);
      final picked = Storage.getJSONSync<String?>('svr:parent:selected-student:$uid', null);
      student = kids.where((k) => k.id == picked).firstOrNull ?? kids.firstOrNull;
    }
    if (student == null) {
      await _write({'svr_signed_in': '1', 'svr_base': '${Env.deepLinkScheme}://${role!.name}', 'svr_title': Env.appLabel, 'svr_classes': 'No student linked yet', 'svr_homework': '', 'svr_fee': '', 'svr_streak': ''});
      return;
    }
    final payload = await _load(student, role!, now);
    await _write(payload);
    _lastSync = now.millisecondsSinceEpoch;
  } catch (_) {
    // Offline / RLS / not migrated: keep whatever the widget showed last.
  } finally {
    _syncing = false;
  }
}

/// Signed out: the widget asks to open the app instead of showing someone's data.
Future<void> clearHomeWidget() async {
  if (!_supported) return;
  _lastSync = 0;
  try {
    await _write({'svr_signed_in': '0', 'svr_base': '${Env.deepLinkScheme}://', 'svr_title': Env.appLabel, 'svr_classes': '', 'svr_homework': '', 'svr_fee': '', 'svr_streak': ''});
  } catch (_) {}
}

Future<void> _write(Map<String, String> data) async {
  for (final e in data.entries) {
    await HomeWidget.saveWidgetData<String>(e.key, e.value);
  }
  await HomeWidget.updateWidget(qualifiedAndroidName: _provider);
}

Future<List<Map<String, dynamic>>> _safe(Future<List<Map<String, dynamic>>> q) async {
  try {
    return await q;
  } catch (_) {
    return const [];
  }
}

Future<Map<String, String>> _load(Profile s, UserRole role, DateTime now) async {
  final today = getTodayIST();
  final tomorrow = getTomorrowIST();
  final enrollments = await _safe(supabase.from('enrollments').select('batch_id, batch:batch_id(id, name, subject, schedule, is_active)').eq('student_id', s.id).eq('is_active', true));
  final batches = [
    for (final e in enrollments)
      if (e['batch'] is Map && (e['batch'] as Map)['is_active'] != false) Map<String, dynamic>.from(e['batch'] as Map),
  ];
  final batchIds = [for (final b in batches) '${b['id']}'];

  var hw = supabase.from('homework').select('id, title, due_date').gte('due_date', addDaysIST(-1)).lt('due_date', addDaysIST(3));
  hw = batchIds.isEmpty ? hw.eq('student_id', s.id) : hw.or('student_id.eq.${s.id},and(student_id.is.null,batch_id.in.(${batchIds.join(',')}))');
  final res = await Future.wait<Object?>([
    _safe(supabase.from('tuition_timings').select().eq('date', today).limit(50)),
    _safe(hw.order('due_date').limit(20)),
    _safe(supabase.from('homework_submissions').select('homework_id').eq('student_id', s.id).order('submitted_at', ascending: false).limit(200)),
    _safe(supabase.from('payments').select('*').eq('student_id', s.id).gte('year', now.year - 1).order('created_at', ascending: false).limit(60)),
    () async {
      try {
        final o = await supabase.rpc('rewards_overview', params: {'p_student': s.id});
        return o is Map ? (o['current_streak'] as num?)?.toInt() : null;
      } catch (_) {
        return null;
      }
    }(),
  ]);

  final timings = [for (final t in res[0] as List<Map<String, dynamic>>) if (t['batch_id'] == null || batchIds.contains('${t['batch_id']}')) t];
  final holidayRow = timings.where((t) => t['is_holiday'] == true && (t['batch_id'] == null || batchIds.length == 1)).firstOrNull;
  final events = buildBatchScheduleEvents(
    [for (final b in batches) BatchScheduleLike(id: '${b['id']}', name: '${b['name']}', subject: b['subject'] as String?, schedule: b['schedule'])],
    daysAhead: 1,
  );
  final classes = [
    for (final e in events) '${formatDisplayDateIST(e.start, 'h:mm a')}  ${e.title.replaceAll(RegExp(r' Class$'), '')}',
  ];
  if (classes.isEmpty) {
    for (final e in buildDailyTuitionTimingEvents([for (final t in timings) if (t['is_holiday'] != true) t])) {
      classes.add('${formatDisplayDateIST(e.start, 'h:mm a')}  ${e.title.replaceAll(RegExp(r'^\S+\s'), '')}');
    }
  }

  final submitted = {for (final r in res[2] as List<Map<String, dynamic>>) '${r['homework_id']}'};
  // Due dates are timestamps: compare their IST calendar day (the query window is a day wider on each side).
  final homework = [
    for (final h in res[1] as List<Map<String, dynamic>>)
      if (!submitted.contains('${h['id']}') && {today, tomorrow}.contains(formatDateIST(h['due_date'])))
        WidgetHomework('${h['title']}', dueToday: formatDateIST(h['due_date']) == today),
  ];

  final payments = res[3] as List<Map<String, dynamic>>;
  final dues = computeStudentDues(s.createdAt, payments, now.year);
  final verifying = dues.currentMonthState?.status == MonthStatus.verifying;
  final name = (s.fullName ?? '').trim().split(RegExp(r'\s+')).first;

  return widgetPayload(
    role: role.name,
    name: name,
    now: now,
    classes: classes,
    holiday: holidayRow == null ? null : ((holidayRow['holiday_reason'] as String?)?.trim().isNotEmpty == true ? holidayRow['holiday_reason'] as String : 'Tuition closed'),
    homework: homework,
    feeDuePaise: dues.totalDuePaise,
    feeVerifying: verifying,
    streak: res[4] as int?,
  );
}
