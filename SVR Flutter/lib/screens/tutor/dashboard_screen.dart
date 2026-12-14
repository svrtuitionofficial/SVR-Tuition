import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart' show mergeSort;
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

import '../../auth/auth_provider.dart';
import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show formatDisplayDateIST, formatRupees, getDaysAgoIST, getISTDateParts, getStartOfWeekIST, getTodayIST;import '../../lib/payment_status.dart';
import '../../models/profile.dart';
import '../../models/tuition_timing.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../learning/dashboard_cards.dart' show SyllabusBehindCard;
import '../../ui/ui.dart';
import 'components/batch_message_sheet.dart';

typedef _Row = Map<String, dynamic>;

class _BatchLite {
  final String id, name, subject;
  final Object? schedule;
  final bool isActive;
  const _BatchLite({required this.id, required this.name, required this.subject, required this.schedule, required this.isActive});
  factory _BatchLite.fromJson(_Row j) => _BatchLite(id: (j['id'] ?? '').toString(), name: (j['name'] ?? '').toString(), subject: (j['subject'] ?? '').toString(), schedule: j['schedule'], isActive: j['is_active'] == true);
  _Row toJson() => {'id': id, 'name': name, 'subject': subject, 'schedule': schedule, 'is_active': isActive};
}

class _TodayBatch {
  final String id, name, subject, scheduleTime, batchId;
  const _TodayBatch({required this.id, required this.name, required this.subject, required this.scheduleTime, required this.batchId});
  factory _TodayBatch.fromJson(_Row j) => _TodayBatch(id: (j['id'] ?? '').toString(), name: (j['name'] ?? '').toString(), subject: (j['subject'] ?? '').toString(), scheduleTime: (j['scheduleTime'] ?? '').toString(), batchId: (j['batchId'] ?? '').toString());
  _Row toJson() => {'id': id, 'name': name, 'subject': subject, 'scheduleTime': scheduleTime, 'batchId': batchId};
}

class _Streak {
  final String name;
  final int days;
  const _Streak(this.name, this.days);
}

class _Dashboard {
  final List<_BatchLite> activeBatches;
  final int totalStudents, pendingReviews, weekAttendance, feeCollectedByMe, openDoubts;
  final TuitionTiming? todayTiming;
  final List<_TodayBatch> todayBatches;
  final List<String> feeDue;
  final List<_Streak> absentStreaks;
  const _Dashboard({required this.activeBatches, required this.totalStudents, required this.pendingReviews, required this.weekAttendance, required this.todayTiming, required this.todayBatches, required this.feeCollectedByMe, required this.feeDue, required this.absentStreaks, required this.openDoubts});

  _Row toJson() => {
        'activeBatches': activeBatches.map((b) => b.toJson()).toList(),
        'totalStudents': totalStudents,
        'pendingReviews': pendingReviews,
        'weekAttendance': weekAttendance,
        'todayTiming': todayTiming?.toJson(),
        'todayBatches': todayBatches.map((b) => b.toJson()).toList(),
        'feeCollectedByMe': feeCollectedByMe,
        'feeDue': feeDue,
        'absentStreaks': absentStreaks.map((s) => {'name': s.name, 'days': s.days}).toList(),
        'openDoubts': openDoubts,
      };

  factory _Dashboard.fromJson(_Row j) => _Dashboard(
        activeBatches: _maps(j['activeBatches']).map(_BatchLite.fromJson).toList(),
        totalStudents: (j['totalStudents'] as num?)?.toInt() ?? 0,
        pendingReviews: (j['pendingReviews'] as num?)?.toInt() ?? 0,
        weekAttendance: (j['weekAttendance'] as num?)?.toInt() ?? 0,
        todayTiming: j['todayTiming'] is Map ? TuitionTiming.fromJson(Map<String, dynamic>.from(j['todayTiming'] as Map)) : null,
        todayBatches: _maps(j['todayBatches']).map(_TodayBatch.fromJson).toList(),
        feeCollectedByMe: (j['feeCollectedByMe'] as num?)?.toInt() ?? 0,
        feeDue: ((j['feeDue'] as List?) ?? const []).map((e) => e.toString()).toList(),
        absentStreaks: _maps(j['absentStreaks']).map((s) => _Streak((s['name'] ?? 'Student').toString(), (s['days'] as num?)?.toInt() ?? 0)).toList(),
        openDoubts: (j['openDoubts'] as num?)?.toInt() ?? 0,
      );
}

