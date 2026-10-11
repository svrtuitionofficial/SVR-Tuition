import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/notifications/quick_notifications_panel.dart';
import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../models/models.dart' hide formatTimeRange;
import '../../navigation/router.dart';
import '../../components/feature_shortcuts.dart';
import '../../theme/theme.dart';
import '../learning/dashboard_cards.dart' show StudentProgressCard;
import '../../ui/ui.dart';
import 'homework/homework_shared.dart' show AmbientOrb, getSubjectTheme, isHomeworkOverdue, isHomeworkPending;

const _weekdays = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];
const _maxSafeInteger = 9007199254740991;

int _dueSortKey(String date) => DateTime.tryParse('${date}T00:00:00')?.millisecondsSinceEpoch ?? _maxSafeInteger;

final _dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// JS `new Date(s).getTime()`: date-only ISO strings parse as UTC midnight, full timestamps as given.
int _jsTime(String? s) {
  if (s == null || s.isEmpty) return 0;
  if (_dateOnly.hasMatch(s)) {
    final p = s.split('-').map(int.parse).toList();
    return DateTime.utc(p[0], p[1], p[2]).millisecondsSinceEpoch;
  }
  return DateTime.tryParse(s)?.millisecondsSinceEpoch ?? 0;
}

/// Secondary queries: RN reads `.data ?? []` and ignores their errors.
Future<List<Map<String, dynamic>>> _rows(Future<List<Map<String, dynamic>>> q) async {
  try {
    return await q;
  } catch (_) {
    return const [];
  }
}

Future<Map<String, dynamic>?> _row(Future<Map<String, dynamic>?> q) async {
  try {
    return await q;
  } catch (_) {
    return null;
  }
}

Map<String, dynamic>? _map(Object? v) => v is Map ? Map<String, dynamic>.from(v) : null;
List<Map<String, dynamic>> _list(Object? v) => v is List ? v.map((e) => Map<String, dynamic>.from(e as Map)).toList() : const [];

class _DashboardData {
  final int enrolledCount, attendanceRate, present, attendanceTotal, avgScore, marksCount, pendingHomeworkCount;
  final List<Map<String, dynamic>> pendingHomeworkRows, upcomingTests, todayClasses, notifications, messages;
  final TuitionTiming? timing;

  const _DashboardData({
    required this.enrolledCount,
    required this.attendanceRate,
    required this.present,
    required this.attendanceTotal,
    required this.avgScore,
    required this.marksCount,
    required this.pendingHomeworkCount,
    required this.pendingHomeworkRows,
    required this.upcomingTests,
    required this.todayClasses,
    required this.notifications,
    required this.messages,
    required this.timing,
  });

  factory _DashboardData.fromJson(Map<String, dynamic> j) => _DashboardData(
        enrolledCount: (j['enrolledCount'] as num?)?.toInt() ?? 0,
        attendanceRate: (j['attendanceRate'] as num?)?.toInt() ?? 0,
        present: (j['present'] as num?)?.toInt() ?? 0,
        attendanceTotal: (j['attendanceTotal'] as num?)?.toInt() ?? 0,
        avgScore: (j['avgScore'] as num?)?.toInt() ?? 0,
        marksCount: (j['marksCount'] as num?)?.toInt() ?? 0,
        pendingHomeworkCount: (j['pendingHomeworkCount'] as num?)?.toInt() ?? 0,
        pendingHomeworkRows: _list(j['pendingHomeworkRows']),
        upcomingTests: _list(j['upcomingTests']),
        todayClasses: _list(j['todayClasses']),
        notifications: _list(j['notifications']),
        messages: _list(j['messages']),
        timing: j['timing'] is Map ? TuitionTiming.fromJson(Map<String, dynamic>.from(j['timing'] as Map)) : null,
      );

  Map<String, dynamic> toJson() => {
        'enrolledCount': enrolledCount,
        'attendanceRate': attendanceRate,
        'present': present,
        'attendanceTotal': attendanceTotal,
        'avgScore': avgScore,
        'marksCount': marksCount,
        'pendingHomeworkCount': pendingHomeworkCount,
        'pendingHomeworkRows': pendingHomeworkRows,
        'upcomingTests': upcomingTests,
        'todayClasses': todayClasses,
        'notifications': notifications,
        'messages': messages,
        'timing': timing?.toJson(),
      };
}

