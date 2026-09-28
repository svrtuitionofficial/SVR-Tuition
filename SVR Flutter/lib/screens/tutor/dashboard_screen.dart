import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

import '../../auth/auth_provider.dart';
import '../../components/timings/today_tuition_schedule_widget.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show formatRupees, getDaysAgoIST, getISTDateParts, getStartOfWeekIST, getTodayIST;
import '../../lib/payment_status.dart';
import '../../models/profile.dart';
import '../../models/tuition_timing.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/batch_message_sheet.dart';
import 'components/today_board.dart';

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
        Future<_Row?>? ownTimingF;
        if (batchIds.isNotEmpty) {
          final now = getISTDateParts(DateTime.now());
          // Everything keyed only by batch runs in this wave, including the 3-week attendance for streaks (it used to
          // wait for the roster). Counts are head-style: `limit(1)` + exact count returns the total, not every row.
          final (enr, pending, week, recent) = await (
            _or<List<_Row>>(supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true), const []),
            // "Pending review" = no grade, same as the submissions screens: NULL or a legacy empty string.
            _or<int?>(supabase.from('homework_submissions').select('id, homework:homework_id!inner(batch_id)').or('grade.is.null,grade.eq.').inFilter('homework.batch_id', batchIds).limit(1).count(CountOption.exact).then((r) => r.count), null),
            _or<int?>(supabase.from('attendance').count(CountOption.exact).inFilter('batch_id', batchIds).gte('date', getStartOfWeekIST()), null),
            _or<List<_Row>>(supabase.from('attendance').select('student_id, date, status').inFilter('batch_id', batchIds).gte('date', getDaysAgoIST(21)).order('date', ascending: false), const []),
          ).wait;
          // No centre-wide row: look for this tutor's own batch row alongside the digest wave, not after it.
          if (await centreTimingF == null) {
            ownTimingF = _or<List<_Row>>(supabase.from('tuition_timings').select().eq('date', todayIso).inFilter('batch_id', batchIds).limit(1), const []).then((r) => r.firstOrNull);
          }
          final studentIds = enr.map((r) => (r['student_id'] ?? '').toString()).toSet().toList();
          totalStudents = studentIds.length;
          pendingReviews = pending ?? 0;
          weekAttendance = week ?? 0;
          if (studentIds.isNotEmpty) {
            // Digest inputs: this month's fees (tutor RLS policy) and names.
            final (pay, names) = await (
              _or<List<_Row>>(supabase.from('payments').select('student_id, amount, status, paid_by').inFilter('student_id', studentIds).eq('month', now.month).eq('year', now.year), const []),
              _or<List<_Row>>(supabase.from('profiles').select('id, full_name, email').inFilter('id', studentIds), const []),
            ).wait;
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
        final todayRaw = await centreTimingF ?? await ownTimingF;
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
      _Action('Tuition Timings', 'Daily Morning/Evening', LucideIcons.clock, Palette.emerald[600]!, () => context.push('/tutor/timings')),
      _Action('Attendance Register', 'Daily tracking', LucideIcons.clipboardCheck, Palette.blue[600]!, () => context.push('/tutor/attendance')),
      _Action('Monthly Register', 'Month grid · PDF / CSV', LucideIcons.table, Palette.blue[600]!, () => context.push('/tutor/attendance-register')),
      _Action('My Students', 'Directory · call · notify', LucideIcons.users, Palette.indigo[600]!, () => context.push('/tutor/students')),
      _Action('Collect Fees', 'Cash / GPay entry', LucideIcons.indianRupee, Palette.green[600]!, () => context.push('/tutor/fees')),
      _Action('Class Materials', 'Share notes & PDFs', LucideIcons.folderUp, Palette.teal[600]!, () => context.push('/tutor/materials')),
      _Action('Publish Test', 'Share assessments', LucideIcons.fileText, Palette.cyan[600]!, () => context.push('/tutor/test-papers/upload')),
      _Action('Review Homework', 'Grade submissions', LucideIcons.bookOpen, Palette.indigo[600]!, () => context.go('/tutor/homework')),
      _Action('Student Messages', 'Communication', LucideIcons.messageSquare, Palette.amber[600]!, () => context.go('/tutor/chat')),
      _Action('Quiz Builder', 'Publish timed quizzes', LucideIcons.listChecks, Palette.violet[600]!, () => context.push('/tutor/quiz-builder')),
      _Action('Doubt Desk', openDoubts != 0 ? '$openDoubts open' : 'Answer doubts', LucideIcons.messageCircleQuestionMark, Palette.teal[600]!, () => context.pushShared('doubts')),
      _Action('Announcements', 'Send · see history', LucideIcons.bellRing, Palette.rose[600]!, () => context.push('/tutor/announcements')),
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
            child: Column(children: [AppText(value, variant: TextVariant.title), AppText(label, variant: TextVariant.small, tone: TextTone.muted)]),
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
                const AppText('Monitor your assigned batches, student activity, attendance logs, and pending reviews from a single workspace.', variant: TextVariant.caption, color: Color.fromRGBO(255, 255, 255, 0.85)),
              ],
            ),
          ),
          if (q.loading && data == null)
            const SkeletonList(count: 4)
          else if (q.error != null && data == null)
            ErrorState(error: q.error, onRetry: q.refetch)
          else if (data != null) ...[
            // What needs doing before the next class; loads on its own so the dashboard never waits for it.
            TutorTodayBoard(uid: uid, openDoubts: openDoubts, homeworkToGrade: pendingReviews),
            StatGrid(children: [
              StatTile(label: 'My Batches', value: activeBatches.length, icon: Icon(LucideIcons.calendar, size: 20, color: Palette.slate[600]), color: Palette.slate[600], sub: '${todayBatches.length} today', onTap: () => context.push('/tutor/batches')),
              StatTile(label: 'Total Students', value: totalStudents, icon: Icon(LucideIcons.users, size: 20, color: tutor.primary), color: tutor.primary, sub: 'Across assigned batches', onTap: () => context.push('/tutor/students')),
              StatTile(
                label: "Today's Classes",
                value: todayBatches.length,
                icon: Icon(LucideIcons.clock, size: 20, color: todayBatches.isNotEmpty ? Palette.indigo[600] : Palette.slate[500]),
                color: todayBatches.isNotEmpty ? Palette.indigo[600] : Palette.slate[500],
                sub: todayBatches.isNotEmpty ? 'Schedule in progress' : 'No classes scheduled',
              ),
              StatTile(
                label: 'Pending Reviews',
                value: pendingReviews,
                icon: Icon(LucideIcons.fileText, size: 20, color: pendingReviews > 0 ? Palette.rose[600] : Palette.emerald[600]),
                color: pendingReviews > 0 ? Palette.rose[600] : Palette.emerald[600],
                sub: pendingReviews > 0 ? 'Needs attention' : 'All reviewed',
              ),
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
            else if (todayBatches.isNotEmpty)
              AppCard(
                borderColor: isDark ? const Color.fromRGBO(99, 102, 241, 0.4) : Palette.indigo[200],
                color: isDark ? const Color.fromRGBO(99, 102, 241, 0.08) : Palette.indigo[50],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: "Today's Classes", subtitle: 'Schedule in progress'),
                    Column(
                      spacing: Spacing.sm,
                      children: [
                        for (final b in todayBatches)
                          classTile(bg: c.card, border: c.cardBorder, children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText(b.name, variant: TextVariant.subheading, maxLines: 1),
                                  AppText(b.subject, variant: TextVariant.caption, tone: TextTone.muted),
                                  Padding(padding: const EdgeInsets.only(top: 2), child: AppText(b.scheduleTime, variant: TextVariant.small, color: Palette.indigo[600])),
                                ],
                              ),
                            ),
                            Column(
                              spacing: 6,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AppButton(title: 'Quick mark', size: ButtonSize.sm, color: Palette.indigo[600], onPressed: () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': b.batchId, 'preset': 'present'}).toString()), icon: const Icon(LucideIcons.zap, size: 14, color: Palette.white)),
                                AppButton(title: 'Open', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': b.batchId}).toString()), rightIcon: Icon(LucideIcons.arrowRight, size: 14, color: c.foreground)),
                              ],
                            ),
                          ]),
                      ],
                    ),
                  ],
                ),
              )
            else
              const AppCard(child: AppText('No classes are scheduled for today in your assigned batches.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center)),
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
          ],
        ],
      ),
    );
  }
}