List<_Row> _maps(Object? v) => ((v as List?) ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();

/// RN `const { data } = await query` never throws; a failed side query just reads as empty.
Future<T> _or<T>(Future<T> f, T fallback) => f.catchError((_) => fallback);

/// Minutes since midnight; [end] is null when the schedule names only a start.
typedef ScheduleSlot = ({int start, int? end});

// A clock time: "5", "5:30", "17.00", optionally followed by am/pm ("5 PM", "4:30p.m.").
final _clockRe = RegExp(r'(?<!\d)(\d{1,2})(?:[:.](\d{2}))?(?!\d)\s*(?:([ap])\.?m\b\.?)?', caseSensitive: false);

/// Parses a batch schedule `time` ('5:00 PM', '17:00', '5-6 PM', '4:30 PM - 5:30 PM'). A meridiem written once
/// applies to both ends ('5-6 PM', '11-1 PM' = 11 am to 1 pm). Bare numbers with neither a colon nor am/pm
/// ('Time TBD', '5-6') are too ambiguous to place on a timeline and return null.
ScheduleSlot? parseScheduleSlot(String text) {
  final ms = _clockRe.allMatches(text).take(2).toList();
  if (ms.isEmpty || !ms.any((m) => m[2] != null || m[3] != null)) return null;
  int? merOf(RegExpMatch m) => m[3] == null ? null : (m[3]!.toLowerCase() == 'p' ? 12 : 0);
  int? minutes(RegExpMatch m, int? mer) {
    final h = int.parse(m[1]!), min = m[2] == null ? 0 : int.parse(m[2]!);
    if (min > 59) return null;
    if (mer == null) return h > 23 ? null : h * 60 + min;
    return h < 1 || h > 12 ? null : (h % 12 + mer) * 60 + min;
  }

  final a = merOf(ms.first), b = ms.length > 1 ? merOf(ms[1]) : null;
  var start = minutes(ms.first, a ?? b);
  if (start == null) return null;
  if (ms.length == 1) return (start: start, end: null);
  var end = minutes(ms[1], b ?? a);
  if (end == null) return null;
  // The borrowed meridiem was wrong when it puts the class backwards ('11-1 PM', '11 AM - 1').
  if (end <= start && a == null && b != null && start >= 720) start -= 720;
  if (end <= start && b == null && a != null && end < 720) end += 720;
  return (start: start, end: end > start ? end : null);
}

/// Stable order by start time; unparseable times keep their relative order at the end.
List<({T item, ScheduleSlot? slot})> orderBySchedule<T>(Iterable<T> items, String Function(T) timeOf) {
  final rows = [for (final i in items) (item: i, slot: parseScheduleSlot(timeOf(i)))];
  mergeSort(rows, compare: (x, y) => x.slot == null ? (y.slot == null ? 0 : 1) : (y.slot == null ? -1 : x.slot!.start - y.slot!.start));
  return rows;
}

enum ClassState { done, now, next, later, tbd }

/// A class without an end time runs [defaultMinutes]. Only the first upcoming class is "next".
List<ClassState> classStates(List<ScheduleSlot?> sortedSlots, int nowMinutes, {int defaultMinutes = 60}) {
  var nextTaken = false;
  final out = <ClassState>[];
  for (final s in sortedSlots) {
    if (s == null) {
      out.add(ClassState.tbd);
    } else if (nowMinutes >= (s.end ?? s.start + defaultMinutes)) {
      out.add(ClassState.done);
    } else if (nowMinutes >= s.start) {
      out.add(ClassState.now);
    } else {
      out.add(nextTaken ? ClassState.later : ClassState.next);
      nextTaken = true;
    }
  }
  return out;
}

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

class _Action {
  final String title, description;
  final IconData icon;
  final Color color;
  final VoidCallback onPress;
  const _Action(this.title, this.description, this.icon, this.color, this.onPress);
}

/// Port of `src/screens/tutor/DashboardScreen.tsx` (tab body; the shell supplies the AppHeader).
class TutorDashboardScreen extends HookConsumerWidget {
  const TutorDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profile = ref.watch(profileProvider)!;
    final toast = ref.read(toastProvider);
    final uid = profile.id;
    final tutor = roleTheme[UserRole.tutor]!;

    final q = useAsyncData<_Dashboard>(
      () async {
        final todayIso = getTodayIST();
        // Independent of the batch lookups: in flight now, awaited at the end (they were three extra sequential
        // round trips behind the batch → roster → digest chain).
        final centreTimingF = _or<_Row?>(supabase.from('tuition_timings').select().eq('date', todayIso).isFilter('batch_id', null).maybeSingle(), null);
        // RLS scopes doubts to this tutor's batches; a missing table (migration not applied) just reads as 0.
        final openDoubtsF = _or<int>(supabase.from('doubts').count(CountOption.exact).eq('status', 'open'), 0);
        final linksRaw = await supabase.from('batch_tutors').select('batch_id, is_primary, batches:batch_id(id, name, subject, schedule, is_active)').eq('tutor_id', uid);
        final links = linksRaw.map((l) {
          final raw = l['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
          return (batchId: (l['batch_id'] ?? '').toString(), batch: b == null ? null : _BatchLite.fromJson(Map<String, dynamic>.from(b)));
        }).toList();
        final activeLinks = links.where((l) => l.batch?.isActive == true).toList();
        final batchIds = activeLinks.map((l) => l.batchId).toSet().toList();
        var totalStudents = 0, pendingReviews = 0, weekAttendance = 0, feeCollectedByMe = 0;
        var feeDue = <String>[];
        final absentStreaks = <_Streak>[];
        if (batchIds.isNotEmpty) {
          final now = getISTDateParts(DateTime.now());
          final results = await Future.wait<Object?>([
            _or<List<_Row>>(supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true), const []),
            // limit(1): the exact count comes from the Content-Range header; without it every matching row was downloaded.
            // "Pending review" = no grade, same as the submissions screens: NULL or a legacy empty string.
            _or<int?>(supabase.from('homework_submissions').select('id, grade, homework:homework_id!inner(batch_id)').or('grade.is.null,grade.eq.').inFilter('homework.batch_id', batchIds).limit(1).count(CountOption.exact).then((r) => r.count), null),
            _or<int?>(supabase.from('attendance').select('id').inFilter('batch_id', batchIds).gte('date', getStartOfWeekIST()).limit(1).count(CountOption.exact).then((r) => r.count), null),
          ]);
          final enr = results[0] as List<_Row>;
          final studentIds = enr.map((r) => (r['student_id'] ?? '').toString()).toSet().toList();
          totalStudents = studentIds.length;
          pendingReviews = (results[1] as int?) ?? 0;
          weekAttendance = (results[2] as int?) ?? 0;
          if (studentIds.isNotEmpty) {
            // Digest inputs: this month's fees (tutor RLS policy) and last 3 weeks of attendance for absentee streaks.
            final r2 = await Future.wait<List<_Row>>([
              _or(supabase.from('payments').select('student_id, amount, status, paid_by').inFilter('student_id', studentIds).eq('month', now.month).eq('year', now.year), const []),
              _or(supabase.from('attendance').select('student_id, date, status').inFilter('batch_id', batchIds).gte('date', getDaysAgoIST(21)).order('date', ascending: false), const []),
              _or(supabase.from('profiles').select('id, full_name, email').inFilter('id', studentIds), const []),
            ]);
            final pay = r2[0], recent = r2[1], names = r2[2];
            final nameOf = {for (final p in names) (p['id'] ?? '').toString(): ((p['full_name'] as String?)?.isNotEmpty == true ? p['full_name'] as String : (p['email'] ?? '').toString())};
            final paidSet = <String>{};
            for (final p in pay) {
              if (!isPaidLikePaymentStatus(p['status'])) continue;
              paidSet.add((p['student_id'] ?? '').toString());
              if (p['paid_by'] == uid) feeCollectedByMe += (p['amount'] as num?)?.toInt() ?? 0;
            }
            feeDue = studentIds.where((id) => !paidSet.contains(id)).map((id) => nameOf[id] ?? 'Student').toList()..sort();
            // Leading run of 'absent' per student over their most recent class dates.
            final byStudent = <String, List<_Row>>{};
            for (final a in recent) {
              (byStudent[(a['student_id'] ?? '').toString()] ??= []).add(a);
            }
            for (final e in byStudent.entries) {
              final seen = <String>{};
              var days = 0;
              for (final r in e.value) {
                final d = (r['date'] ?? '').toString();
                if (seen.contains(d)) continue;
                seen.add(d);
                if (r['status'] == 'absent') {
                  days++;
                } else {
                  break;
                }
              }
              if (days >= 2) absentStreaks.add(_Streak(nameOf[e.key] ?? 'Student', days));
            }
            absentStreaks.sort((a, b) => b.days - a.days);
          }
        }
        // Centre-wide row first; a tutor whose centre has no general row but whose batch has its own
        // schedule was shown "Not Scheduled (Default)".
        var todayRaw = await centreTimingF;
        if (todayRaw == null && batchIds.isNotEmpty) {
          final own = await _or<List<_Row>>(supabase.from('tuition_timings').select().eq('date', todayIso).inFilter('batch_id', batchIds).limit(1), const []);
          todayRaw = own.firstOrNull;
        }
        final p = getISTDateParts(DateTime.now());
        final todayName = const ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][DateTime.utc(p.year, p.month, p.day, 12).weekday % 7];
        final todayBatches = <_TodayBatch>[];
        for (final l in activeLinks) {
          final b = l.batch;
          if (b == null) continue;
          final schedule = b.schedule is Map ? b.schedule as Map : const {};
          final days = (schedule['days'] is List ? schedule['days'] as List : const []).map((d) => d.toString().toLowerCase());
          if (!days.contains(todayName)) continue;
          final time = schedule['time'];
          todayBatches.add(_TodayBatch(id: b.id, name: b.name, subject: b.subject, scheduleTime: time is String && time.isNotEmpty ? time : 'Time TBD', batchId: l.batchId));
        }
        final openDoubts = await openDoubtsF;
        return _Dashboard(
          activeBatches: activeLinks.map((l) => l.batch!).toList(),
          totalStudents: totalStudents,
          pendingReviews: pendingReviews,
          weekAttendance: weekAttendance,
          todayTiming: todayRaw == null ? null : TuitionTiming.fromJson(todayRaw),
          todayBatches: todayBatches,
          feeCollectedByMe: feeCollectedByMe,
          feeDue: feeDue,
          absentStreaks: absentStreaks,
          openDoubts: openDoubts,
        );
      },
      cacheKey: 'tutor-dashboard:v3:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => _Dashboard.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    final data = q.data;
    final firstName = (profile.fullName ?? '').trim().isNotEmpty ? profile.fullName!.split(' ').first : 'Tutor';
    final activeBatches = data?.activeBatches ?? const <_BatchLite>[];
    final todayBatches = data?.todayBatches ?? const <_TodayBatch>[];
    final feeDue = data?.feeDue ?? const <String>[];
    final absentStreaks = data?.absentStreaks ?? const <_Streak>[];
    final feeCollectedByMe = data?.feeCollectedByMe ?? 0;
    final openDoubts = data?.openDoubts ?? 0;
    final pendingReviews = data?.pendingReviews ?? 0;
    final weekAttendance = data?.weekAttendance ?? 0;
    final totalStudents = data?.totalStudents ?? 0;
    final todayTiming = data?.todayTiming;

    final quickActions = <_Action>[
      _Action('Live Class', 'Start or schedule', LucideIcons.video, Palette.rose[600]!, () => context.push('/tutor/live')),
      _Action('AI Paper', 'Generate in seconds', LucideIcons.sparkles, Palette.violet[600]!, () => context.push('/tutor/ai-paper')),
      _Action('AI Grading', 'Photo to marks', LucideIcons.scanLine, Palette.indigo[600]!, () => context.push('/tutor/ai-grading')),
      _Action('Mock Tests', 'Timed, OMR style', LucideIcons.timer, Palette.cyan[600]!, () => context.push('/tutor/mock-tests')),
      _Action('Syllabus', 'Track coverage', LucideIcons.listTodo, Palette.emerald[600]!, () => context.push('/tutor/syllabus')),
      _Action('Topic Mastery', 'Weak chapters', LucideIcons.grid3x3, Palette.amber[600]!, () => context.push('/tutor/topic-mastery')),
      _Action('Messaging', 'Templates & schedule', LucideIcons.send, Palette.blue[600]!, () => context.push('/tutor/messaging')),
      _Action('My Payslips', 'Pay & classes', LucideIcons.receipt, Palette.teal[600]!, () => context.push('/tutor/payslips')),
      _Action('Tuition Timings', 'Daily Morning/Evening', LucideIcons.clock, Palette.emerald[600]!, () => context.push('/tutor/timings')),
      _Action('Attendance Register', 'Daily tracking', LucideIcons.clipboardCheck, Palette.blue[600]!, () => context.push('/tutor/attendance')),
      _Action('Collect Fees', 'Cash / GPay entry', LucideIcons.indianRupee, Palette.green[600]!, () => context.push('/tutor/fees')),
      _Action('Class Materials', 'Share notes & PDFs', LucideIcons.folderUp, Palette.teal[600]!, () => context.push('/tutor/materials')),
      _Action('Publish Test', 'Share assessments', LucideIcons.fileText, Palette.cyan[600]!, () => context.push('/tutor/test-papers/upload')),
      _Action('Review Homework', 'Grade submissions', LucideIcons.bookOpen, Palette.indigo[600]!, () => context.go('/tutor/homework')),
      _Action('Student Messages', 'Communication', LucideIcons.messageSquare, Palette.amber[600]!, () => context.go('/tutor/chat')),
      _Action('My Students', 'Who needs attention', LucideIcons.usersRound, Palette.rose[600]!, () => context.push('/tutor/students')),
      _Action('Report Cards', 'Monthly progress reports', LucideIcons.fileChartColumn, Palette.blue[600]!, () => context.push('/tutor/report-cards')),
      _Action('Broadcasts', 'Read receipts', LucideIcons.radioTower, Palette.orange[600]!, () => context.push('/tutor/broadcasts')),
      _Action('Quiz Builder', 'Publish timed quizzes', LucideIcons.listChecks, Palette.violet[600]!, () => context.push('/tutor/quiz-builder')),
      _Action('Doubt Desk', openDoubts != 0 ? '$openDoubts open' : 'Answer doubts', LucideIcons.messageCircleQuestionMark, Palette.teal[600]!, () => context.pushShared('doubts')),
      _Action('Message Batch', 'Batch broadcast', LucideIcons.megaphone, Palette.pink[600]!, () {
        if (activeBatches.isEmpty) {
          toast.error('No active batches found');
          return;
        }
        showBatchMessageSheet(context, batches: [for (final b in activeBatches) BatchLite(id: b.id, name: b.name)]);
      }),
    ];

    Widget classTile({required Color bg, required Color border, required List<Widget> children}) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.lg)),
          child: Row(spacing: Spacing.md, children: children),
        );

    Widget digestRow({required VoidCallback onTap, required String title, required String body, required AppBadge badge}) => Tap(
          onTap: onTap,
          scale: 1,
          child: Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [AppText(title, variant: TextVariant.label), AppText(body, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2)],
                  ),
                ),
                badge,
              ],
            ),
          ),
        );

    Widget metric(String value, String label) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.lg)),
            child: Column(children: [AppText(value, variant: TextVariant.title, style: _tabular), AppText(label, variant: TextVariant.small, tone: TextTone.muted)]),
          ),
        );

    String joinNames(List<String> names) => names.take(4).join(', ') + (names.length > 4 ? ' +${names.length - 4}' : '');

    return AppScreen(
      onRefresh: q.refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Container(
            padding: const EdgeInsets.all(Spacing.xl),
            decoration: BoxDecoration(color: tutor.primary, borderRadius: BorderRadius.circular(Radii.xxl)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.sm,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: Spacing.md,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: const Color.fromRGBO(255, 255, 255, 0.2), borderRadius: BorderRadius.circular(Radii.full)),
                        child: const Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [Icon(LucideIcons.sparkles, size: 12, color: Palette.white), Flexible(child: AppText('Tutor Operations Console', variant: TextVariant.small, tone: TextTone.inverse, maxLines: 1))]),
                      ),
                    ),
                    AppIconButton(label: 'Notifications', size: 40, onPressed: () => context.pushShared('notifications'), icon: const Icon(LucideIcons.bell, size: 20, color: Palette.white)),
                  ],
                ),
                AppText('Welcome back, $firstName', variant: TextVariant.title, tone: TextTone.inverse),
                // Phone landscape (~280 dp body): skip the tagline so the hero leaves room for today's classes.
                if (MediaQuery.sizeOf(context).height >= 500)
                  const AppText('Monitor your assigned batches, student activity, attendance logs, and pending reviews from a single workspace.', variant: TextVariant.caption, color: Color.fromRGBO(255, 255, 255, 0.85)),
              ],
            ),
          ),
          if (q.loading && data == null)
            const SkeletonList(count: 4)
          else if (q.error != null && data == null)
            ErrorState(error: q.error, onRetry: q.refetch)
          else if (data != null) ...Stagger.wrap(step: 40, [
            if (activeBatches.isEmpty)
              AppCard(
                borderColor: Palette.amber[200],
                color: isDark ? const Color.fromRGBO(245, 158, 11, 0.08) : Palette.amber[50],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('No active batches are linked to your tutor account.', variant: TextVariant.subheading, color: isDark ? Palette.amber[400] : Palette.amber[700]),
                    const Padding(padding: EdgeInsets.only(top: 4), child: AppText('Ask an admin to assign you through the linking center so students and classes appear here.', variant: TextVariant.caption, tone: TextTone.muted)),
                  ],
                ),
              )
            else
              _TodayTimeline(batches: todayBatches, pendingReviews: pendingReviews, openDoubts: openDoubts),
            // Bento: the two numbers a tutor acts on first get the large tiles; the rest stay in the grid.
            SizedBox(
              height: math.max(136.0, MediaQuery.textScalerOf(context).scale(104.0) + 32.0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Expanded(
                    child: _HeroStat(
                      label: "Today's Classes",
                      value: todayBatches.length,
                      icon: LucideIcons.clock,
                      tint: todayBatches.isNotEmpty ? Palette.indigo[600]! : Palette.slate[500]!,
                      sub: todayBatches.isNotEmpty ? 'Schedule in progress' : 'No classes scheduled',
                      onTap: () => context.push('/tutor/attendance'),
                    ),
                  ),
                  Expanded(
                    child: _HeroStat(
                      label: 'Pending Reviews',
                      value: pendingReviews,
                      icon: LucideIcons.fileText,
                      tint: pendingReviews > 0 ? Palette.rose[600]! : Palette.emerald[600]!,
                      sub: pendingReviews > 0 ? 'Needs attention' : 'All reviewed',
                      onTap: () => context.go('/tutor/homework'),
                    ),
                  ),
                ],
              ),
            ),
            StatGrid(children: [
              StatTile(label: 'My Batches', value: activeBatches.length, icon: Icon(LucideIcons.calendar, size: 20, color: Palette.slate[600]), color: Palette.slate[600], sub: '${todayBatches.length} today'),
              StatTile(label: 'Total Students', value: totalStudents, icon: Icon(LucideIcons.users, size: 20, color: tutor.primary), color: tutor.primary, sub: 'Across assigned batches'),
              StatTile(
                label: 'Fees Collected',
                value: formatRupees(feeCollectedByMe),
                icon: Icon(LucideIcons.indianRupee, size: 20, color: Palette.green[600]),
                color: Palette.green[600],
                sub: '${feeDue.length} student${feeDue.length == 1 ? '' : 's'} due this month',
                onTap: () => context.push('/tutor/fees'),
              ),
              StatTile(
                label: 'Open Doubts',
                value: openDoubts,
                icon: Icon(LucideIcons.messageCircleQuestionMark, size: 20, color: openDoubts != 0 ? Palette.teal[600] : Palette.slate[500]),
                color: openDoubts != 0 ? Palette.teal[600] : Palette.slate[500],
                sub: openDoubts != 0 ? 'Students waiting' : 'Queue clear',
                onTap: () => context.pushShared('doubts'),
              ),
            ]),
            TodayTuitionScheduleWidget(timing: todayTiming, role: UserRole.tutor, onManage: () => context.push('/tutor/timings')),
            const SyllabusBehindCard(),
            const AppText('Quick Actions', variant: TextVariant.heading),
            StatGrid(
              children: [
                for (final a in quickActions)
                  Tap(
                    onTap: a.onPress,
                    scale: 1,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 100),
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            margin: const EdgeInsets.only(bottom: 4),
                            decoration: BoxDecoration(color: a.color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                            child: Center(child: Icon(a.icon, size: 20, color: a.color)),
                          ),
                          AppText(a.title, variant: TextVariant.label, maxLines: 2),
                          AppText(a.description, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CardHeader(title: 'Pending Tasks', right: AppBadge(label: '$pendingReviews pending', tone: pendingReviews > 0 ? BadgeTone.destructive : BadgeTone.success)),
                  if (pendingReviews > 0)
                    classTile(
                      bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.1) : Palette.rose[50]!,
                      border: isDark ? const Color.fromRGBO(244, 63, 94, 0.35) : Palette.rose[200]!,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [AppText('$pendingReviews Homework Submissions', variant: TextVariant.subheading), const AppText('Waiting for your review', variant: TextVariant.caption, tone: TextTone.muted)],
                          ),
                        ),
                        AppButton(title: 'Review Now', size: ButtonSize.sm, color: Palette.rose[600], onPressed: () => context.go('/tutor/homework')),
                      ],
                    )
                  else
                    Row(
                      spacing: Spacing.md,
                      children: [
                        Icon(LucideIcons.circleCheck, size: 22, color: Palette.emerald[600]),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [AppText('All caught up!', variant: TextVariant.subheading), AppText('No pending reviews right now.', variant: TextVariant.caption, tone: TextTone.muted)],
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CardHeader(
                    title: "This Week's Digest",
                    subtitle: 'What needs a nudge',
                    right: Icon(LucideIcons.triangleAlert, size: 18, color: absentStreaks.isNotEmpty || feeDue.isNotEmpty || pendingReviews != 0 ? Palette.amber[600] : c.mutedForeground),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      digestRow(
                        onTap: () => context.push('/tutor/attendance'),
                        title: 'Absentee streaks',
                        body: absentStreaks.isEmpty ? 'No one absent 2+ classes in a row' : joinNames(absentStreaks.map((s) => '${s.name} (${s.days})').toList()),
                        badge: AppBadge(label: '${absentStreaks.length}', tone: absentStreaks.isNotEmpty ? BadgeTone.destructive : BadgeTone.success),
                      ),
                      digestRow(
                        onTap: () => context.push('/tutor/fees'),
                        title: 'Unpaid fees this month',
                        body: feeDue.isEmpty ? 'Everyone has paid' : joinNames(feeDue),
                        badge: AppBadge(label: '${feeDue.length}', tone: feeDue.isNotEmpty ? BadgeTone.warning : BadgeTone.success),
                      ),
                      digestRow(
                        onTap: () => context.go('/tutor/homework'),
                        title: 'Ungraded submissions',
                        body: pendingReviews == 0 ? 'Inbox zero' : '$pendingReviews waiting for marks',
                        badge: AppBadge(label: '$pendingReviews', tone: pendingReviews != 0 ? BadgeTone.destructive : BadgeTone.success),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CardHeader(title: 'Weekly Activity', right: Icon(LucideIcons.trendingUp, size: 18, color: c.mutedForeground)),
                  Row(spacing: Spacing.md, children: [metric('$weekAttendance', 'Attendance Entries'), metric('$totalStudents', 'Active Students')]),
                ],
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Bento hero tile: larger than a StatTile so the two numbers a tutor acts on first read at a glance.
class _HeroStat extends ConsumerWidget {
  final String label, sub;
  final int value;
  final IconData icon;
  final Color tint;
  final VoidCallback onTap;
  const _HeroStat({required this.label, required this.value, required this.icon, required this.tint, required this.sub, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    return Tap(
      onTap: onTap,
      scale: 0.98,
      child: Container(
        constraints: const BoxConstraints(minHeight: 132),
        padding: const EdgeInsets.all(Spacing.lg),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: isDark ? 0.14 : 0.08),
          border: Border.all(color: tint.withValues(alpha: isDark ? 0.4 : 0.25)),
          borderRadius: BorderRadius.circular(Radii.xl),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, size: 20, color: tint),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText('$value', variant: TextVariant.display, maxLines: 1, style: _tabular)),
                AppText(label, variant: TextVariant.label, maxLines: 2),
                Padding(padding: const EdgeInsets.only(top: 2), child: AppText(sub, variant: TextVariant.small, color: tint, maxLines: 1)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

typedef _NodeBuilder = Widget Function({required Widget dot, required Widget child, double dotTop, bool last});

/// T8: today's classes on a vertical rail in start-time order with Done / Now / Next / Later from IST now,
/// then the two grading queues. Only this card ticks each minute, not the whole dashboard.
class _TodayTimeline extends HookConsumerWidget {
  final List<_TodayBatch> batches;
  final int pendingReviews, openDoubts;
  const _TodayTimeline({required this.batches, required this.pendingReviews, required this.openDoubts});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final rows = useMemoized(() => orderBySchedule(batches, (b) => b.scheduleTime), [batches]);
    final tick = useState(0);
    useEffect(() {
      if (rows.isEmpty) return null;
      final t = Timer.periodic(const Duration(minutes: 1), (_) => tick.value++);
      return t.cancel;
    }, [rows.isEmpty]);
    final now = getISTDateParts(DateTime.now());
    final states = classStates([for (final r in rows) r.slot], now.hour * 60 + now.minute);

    // Dots sit on a card-coloured disc so the rail line never shows through them.
    Widget node({required Widget dot, required Widget child, double dotTop = 2, bool last = false}) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            Padding(
              padding: EdgeInsets.only(top: dotTop),
              child: Container(width: 24, height: 24, decoration: BoxDecoration(color: c.card, shape: BoxShape.circle), child: Center(child: dot)),
            ),
            Expanded(child: Padding(padding: EdgeInsets.only(bottom: last ? 0 : Spacing.md), child: child)),
          ],
        );

    Widget task({required IconData icon, required Color tint, required String text, required VoidCallback onTap, bool last = false}) => node(
          dotTop: 12,
          last: last,
          dot: Icon(icon, size: 16, color: tint),
          child: Tap(
            onTap: onTap,
            scale: 0.98,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kTouchTarget),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(child: AppText(text, variant: TextVariant.label, maxLines: 2, style: _tabular)),
                  Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                ],
              ),
            ),
          ),
        );

    String plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(
            title: 'Today',
            subtitle: formatDisplayDateIST(null, 'EEEE, d MMM'),
            right: rows.isEmpty ? null : AppBadge(label: plural(rows.length, 'class', 'classes'), tone: BadgeTone.indigo),
          ),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: EmptyState(
                title: 'No classes today',
                description: "None of your batches meet today. Set today's timings so students know when to come.",
                icon: Icon(LucideIcons.calendarClock, size: 26, color: c.mutedForeground),
                actionLabel: 'Plan timings',
                action: () => context.push('/tutor/timings'),
              ),
            ),
          Stack(
            children: [
              Positioned(left: 11, top: 14, bottom: 24, width: 2, child: ColoredBox(color: c.border)),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < rows.length; i++) _classNode(context, c, node, rows[i].item, rows[i].slot, states[i]),
                  task(
                    icon: LucideIcons.fileText,
                    tint: pendingReviews > 0 ? Palette.rose[600]! : Palette.emerald[600]!,
                    text: pendingReviews > 0 ? '${plural(pendingReviews, 'submission', 'submissions')} to grade' : 'No submissions to grade',
                    onTap: () => context.go('/tutor/homework'),
                  ),
                  task(
                    icon: LucideIcons.messageCircleQuestionMark,
                    tint: openDoubts > 0 ? Palette.teal[600]! : Palette.emerald[600]!,
                    text: openDoubts > 0 ? plural(openDoubts, 'open doubt', 'open doubts') : 'No open doubts',
                    onTap: () => context.pushShared('doubts'),
                    last: true,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _classNode(BuildContext context, ThemeColors c, _NodeBuilder node, _TodayBatch b, ScheduleSlot? slot, ClassState state) {
    final (label, tone, tint) = switch (state) {
      ClassState.done => ('Done', BadgeTone.neutral, Palette.slate[400]!),
      ClassState.now => ('Now', BadgeTone.success, Palette.emerald[500]!),
      ClassState.next => ('Next', BadgeTone.indigo, Palette.indigo[500]!),
      ClassState.later => ('Later', BadgeTone.neutral, c.border),
      ClassState.tbd => ('Time TBD', BadgeTone.warning, Palette.amber[500]!),
    };
    final hollow = state == ClassState.later || state == ClassState.tbd;
    final dot = Container(width: 12, height: 12, decoration: BoxDecoration(shape: BoxShape.circle, color: hollow ? null : tint, border: hollow ? Border.all(color: tint, width: 2) : null));
    final done = state == ClassState.done;
    // An unparseable time ('Evenings') is still worth showing next to the TBD badge; the placeholder is not.
    final time = slot == null && b.scheduleTime == 'Time TBD' ? null : b.scheduleTime;
    return node(
      dot: state == ClassState.now ? Pulse(child: dot) : dot,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 2,
        children: [
          Wrap(
            spacing: Spacing.sm,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (time != null) AppText(time, variant: TextVariant.label, color: done ? c.mutedForeground : null, style: _tabular),
              AppBadge(label: label, tone: tone),
            ],
          ),
          AppText(b.name, variant: TextVariant.subheading, maxLines: 1, color: done ? c.mutedForeground : null),
          if (b.subject.isNotEmpty) AppText(b.subject, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                AppButton(title: 'Quick mark', size: ButtonSize.sm, color: Palette.indigo[600], onPressed: () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': b.batchId, 'preset': 'present'}).toString()), icon: const Icon(LucideIcons.zap, size: 14, color: Palette.white)),
                AppButton(title: 'Open', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': b.batchId}).toString()), rightIcon: Icon(LucideIcons.arrowRight, size: 14, color: c.foreground)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