Future<_DashboardData> _loadDashboard(String uid) async {
  final todayIso = getTodayIST();
  final results = await Future.wait<Object?>([
    supabase.from('enrollments').select('batch_id, batch:batch_id(id, name, subject, schedule, batch_tutors(tutor_id, profiles(full_name)))').eq('student_id', uid).eq('is_active', true),
    _rows(supabase.from('attendance').select('status').eq('student_id', uid)),
    _rows(supabase.from('marks').select('score, exam:exam_id(total_marks)').eq('student_id', uid)),
    _rows(supabase.from('notifications').select().eq('user_id', uid).order('created_at', ascending: false).limit(50)),
    _rows(supabase.from('messages').select('*, sender:profiles!sender_id(full_name)').eq('receiver_id', uid).order('created_at', ascending: false).limit(50)),
    _row(supabase.from('tuition_timings').select().eq('date', todayIso).isFilter('batch_id', null).maybeSingle()),
  ]);
  final enrollments = results[0] as List<Map<String, dynamic>>;
  final attendance = results[1] as List<Map<String, dynamic>>;
  final marks = results[2] as List<Map<String, dynamic>>;
  final notifs = results[3] as List<Map<String, dynamic>>;
  final msgs = results[4] as List<Map<String, dynamic>>;
  final timing = results[5] as Map<String, dynamic>?;
  final batchIds = enrollments.map((e) => e['batch_id'] as String).toList();

  var tests = supabase.from('test_papers').select('id, title, test_date, batch_id, student_id').gte('test_date', todayIso);
  tests = batchIds.isNotEmpty ? tests.or('student_id.eq.$uid,batch_id.in.(${batchIds.join(',')})') : tests.eq('student_id', uid);

  var homework = <Map<String, dynamic>>[];
  var submittedIds = <String>{};
  final testRes = await Future.wait<Object?>([
    _rows(tests.order('test_date', ascending: true).limit(10)),
    if (batchIds.isNotEmpty)
      Future.wait([
        _rows(supabase.from('homework').select('id, title, due_date, homework_type').inFilter('batch_id', batchIds).order('due_date', ascending: true)),
        _rows(supabase.from('homework_submissions').select('homework_id').eq('student_id', uid)),
      ]).then((r) {
        homework = r[0];
        submittedIds = r[1].map((s) => s['homework_id'] as String).toSet();
        return null;
      }),
  ]);
  // Same rule as the Homework list (homework/homework_shared.dart); the tile counts pending + overdue.
  final pendingHomework = homework.where((h) {
    final submitted = submittedIds.contains(h['id']);
    final due = h['due_date'] as String?;
    return isHomeworkPending(submitted, due, todayIso) || isHomeworkOverdue(submitted, due, todayIso);
  }).toList();

  final seen = <String>{};
  final upcomingTests = (testRes[0] as List<Map<String, dynamic>>).where((t) => seen.add(t['id'] as String)).take(5).toList();

  final present = attendance.where((a) => a['status'] == 'present' || a['status'] == 'late').length;
  final totalScore = marks.fold<num>(0, (s, m) => s + ((m['score'] as num?) ?? 0));
  final totalMax = marks.fold<num>(0, (s, m) => s + ((_map(m['exam'])?['total_marks'] as num?) ?? 0));

  // IST weekday: a phone whose clock is a day off must not be shown another day's classes.
  final todayIdx = DateTime.parse(todayIso).weekday % 7;
  final todayClasses = <Map<String, dynamic>>[];
  for (final e in enrollments) {
    final batch = _map(e['batch']);
    if (batch == null) continue;
    final schedule = _map(batch['schedule']);
    final days = schedule?['days'];
    if (days is! List) continue;
    if (!days.map((d) => d.toString().toLowerCase()).contains(_weekdays[todayIdx])) continue;
    final tutors = batch['batch_tutors'];
    final tutor = tutors is List && tutors.isNotEmpty ? _map(_map(tutors.first)?['profiles']) : null;
    todayClasses.add({
      ...batch,
      'schedule_time': (schedule?['time'] as String?)?.isNotEmpty == true ? schedule!['time'] : 'Time TBD',
      'tutor': tutor,
    });
  }

  return _DashboardData(
    enrolledCount: enrollments.length,
    attendanceRate: attendance.isNotEmpty ? ((present / attendance.length) * 100).round() : 0,
    present: present,
    attendanceTotal: attendance.length,
    avgScore: totalMax > 0 ? ((totalScore / totalMax) * 100).round() : 0,
    marksCount: marks.length,
    pendingHomeworkCount: pendingHomework.length,
    pendingHomeworkRows: pendingHomework.take(10).toList(),
    upcomingTests: upcomingTests,
    todayClasses: todayClasses,
    notifications: notifs,
    messages: msgs,
    timing: timing != null ? TuitionTiming.fromJson(timing) : null,
  );
}

enum _TaskKind { homework, test }

class _UpcomingTask {
  final String title, dueLabel;
  final _TaskKind kind;
  const _UpcomingTask(this.title, this.dueLabel, this.kind);
}

class _Derived {
  final List<QuickNotificationItem> quick;
  final _UpcomingTask? upcomingTask;
  final int unread;
  const _Derived(this.quick, this.upcomingTask, this.unread);
}

_Derived _derive(_DashboardData data) {
  final n = DateTime.now();
  final startOfToday = DateTime(n.year, n.month, n.day).millisecondsSinceEpoch;
  String getDueLabel(String v) {
    final diffDays = ((_dueSortKey(v) - startOfToday) / 86400000).round();
    return diffDays <= 0 ? 'today' : diffDays == 1 ? 'tomorrow' : 'in $diffDays days';
  }

  final upcomingHw = data.pendingHomeworkRows.where((h) {
    final d = h['due_date'] as String?;
    return d != null && d.isNotEmpty && _dueSortKey(d) >= startOfToday;
  }).toList()
    ..sort((a, b) => _dueSortKey(a['due_date'] as String) - _dueSortKey(b['due_date'] as String));

  final due = <QuickNotificationItem>[
    for (final h in upcomingHw)
      () {
        final l = getDueLabel(h['due_date'] as String);
        final title = (h['title'] as String?)?.isNotEmpty == true ? h['title'] as String : 'Homework';
        return QuickNotificationItem(
          id: 'due-homework-${h['id']}',
          title: l == 'tomorrow' ? 'Tomorrow homework due' : 'Homework due soon',
          message: '$title is due $l',
          createdAt: h['due_date'] as String,
          link: '/student/homework',
          kind: 'homework-due',
        );
      }(),
    for (final t in data.upcomingTests.take(3))
      () {
        final l = getDueLabel(t['test_date'] as String);
        final title = (t['title'] as String?)?.isNotEmpty == true ? t['title'] as String : 'Test paper';
        return QuickNotificationItem(
          id: 'due-test-${t['id']}',
          title: l == 'tomorrow' ? 'Tomorrow test' : 'Upcoming test',
          message: '$title is scheduled $l',
          createdAt: t['test_date'] as String,
          link: '/student/test-papers',
          kind: 'test-due',
        );
      }(),
  ];
  final notifs = [
    for (final n in data.notifications)
      QuickNotificationItem(
        id: n['id'] as String,
        title: (n['title'] as String?) ?? '',
        message: n['message'] as String?,
        createdAt: (n['created_at'] as String?) ?? '',
        link: n['link'] as String?,
        kind: 'announcement',
        isRead: (n['read'] as bool?) ?? (n['is_read'] as bool?),
      ),
  ];
  final msgs = [
    for (final m in data.messages)
      QuickNotificationItem(
        id: 'msg-${m['id']}',
        // `sender:profiles!sender_id(full_name)` returns null under the current RLS policy, so do not
        // claim a sender we do not have. Remove this fallback once profiles are readable to students.
        title: (_map(m['sender'])?['full_name'] as String?)?.isNotEmpty == true ? 'Message from ${_map(m['sender'])!['full_name']}' : 'New message',
        message: m['text'] as String?,
        createdAt: (m['created_at'] as String?) ?? '',
        link: '/student/chat',
        kind: 'message',
        isRead: m['is_read'] as bool?,
      ),
  ];
  // Parse each timestamp once, not twice per comparison.
  final quick = [
    for (final e in [for (final q in [...due, ...notifs, ...msgs]) (t: _jsTime(q.createdAt), q: q)]..sort((a, b) => b.t - a.t)) e.q,
  ];

  final nextHw = upcomingHw.firstOrNull;
  final nextTest = data.upcomingTests.firstOrNull;
  _UpcomingTask? upcomingTask;
  if (nextHw != null && (nextTest == null || _dueSortKey(nextHw['due_date'] as String) <= _dueSortKey(nextTest['test_date'] as String))) {
    upcomingTask = _UpcomingTask((nextHw['title'] as String?)?.isNotEmpty == true ? nextHw['title'] as String : 'Homework', getDueLabel(nextHw['due_date'] as String), _TaskKind.homework);
  } else if (nextTest != null) {
    upcomingTask = _UpcomingTask((nextTest['title'] as String?)?.isNotEmpty == true ? nextTest['title'] as String : 'Test paper', getDueLabel(nextTest['test_date'] as String), _TaskKind.test);
  }
  final unread = data.notifications.where((n) => !((n['read'] as bool?) ?? (n['is_read'] as bool?) ?? false)).length + data.messages.where((m) => (m['is_read'] as bool?) != true).length;
  return _Derived(quick, upcomingTask, unread);
}

class StudentDashboardScreen extends HookConsumerWidget {
  const StudentDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider);
    final profile = ref.watch(profileProvider);
    final uid = profile?.id ?? '';
    final data = useAsyncData<_DashboardData>(
      () => uid.isEmpty ? Completer<_DashboardData>().future : _loadDashboard(uid),
      cacheKey: uid.isEmpty ? null : 'student-dashboard:$uid',
      keys: [uid],
      decode: (j) => _DashboardData.fromJson(Map<String, dynamic>.from(j as Map)),
      encode: (v) => v.toJson(),
    );
    final d = data.data;
    final derived = useMemoized(() => d == null ? null : _derive(d), [d]);
    final layout = useLayout();

    // Prewarm key student destinations in background so navigating to Progress Insights,
    // AI Answer Check, or Payments opens instantly on frame 1 without disk reads or skeleton flashes.
    useEffect(() {
      if (uid.isEmpty) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        warmMemoryCache('student-payments:$uid');
        warmMemoryCache('learning-insights:$uid');
        warmMemoryCache('ai-answer-checks:$uid');
      });
      return null;
    }, [uid]);

    final hour = getISTDateParts(DateTime.now()).hour;
    final greeting = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening';
    final name = profile?.fullName?.trim();
    final firstName = (name != null && name.isNotEmpty ? name : 'Student').split(' ')[0];

    final indigoSoft = isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50]!;
    final timingPill = () {
      final t = d?.timing;
      if (t == null) return (label: 'Tuition Schedule', badge: 'Regular Batch', text: 'Standard Hours', icon: LucideIcons.moon, color: Palette.indigo[500]!, soft: indigoSoft);
      if (t.isHoliday) {
        return (
          label: 'Holiday Today',
          badge: 'No Class',
          text: (t.holidayReason?.trim().isNotEmpty == true ? t.holidayReason : null) ?? 'Tuition Closed',
          icon: LucideIcons.treePalm,
          color: Palette.rose[500]!,
          soft: isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : Palette.rose[50]!,
        );
      }
      if (t.morningStartTime?.isNotEmpty == true) {
        return (
          label: 'Morning Tuition',
          badge: 'Morning',
          text: formatTimeRange(t.morningStartTime, t.morningEndTime),
          icon: LucideIcons.sun,
          color: Palette.amber[500]!,
          soft: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[50]!,
        );
      }
      if (t.eveningStartTime?.isNotEmpty == true) {
        return (label: 'Evening Tuition', badge: 'Evening', text: formatTimeRange(t.eveningStartTime, t.eveningEndTime), icon: LucideIcons.moon, color: Palette.indigo[500]!, soft: indigoSoft);
      }
      return (label: 'Tuition Hours', badge: 'Regular', text: formatTimeRange(t.morningStartTime, t.eveningEndTime), icon: LucideIcons.moon, color: Palette.indigo[500]!, soft: indigoSoft);
    }();

    final taskPill = () {
      final u = derived?.upcomingTask;
      if (u != null) {
        return (
          label: u.kind == _TaskKind.test ? 'Upcoming Exam' : 'Due Homework',
          badge: u.kind == _TaskKind.test ? 'Exam' : 'Assignment',
          text: '${u.title} (${u.dueLabel})',
          homework: u.kind != _TaskKind.test,
          badgeTone: u.kind == _TaskKind.test ? BadgeTone.indigo : BadgeTone.warning,
        );
      }
      final pending = d?.pendingHomeworkCount ?? 0;
      if (pending > 0) {
        return (label: 'Pending Tasks', badge: 'Action Needed', text: '$pending homework task${pending == 1 ? '' : 's'} pending', homework: true, badgeTone: BadgeTone.warning);
      }
      return (label: 'Scheduled Tasks', badge: 'All clear', text: 'All caught up! 🎉', homework: true, badgeTone: BadgeTone.success);
    }();

    void goTask() => taskPill.homework ? context.go('/student/homework') : context.push('/student/test-papers');

    final rate = d?.attendanceRate ?? 0;
    final avg = d?.avgScore ?? 0;
    final indigo = Palette.indigo[isDark ? 400 : 600]!;
    final emerald = Palette.emerald[isDark ? 400 : 600]!;
    final unreadCount = derived?.unread ?? 0;
    final greetingIcon = hour < 12 ? LucideIcons.sun : hour < 17 ? LucideIcons.sun : LucideIcons.moon;

    return AppScreen(
      onRefresh: data.refresh,
      refreshing: data.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          // Hero card with ambient lighting and refined typography
          Reveal(
            child: RepaintBoundary(
              child: AppCard(
              padded: false,
              radius: BorderRadius.circular(Radii.xxl),
              child: Stack(
                children: [
                  AmbientOrb(top: -40, right: -40, size: 170, color: Palette.indigo[500]!, opacity: isDark ? 0.16 : 0.09),
                  AmbientOrb(bottom: -40, left: -40, size: 150, color: Palette.blue[500]!, opacity: isDark ? 0.14 : 0.07),
                  Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Top bar: date pill + streak badge + live notification button
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: Spacing.sm,
                          runSpacing: Spacing.sm,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: Spacing.xs,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color.fromRGBO(15, 23, 42, 0.6) : const Color.fromRGBO(255, 255, 255, 0.85),
                                    borderRadius: BorderRadius.circular(Radii.full),
                                    border: Border.all(color: c.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 5,
                                    children: [
                                      Icon(LucideIcons.calendarDays, size: 13, color: indigo),
                                      AppText(formatDisplayDateIST(DateTime.now(), 'EEE, d MMM'), variant: TextVariant.small, fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5.5),
                                  decoration: BoxDecoration(
                                    color: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50],
                                    borderRadius: BorderRadius.circular(Radii.full),
                                    border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 4,
                                    children: [
                                      Icon(LucideIcons.zap, size: 12, color: Palette.amber[500]),
                                      AppText('Active Learner', variant: TextVariant.small, color: Palette.amber[isDark ? 300 : 800], fontWeight: FontWeight.w800, fontSize: 11, maxLines: 1),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Semantics(
                              button: true,
                              label: 'Notifications',
                              child: Tap(
                                onTap: () => context.pushShared('notifications'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
                                  decoration: BoxDecoration(
                                    color: unreadCount > 0
                                        ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50])
                                        : (isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : Palette.emerald[50]),
                                    borderRadius: BorderRadius.circular(Radii.full),
                                    border: Border.all(
                                      color: unreadCount > 0
                                          ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.4) : Palette.indigo[200]!)
                                          : (isDark ? const Color.fromRGBO(16, 185, 129, 0.35) : Palette.emerald[200]!),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 6,
                                    children: [
                                      Container(width: 7, height: 7, decoration: BoxDecoration(color: unreadCount > 0 ? Palette.indigo[500] : Palette.emerald[500], borderRadius: BorderRadius.circular(4))),
                                      Icon(LucideIcons.bell, size: 13, color: unreadCount > 0 ? indigo : emerald),
                                      AppText(unreadCount > 0 ? '$unreadCount New Alerts' : 'Alerts Active', variant: TextVariant.small, color: unreadCount > 0 ? indigo : emerald, fontWeight: FontWeight.w700, fontSize: 11, maxLines: 1),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),

                        // Profile identity & welcome greeting
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.md),
                          child: Row(
                            spacing: Spacing.md,
                            children: [
                              Semantics(
                                button: true,
                                label: 'Profile',
                                child: Tap(
                                  onTap: () => context.pushShared('profile'),
                                  child: SizedBox(
                                    width: 58,
                                    height: 58,
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Avatar(name: profile?.fullName, email: profile?.email ?? '', url: profile?.avatarUrl, size: 56),
                                        Positioned(
                                          right: -1,
                                          bottom: -1,
                                          child: Container(
                                            width: 15,
                                            height: 15,
                                            decoration: BoxDecoration(color: Palette.emerald[500], borderRadius: BorderRadius.circular(8), border: Border.all(color: c.card, width: 2.5)),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      spacing: 4,
                                      children: [
                                        Icon(greetingIcon, size: 13, color: hour < 17 ? Palette.amber[500] : Palette.indigo[400]),
                                        AppText('${greeting.toUpperCase()},', variant: TextVariant.small, color: indigo, fontWeight: FontWeight.w800, fontSize: 11, style: const TextStyle(letterSpacing: 1.2)),
                                      ],
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text.rich(
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        TextSpan(
                                          text: 'Welcome back, ',
                                          style: textStyleFor(TextVariant.body, c).copyWith(fontSize: 21, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: c.foreground),
                                          children: [
                                            TextSpan(text: firstName, style: TextStyle(color: indigo, fontWeight: FontWeight.w900)),
                                            const TextSpan(text: '! 👋'),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Dual status hero pills
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.lg),
                          child: Builder(builder: (_) {
                            final pills = [
                              _HeroPill(
                                onTap: () => context.push('/student/calendar'),
                                icon: timingPill.icon,
                                accent: timingPill.color,
                                soft: timingPill.soft,
                                label: timingPill.label,
                                badge: timingPill.badge,
                                badgeTone: BadgeTone.indigo,
                                text: timingPill.text,
                              ),
                              _HeroPill(
                                onTap: goTask,
                                icon: LucideIcons.bookOpen,
                                accent: Palette.violet[isDark ? 400 : 600]!,
                                soft: isDark ? const Color.fromRGBO(139, 92, 246, 0.18) : Palette.violet[50]!,
                                label: taskPill.label,
                                badge: taskPill.badge,
                                badgeTone: taskPill.badgeTone,
                                text: taskPill.text,
                              ),
                            ];
                            return (layout.isSmall || layout.width < 460)
                                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: pills)
                                : Row(spacing: Spacing.sm, children: [for (final p in pills) Expanded(child: p)]);
                          }),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

          if (data.loading && d == null)
            const SkeletonList(count: 4)
          else if (data.error != null && d == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else if (d != null) ...[
            // Stat tiles: 4-card grid with responsive metric cards
            Reveal(
              delay: 60,
              child: RepaintBoundary(
                child: StatGrid(
                  children: [
                    _Tile(
                      title: 'Enrolled Batches',
                      value: d.enrolledCount,
                      trend: '+${d.enrolledCount} active batches',
                      color: Palette.blue[500]!,
                      icon: LucideIcons.users,
                      badge: 'Active',
                      badgeTone: BadgeTone.primary,
                    ),
                    _Tile(
                      title: 'Attendance Rate',
                      value: rate,
                      suffix: '%',
                      trend: '${d.present}/${d.attendanceTotal} sessions attended',
                      color: rate >= 75 ? Palette.emerald[500]! : Palette.amber[500]!,
                      icon: LucideIcons.clipboardCheck,
                      badge: rate >= 75 ? 'Target Met' : 'Needs Focus',
                      badgeTone: rate >= 75 ? BadgeTone.success : BadgeTone.warning,
                      onTap: () => context.push('/student/attendance'),
                    ),
                    _Tile(
                      title: 'Pending Homework',
                      value: d.pendingHomeworkCount,
                      trend: d.pendingHomeworkCount > 0 ? 'Submit soon!' : 'All caught up! 🎉',
                      color: d.pendingHomeworkCount > 0 ? Palette.amber[500]! : Palette.emerald[500]!,
                      icon: LucideIcons.bookOpen,
                      badge: d.pendingHomeworkCount > 0 ? '${d.pendingHomeworkCount} Due' : 'Cleared',
                      badgeTone: d.pendingHomeworkCount > 0 ? BadgeTone.warning : BadgeTone.success,
                      onTap: () => context.go('/student/homework'),
                    ),
                    _Tile(
                      title: 'Average Score',
                      value: avg,
                      suffix: '%',
                      trend: d.marksCount > 0 ? '${d.marksCount} tests evaluated' : 'No tests yet',
                      color: avg >= 75 ? Palette.emerald[500]! : avg >= 60 ? Palette.blue[500]! : Palette.rose[500]!,
                      icon: LucideIcons.trophy,
                      badge: avg >= 85 ? 'Grade A+' : avg >= 70 ? 'Grade A' : avg >= 55 ? 'Grade B' : 'Review',
                      badgeTone: avg >= 70 ? BadgeTone.indigo : BadgeTone.warning,
                      onTap: () => context.go('/student/results'),
                    ),
                  ],
                ),
              ),
            ),

            // Today's tuition schedule widget
            Reveal(
              delay: 120,
              child: RepaintBoundary(
                child: TodayTuitionScheduleWidget(timing: d.timing, role: UserRole.student, onManage: () => context.push('/student/calendar')),
              ),
            ),
            const StudentProgressCard(),
            FeatureShortcuts(title: 'Study smarter', items: [
              (label: 'Live Classes', sub: 'Join live & recordings', icon: LucideIcons.video, color: Palette.rose[500]!, path: '/student/live'),
              (label: 'Mock Tests', sub: 'Timed, with rank', icon: LucideIcons.timer, color: Palette.cyan[600]!, path: '/student/mock-tests'),
              (label: 'AI Answer Check', sub: 'Photo your answer', icon: LucideIcons.sparkles, color: Palette.violet[600]!, path: '/student/ai-feedback'),
              (label: 'My Progress', sub: 'Strengths & weak chapters', icon: LucideIcons.chartLine, color: Palette.indigo[600]!, path: '/student/insights'),
              (label: 'Streak & Rewards', sub: 'Points & rewards store', icon: LucideIcons.flame, color: Palette.amber[600]!, path: '/student/rewards'),
            ]),

            // Quick actions with 6 comprehensive shortcuts
            Reveal(
              delay: 180,
              child: _SectionCard(
                title: 'Quick Actions',
                accent: indigo,
                right: const AppBadge(label: '6 Shortcuts', tone: BadgeTone.indigo),
                child: Column(
                  spacing: Spacing.md,
                  children: [
                    Row(
                      spacing: Spacing.md,
                      children: [
                        Expanded(
                          child: _Action(
                            onTap: () => context.push('/student/attendance'),
                            label: 'Attendance',
                            icon: LucideIcons.calendarCheck2,
                            color: Palette.emerald[500]!,
                            soft: isDark ? const Color.fromRGBO(16, 185, 129, 0.08) : const Color(0xFFF6FCF8),
                            border: isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[200]!,
                            ringColor: isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[100]!,
                            badge: '$rate%',
                            badgeTone: rate >= 75 ? BadgeTone.success : BadgeTone.warning,
                          ),
                        ),
                        Expanded(
                          child: _Action(
                            onTap: () => context.go('/student/homework'),
                            label: 'Homework',
                            icon: LucideIcons.bookOpen,
                            color: Palette.amber[500]!,
                            soft: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : const Color(0xFFFFFDF7),
                            border: isDark ? const Color.fromRGBO(245, 158, 11, 0.25) : Palette.amber[200]!,
                            ringColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : Palette.amber[100]!,
                            badge: d.pendingHomeworkCount > 0 ? '${d.pendingHomeworkCount} Due' : 'All Clear',
                            badgeTone: d.pendingHomeworkCount > 0 ? BadgeTone.warning : BadgeTone.success,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      spacing: Spacing.md,
                      children: [
                        Expanded(
                          child: _Action(
                            onTap: () => context.push('/student/quizzes'),
                            label: 'Quizzes',
                            icon: LucideIcons.listChecks,
                            color: Palette.violet[600]!,
                            soft: isDark ? const Color.fromRGBO(139, 92, 246, 0.08) : const Color(0xFFFAF8FF),
                            border: isDark ? const Color.fromRGBO(139, 92, 246, 0.25) : Palette.violet[200]!,
                            ringColor: isDark ? const Color.fromRGBO(139, 92, 246, 0.18) : Palette.violet[100]!,
                            badge: 'Timed MCQ',
                            badgeTone: BadgeTone.violet,
                          ),
                        ),
                        Expanded(
                          child: _Action(
                            onTap: () => context.pushShared('doubts'),
                            label: 'Ask a Doubt',
                            icon: LucideIcons.messageCircleQuestionMark,
                            color: Palette.teal[600]!,
                            soft: isDark ? const Color.fromRGBO(20, 184, 166, 0.08) : const Color(0xFFF5FDFB),
                            border: isDark ? const Color.fromRGBO(20, 184, 166, 0.25) : Palette.teal[200]!,
                            ringColor: isDark ? const Color.fromRGBO(20, 184, 166, 0.18) : Palette.teal[100]!,
                            badge: 'Tutor Replies',
                            badgeTone: BadgeTone.info,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      spacing: Spacing.md,
                      children: [
                        Expanded(
                          child: _Action(
                            onTap: () => context.push('/student/payments'),
                            label: 'Fee Status',
                            icon: LucideIcons.receiptText,
                            color: Palette.indigo[600]!,
                            soft: isDark ? const Color.fromRGBO(99, 102, 241, 0.08) : const Color(0xFFF8F9FF),
                            border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!,
                            ringColor: isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[100]!,
                            badge: 'Receipts',
                            badgeTone: BadgeTone.indigo,
                          ),
                        ),
                        Expanded(
                          child: _Action(
                            onTap: () => context.push('/student/test-papers'),
                            label: 'Test Papers',
                            icon: LucideIcons.fileText,
                            color: Palette.cyan[600]!,
                            soft: isDark ? const Color.fromRGBO(6, 182, 212, 0.08) : const Color(0xFFF0FDFF),
                            border: isDark ? const Color.fromRGBO(6, 182, 212, 0.25) : Palette.cyan[200]!,
                            ringColor: isDark ? const Color.fromRGBO(6, 182, 212, 0.18) : Palette.cyan[100]!,
                            badge: 'Practice',
                            badgeTone: BadgeTone.info,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Today's classes
            Reveal(
              delay: 240,
              child: _SectionCard(
                title: d.todayClasses.isNotEmpty ? "Today's Classes (${d.todayClasses.length})" : "Today's Classes",
                accent: Palette.emerald[500]!,
                right: d.todayClasses.isNotEmpty
                    ? Tap(
                        onTap: () => context.push('/student/calendar'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            AppText('Full Schedule', variant: TextVariant.small, color: emerald, fontWeight: FontWeight.w700),
                            Icon(LucideIcons.arrowRight, size: 13, color: emerald),
                          ],
                        ),
                      )
                    : null,
                child: d.todayClasses.isNotEmpty
                    ? Column(
                        spacing: Spacing.sm,
                        children: [
                          for (final cls in d.todayClasses)
                            () {
                              final sub = (cls['subject'] as String?) ?? '';
                              final st = getSubjectTheme(sub, isDark);
                              return Container(
                                key: ValueKey(cls['id']),
                                padding: const EdgeInsets.all(Spacing.md),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color.fromRGBO(16, 185, 129, 0.06) : const Color(0xFFF7FCF9),
                                  borderRadius: BorderRadius.circular(Radii.xl),
                                  border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.25) : Palette.emerald[200]!),
                                  boxShadow: perf.shadows ? Shadows.card : null,
                                ),
                                child: Row(
                                  spacing: Spacing.md,
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100],
                                        borderRadius: BorderRadius.circular(14),
                                        boxShadow: Shadows.card,
                                      ),
                                      child: Icon(LucideIcons.graduationCap, size: 22, color: emerald),
                                    ),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        spacing: 3,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: AppText((cls['name'] as String?) ?? '', variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 1),
                                              ),
                                              if (sub.isNotEmpty)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                  decoration: BoxDecoration(color: st.bg, borderRadius: BorderRadius.circular(Radii.full), border: Border.all(color: st.border)),
                                                  child: AppText(sub, fontSize: 10, fontWeight: FontWeight.w800, color: st.text, maxLines: 1),
                                                ),
                                            ],
                                          ),
                                          Row(
                                            spacing: 5,
                                            children: [
                                              Icon(LucideIcons.clock, size: 12, color: c.mutedForeground),
                                              AppText(cls['schedule_time'] as String? ?? 'Time TBD', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                              if ((_map(cls['tutor'])?['full_name'] as String?)?.isNotEmpty == true) ...[
                                                const AppText('•', variant: TextVariant.small, tone: TextTone.muted),
                                                Flexible(
                                                  child: AppText('with ${_map(cls['tutor'])!['full_name']}', variant: TextVariant.small, color: emerald, fontWeight: FontWeight.w700, maxLines: 1),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }(),
                        ],
                      )
                    : Padding(
                        padding: const EdgeInsets.symmetric(vertical: Spacing.xl, horizontal: Spacing.md),
                        child: Column(
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50],
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!),
                                boxShadow: Shadows.card,
                              ),
                              child: Icon(LucideIcons.calendarDays, size: 28, color: emerald),
                            ),
                            const Padding(
                              padding: EdgeInsets.only(top: Spacing.md),
                              child: AppText('No Classes Scheduled Today', variant: TextVariant.heading, textAlign: TextAlign.center, fontSize: 17, fontWeight: FontWeight.w800),
                            ),
                            const Padding(
                              padding: EdgeInsets.only(top: 4, bottom: Spacing.lg),
                              child: AppText('You are all clear! Great time to revise topics or take a timed practice quiz.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                            ),
                            AppButton(
                              title: 'Practice Quizzes & MCQs',
                              size: ButtonSize.sm,
                              color: Palette.violet[600],
                              icon: const Icon(LucideIcons.listChecks, size: 14, color: Palette.white),
                              onPressed: () => context.push('/student/quizzes'),
                            ),
                          ],
                        ),
                      ),
              ),
            ),

            // Quick notifications panel
            Reveal(
              delay: 300,
              child: _SectionCard(
                title: 'Quick Notifications',
                accent: indigo,
                right: AppBadge(label: '${derived?.quick.length ?? 0} items', tone: BadgeTone.indigo),
                child: QuickNotificationsPanel(items: derived?.quick ?? const []),
              ),
            ),

            // Performance summary
            if (d.attendanceTotal > 0 || d.marksCount > 0)
              Reveal(
                delay: 360,
                child: _SectionCard(
                  title: 'Academic Performance',
                  accent: Palette.purple[500]!,
                  right: Tap(
                    onTap: () => context.go('/student/results'),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        AppText('Detailed Report', variant: TextVariant.small, color: Palette.purple[isDark ? 400 : 600], fontWeight: FontWeight.w700),
                        Icon(LucideIcons.arrowRight, size: 13, color: Palette.purple[isDark ? 400 : 600]),
                      ],
                    ),
                  ),
                  child: Column(
                    spacing: Spacing.md,
                    children: [
                      _Progress(label: 'Attendance Rate', value: rate, color: rate >= 75 ? Palette.emerald[500]! : Palette.amber[500]!),
                      _Progress(label: 'Average Score', value: avg, color: avg >= 75 ? Palette.emerald[500]! : avg >= 60 ? Palette.blue[500]! : Palette.rose[500]!),
                      Builder(builder: (_) {
                        final good = rate >= 75 && avg >= 60;
                        final needsScoreFocus = rate >= 75 && avg < 60;
                        final message = good
                            ? 'Academic Excellence: Outstanding consistency and test performance! Keep up the brilliant momentum! 🌟'
                            : needsScoreFocus
                                ? 'Growth Mindset: Great attendance record! Focus on reviewing test answers and asking doubts to boost your scores. 📈'
                                : 'Attendance Priority: Regular attendance is key to mastering subjects. Aim to attend every upcoming class! 💪';
                        final bannerBg = good
                            ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50])
                            : needsScoreFocus
                                ? (isDark ? const Color.fromRGBO(59, 130, 246, 0.15) : Palette.blue[50])
                                : (isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50]);
                        final bannerBorder = good
                            ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!)
                            : needsScoreFocus
                                ? (isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!)
                                : (isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!);
                        final bannerColor = good
                            ? (isDark ? Palette.emerald[300]! : Palette.emerald[800]!)
                            : needsScoreFocus
                                ? (isDark ? Palette.blue[300]! : Palette.blue[800]!)
                                : (isDark ? Palette.amber[300]! : Palette.amber[800]!);
                        final bannerIcon = good
                            ? LucideIcons.award
                            : needsScoreFocus
                                ? LucideIcons.trendingUp
                                : LucideIcons.target;

                        return Container(
                          padding: const EdgeInsets.all(Spacing.md),
                          decoration: BoxDecoration(
                            color: bannerBg,
                            borderRadius: BorderRadius.circular(Radii.xl),
                            border: Border.all(color: bannerBorder),
                          ),
                          child: Row(
                            spacing: Spacing.sm,
                            children: [
                              Icon(bannerIcon, size: 20, color: bannerColor),
                              Expanded(
                                child: AppText(
                                  message,
                                  variant: TextVariant.label,
                                  fontWeight: FontWeight.w700,
                                  color: bannerColor,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Card with left accent bar heading + full-width divider (web dashboard section style).
class _SectionCard extends ConsumerWidget {
  final String title;
  final Color accent;
  final Widget? right;
  final Widget child;
  const _SectionCard({required this.title, required this.accent, this.right, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return RepaintBoundary(
      child: AppCard(
        padded: false,
        radius: BorderRadius.circular(Radii.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
              // Badge drops under the title when both cannot share the line (320 dp / large text).
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: Spacing.md,
                runSpacing: Spacing.xs,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: Spacing.md,
                    children: [
                      Container(width: 5, height: 22, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3))),
                      Flexible(child: AppText(title, variant: TextVariant.heading, fontWeight: FontWeight.w800, maxLines: 1, style: const TextStyle(letterSpacing: -0.2))),
                    ],
                  ),
                  ?right,
                ],
              ),
            ),
            Padding(padding: const EdgeInsets.all(Spacing.lg), child: child),
          ],
        ),
      ),
    );
  }
}

class _HeroPill extends ConsumerWidget {
  final VoidCallback onTap;
  final IconData icon;
  final Color accent, soft;
  final String label, badge, text;
  final BadgeTone badgeTone;
  const _HeroPill({
    required this.onTap,
    required this.icon,
    required this.accent,
    required this.soft,
    required this.label,
    required this.badge,
    required this.badgeTone,
    required this.text,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final b = badgeColors(badgeTone, isDark);
    return Semantics(
      button: true,
      child: Tap(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 66),
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isDark ? c.surface : c.card,
            borderRadius: BorderRadius.circular(Radii.xl),
            border: Border.all(color: isDark ? accent.withValues(alpha: 0.25) : c.cardBorder),
            boxShadow: Shadows.card,
          ),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: isDark ? 0.35 : 0.2)),
                  boxShadow: Shadows.card,
                ),
                child: Icon(icon, size: 17, color: accent),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: AppText(
                            label.toUpperCase(),
                            variant: TextVariant.small,
                            tone: TextTone.muted,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            style: const TextStyle(letterSpacing: 0.5),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: b.bg, borderRadius: BorderRadius.circular(Radii.full)),
                          child: AppText(badge, fontSize: 9, fontWeight: FontWeight.w800, color: b.fg, maxLines: 1),
                        ),
                      ],
                    ),
                    AppText(
                      text,
                      variant: TextVariant.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ],
                ),
              ),
              Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tile extends HookConsumerWidget {
  final String title;
  final int value;
  final String suffix;
  final String trend;
  final Color color;
  final IconData icon;
  final String? badge;
  final BadgeTone? badgeTone;
  final VoidCallback? onTap;
  const _Tile({
    required this.title,
    required this.value,
    this.suffix = '',
    required this.trend,
    required this.color,
    required this.icon,
    this.badge,
    this.badgeTone,
    this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final b = badgeTone != null ? badgeColors(badgeTone!, isDark) : null;
    final inner = RepaintBoundary(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.xxl),
          border: Border.all(color: c.cardBorder),
          boxShadow: shadows ? Shadows.card : null,
        ),
        child: Stack(
          children: [
            AmbientOrb(top: -30, right: -30, size: 95, color: color, opacity: isDark ? 0.16 : 0.08),
            Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: isDark ? 0.22 : 0.12),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(color: color.withValues(alpha: isDark ? 0.4 : 0.25)),
                          boxShadow: shadows ? Shadows.card : null,
                        ),
                        child: Icon(icon, size: 18, color: color),
                      ),
                      if (badge != null && b != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: b.bg,
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: b.fg.withValues(alpha: 0.25)),
                          ),
                          child: AppText(badge!, fontSize: 9, fontWeight: FontWeight.w800, color: b.fg, maxLines: 1),
                        ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.md),
                    child: _CountText(value: value, suffix: suffix, color: c.foreground),
                  ),
                  AppText(title, variant: TextVariant.caption, tone: TextTone.muted, fontWeight: FontWeight.w600, maxLines: 1),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      spacing: 4,
                      children: [
                        Icon(LucideIcons.trendingUp, size: 12, color: color),
                        Flexible(
                          child: AppText(
                            trend,
                            variant: TextVariant.small,
                            color: isDark ? color.withValues(alpha: 0.9) : color,
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return onTap != null ? Semantics(button: true, child: Tap(onTap: onTap, child: inner)) : inner;
  }
}

class _CountText extends HookConsumerWidget {
  final int value;
  final String suffix;
  final Color color;
  const _CountText({required this.value, required this.suffix, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppText(
        '${useCountUp(value)}$suffix',
        fontSize: 28,
        fontWeight: FontWeight.w900,
        color: color,
        style: const TextStyle(letterSpacing: -0.5),
      );
}

class _Action extends ConsumerWidget {
  final VoidCallback onTap;
  final String label;
  final IconData icon;
  final Color color, soft, border, ringColor;
  final String badge;
  final BadgeTone badgeTone;
  const _Action({
    required this.onTap,
    required this.label,
    required this.icon,
    required this.color,
    required this.soft,
    required this.border,
    required this.ringColor,
    required this.badge,
    required this.badgeTone,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final b = badgeColors(badgeTone, isDark);
    return Semantics(
      button: true,
      label: '$label, $badge',
      child: Tap(
        onTap: onTap,
        child: Container(
          clipBehavior: Clip.antiAlias,
          constraints: const BoxConstraints(minHeight: 126),
          decoration: BoxDecoration(
            color: soft,
            borderRadius: BorderRadius.circular(Radii.xxl),
            border: Border.all(color: border),
            boxShadow: shadows ? Shadows.card : null,
          ),
          child: Stack(
            children: [
              AmbientOrb(top: -20, right: -20, size: 80, color: color, opacity: isDark ? 0.16 : 0.08),
              Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: BoxDecoration(
                            color: ringColor,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: border, width: 1.5),
                          ),
                          child: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(11), boxShadow: Shadows.raised),
                            child: Icon(icon, size: 20, color: Palette.white),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: b.bg,
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: b.fg.withValues(alpha: 0.25)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Container(width: 5, height: 5, decoration: BoxDecoration(color: b.fg, shape: BoxShape.circle)),
                              Flexible(child: AppText(badge, fontSize: 10, fontWeight: FontWeight.w800, color: b.fg, maxLines: 1)),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Spacing.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppText(
                        label,
                        variant: TextVariant.label,
                        maxLines: 1,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Palette.slate[100] : Palette.slate[900],
                        style: const TextStyle(letterSpacing: -0.2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Progress extends ConsumerWidget {
  final String label;
  final int value;
  final Color color;
  const _Progress({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      spacing: 6,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            AppText(label, variant: TextVariant.caption, fontWeight: FontWeight.w700),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(Radii.full),
                border: Border.all(color: color.withValues(alpha: 0.25)),
              ),
              child: AppText('$value%', variant: TextVariant.small, fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(Radii.full),
          child: Container(
            height: 9,
            width: double.infinity,
            color: c.muted,
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value.clamp(0, 100) / 100,
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(Radii.full),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
