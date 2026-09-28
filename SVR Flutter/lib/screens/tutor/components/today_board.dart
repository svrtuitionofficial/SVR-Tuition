/// Tutor "Today" action board: what needs doing before the next class. Registers not saved yet, who is absent or
/// late, and the queues waiting on this tutor (leave, fee approvals, doubts, grading).
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart' show formatDisplayDateIST, getISTDateParts, getTodayIST;
import '../../../lib/my_batches.dart';
import '../../../lib/offline_queue.dart';
import '../../../navigation/router.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

const _weekdays = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];

/// Lower-case weekday name of [dateIso] (`yyyy-MM-dd`), the form `batches.schedule.days` uses.
String weekdayNameOf(String dateIso) {
  final p = getISTDateParts(dateIso);
  return _weekdays[DateTime.utc(p.year, p.month, p.day, 12).weekday % 7];
}

/// `batches.schedule` = `{days: ['monday', …], time: '5:00 PM'}`: true when [weekday] is one of its days.
bool isScheduledOn(Object? schedule, String weekday) {
  final days = schedule is Map ? schedule['days'] : null;
  return days is List && days.any((d) => d.toString().toLowerCase() == weekday);
}

String scheduleTimeOf(Object? schedule) {
  final time = schedule is Map ? schedule['time'] : null;
  return time is String && time.isNotEmpty ? time : 'Time TBD';
}

enum RegisterState { notMarked, queued, saved }

/// One of today's classes and where its register stands.
class TodayClass {
  final String batchId, name, time;
  final RegisterState state;
  const TodayClass({required this.batchId, required this.name, required this.time, required this.state});
  Map<String, dynamic> toJson() => {'batchId': batchId, 'name': name, 'time': time, 'state': state.name};
  factory TodayClass.fromJson(Map<String, dynamic> j) => TodayClass(
    batchId: (j['batchId'] ?? '').toString(),
    name: (j['name'] ?? '').toString(),
    time: (j['time'] ?? '').toString(),
    state: RegisterState.values.where((s) => s.name == j['state']).firstOrNull ?? RegisterState.notMarked,
  );
}

/// Counts are null when their source could not be read (table not deployed yet, no access): that tile is hidden.
class TodaySnapshot {
  final String date;
  final List<TodayClass> classes;
  final int? absent, late, leaveRequests, feeApprovals, testsToGrade;
  const TodaySnapshot({required this.date, this.classes = const [], this.absent, this.late, this.leaveRequests, this.feeApprovals, this.testsToGrade});

  List<TodayClass> get toMark => [
    for (final c in classes)
      if (c.state != RegisterState.saved) c,
  ];

  Map<String, dynamic> toJson() => {
    'date': date,
    'classes': [for (final c in classes) c.toJson()],
    'absent': absent,
    'late': late,
    'leaveRequests': leaveRequests,
    'feeApprovals': feeApprovals,
    'testsToGrade': testsToGrade,
  };

  factory TodaySnapshot.fromJson(Map<String, dynamic> j) => TodaySnapshot(
    date: (j['date'] ?? '').toString(),
    classes: [for (final c in (j['classes'] as List? ?? const []).whereType<Map>()) TodayClass.fromJson(Map<String, dynamic>.from(c))],
    absent: (j['absent'] as num?)?.toInt(),
    late: (j['late'] as num?)?.toInt(),
    leaveRequests: (j['leaveRequests'] as num?)?.toInt(),
    feeApprovals: (j['feeApprovals'] as num?)?.toInt(),
    testsToGrade: (j['testsToGrade'] as num?)?.toInt(),
  );
}

/// A count that may not be available: any failure reads as "unknown", never as zero.
Future<int?> _count(Future<int> query) => query.then<int?>((n) => n, onError: (Object _) => null);

/// Everything is a head count (no rows cross the wire) except the batch list; all of it runs together.
Future<TodaySnapshot> loadTutorToday(String uid) async {
  final today = getTodayIST();
  // Row-level security scopes these three to this tutor's batches and students.
  final leaveF = _count(supabase.from('leave_requests').count(CountOption.exact).eq('status', 'pending'));
  final feesF = _count(supabase.from('payments').count(CountOption.exact).eq('status', 'pending').or('proof_url.gt.,transaction_id.gt.'));
  final queuedF = getQueuedEntries('attendance-save').then((q) => {for (final e in q) e.meta.clientId}, onError: (Object _) => <String>{});
  final ids = (await tutorBatchLinkRows(uid)).map((l) => (l['batch_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
  if (ids.isEmpty) return TodaySnapshot(date: today, leaveRequests: await leaveF, feeApprovals: await feesF);
  final batches = await supabase.from('batches').select('id, name, schedule').inFilter('id', ids).eq('is_active', true).order('name');
  final active = [for (final b in batches) (b['id'] ?? '').toString()];
  final weekday = weekdayNameOf(today);
  // ponytail: one head count per class scheduled today, capped at 12; a tutor with more classes in a day sees the first 12.
  final scheduled = batches.where((b) => isScheduledOn(b['schedule'], weekday)).take(12).toList();
  Future<int?> marks(String status) => active.isEmpty
      ? Future.value(0)
      : _count(supabase.from('attendance').count(CountOption.exact).inFilter('batch_id', active).eq('date', today).eq('status', status));
  final (absent, late, tests, saved, leave, fees, queued) = await (
    marks('absent'),
    marks('late'),
    active.isEmpty
        ? Future<int?>.value(0)
        : _count(
            supabase
                .from('test_submissions')
                .select('id, paper:test_paper_id!inner(batch_id)')
                .or('grade.is.null,grade.eq.')
                .inFilter('paper.batch_id', active)
                .limit(1)
                .count(CountOption.exact)
                .then((r) => r.count),
          ),
    Future.wait([
      for (final b in scheduled) _count(supabase.from('attendance').count(CountOption.exact).eq('batch_id', (b['id'] ?? '').toString()).eq('date', today)),
    ]),
    leaveF,
    feesF,
    queuedF,
  ).wait;
  return TodaySnapshot(
    date: today,
    classes: [
      for (var i = 0; i < scheduled.length; i++)
        TodayClass(
          batchId: (scheduled[i]['id'] ?? '').toString(),
          name: (scheduled[i]['name'] ?? '').toString(),
          time: scheduleTimeOf(scheduled[i]['schedule']),
          state: queued.contains('${scheduled[i]['id']}:$today')
              ? RegisterState.queued
              : (saved[i] ?? 0) > 0
              ? RegisterState.saved
              : RegisterState.notMarked,
        ),
    ],
    absent: absent,
    late: late,
    leaveRequests: leave,
    feeApprovals: fees,
    testsToGrade: tests,
  );
}

enum TodayTarget { absent, late, leave, fees, doubts, homework, tests }

/// Board for the signed-in tutor. [openDoubts] and [homeworkToGrade] come from the dashboard's own load (it
/// already counts them), everything else is read here and cached per tutor.
class TutorTodayBoard extends HookConsumerWidget {
  final String uid;
  final int? openDoubts;
  final int? homeworkToGrade;
  const TutorTodayBoard({super.key, required this.uid, this.openDoubts, this.homeworkToGrade});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = useAsyncData<TodaySnapshot>(
      () => loadTutorToday(uid),
      cacheKey: 'tutor-today:v1:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => TodaySnapshot.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final d = q.data;
    // Yesterday's cached board says nothing about today: wait for the fresh one.
    final current = d != null && d.date == getTodayIST() ? d : null;
    if (current == null) return q.loading ? const TodayBoardSkeleton() : const SizedBox.shrink();
    String attendance([Map<String, String>? query]) => Uri(path: '/tutor/attendance', queryParameters: query).toString();
    return TodayBoardView(
      data: current,
      openDoubts: openDoubts,
      homeworkToGrade: homeworkToGrade,
      offline: q.fromCache,
      onMark: (c) => context.push(attendance({'batchId': c.batchId, 'preset': 'present'})),
      onOpenClass: (c) => context.push(attendance({'batchId': c.batchId})),
      onOpen: (t) => switch (t) {
        // One class today: straight to its register. Several: the tutor picks the batch there.
        TodayTarget.absent || TodayTarget.late => context.push(attendance(current.classes.length == 1 ? {'batchId': current.classes.first.batchId} : null)),
        TodayTarget.leave => context.push('/tutor/leave-approvals'),
        TodayTarget.fees => context.push('/tutor/fees'),
        TodayTarget.doubts => context.pushShared('doubts'),
        TodayTarget.homework => context.go('/tutor/homework'),
        TodayTarget.tests => context.go('/tutor/test-papers'),
      },
    );
  }
}

class TodayBoardSkeleton extends StatelessWidget {
  const TodayBoardSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        Skeleton(widthFactor: 0.3, height: 18),
        Skeleton(height: 44, radius: Radii.md),
        Skeleton(height: 44, radius: Radii.md),
      ],
    ),
  );
}

typedef _Tile = ({TodayTarget target, int count, String label, IconData icon, Map<int, Color> tone});

/// The board itself (no data access, so it can be pumped in layout tests).
class TodayBoardView extends ConsumerWidget {
  final TodaySnapshot data;
  final int? openDoubts;
  final int? homeworkToGrade;
  final bool offline;
  final ValueChanged<TodayClass> onMark;
  final ValueChanged<TodayClass> onOpenClass;
  final ValueChanged<TodayTarget> onOpen;
  const TodayBoardView({
    super.key,
    required this.data,
    this.openDoubts,
    this.homeworkToGrade,
    this.offline = false,
    required this.onMark,
    required this.onOpenClass,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    final toMark = data.toMark;
    final tiles = <_Tile>[
      if (data.absent != null) (target: TodayTarget.absent, count: data.absent!, label: 'Absent today', icon: LucideIcons.userX, tone: Palette.red),
      if (data.late != null) (target: TodayTarget.late, count: data.late!, label: 'Late today', icon: LucideIcons.clock, tone: Palette.amber),
      if (data.leaveRequests != null)
        (target: TodayTarget.leave, count: data.leaveRequests!, label: 'Leave requests', icon: LucideIcons.calendarCheck, tone: Palette.violet),
      if (data.feeApprovals != null)
        (target: TodayTarget.fees, count: data.feeApprovals!, label: 'Fee approvals', icon: LucideIcons.indianRupee, tone: Palette.green),
      if (openDoubts != null)
        (target: TodayTarget.doubts, count: openDoubts!, label: 'Open doubts', icon: LucideIcons.messageCircleQuestionMark, tone: Palette.teal),
      if (homeworkToGrade != null)
        (target: TodayTarget.homework, count: homeworkToGrade!, label: 'Homework to grade', icon: LucideIcons.bookOpen, tone: Palette.indigo),
      if (data.testsToGrade != null)
        (target: TodayTarget.tests, count: data.testsToGrade!, label: 'Tests to grade', icon: LucideIcons.fileText, tone: Palette.cyan),
    ];

    Widget classRow(TodayClass k) {
      final queued = k.state == RegisterState.queued;
      return Tap(
        onTap: () => onOpenClass(k),
        scale: 1,
        semanticsLabel: '${k.name}, ${k.time}. ${queued ? 'Register saved on this phone, waiting to sync' : 'Register not marked yet'}. Open register',
        child: Container(
          constraints: const BoxConstraints(minHeight: kTouchTarget + 8),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : Palette.amber[50],
            border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
            borderRadius: BorderRadius.circular(Radii.lg),
          ),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Icon(queued ? LucideIcons.cloudOff : LucideIcons.clipboardList, size: 18, color: Palette.amber[600]),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(k.name, variant: TextVariant.label, maxLines: 1),
                    AppText(
                      '${k.time} · ${queued ? 'Saved offline, waiting to sync' : 'Register not marked'}',
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
              if (!queued)
                AppButton(
                  title: 'Mark',
                  size: ButtonSize.sm,
                  color: Palette.indigo[600],
                  onPressed: () => onMark(k),
                  icon: const Icon(LucideIcons.zap, size: 14, color: Palette.white),
                ),
            ],
          ),
        ),
      );
    }

    Widget tile(_Tile t, double width) {
      final on = t.count > 0;
      final fg = on ? (isDark ? (t.tone[300] ?? t.tone[400] ?? t.tone[500]!) : (t.tone[700] ?? t.tone[600]!)) : c.mutedForeground;
      return SizedBox(
        width: width,
        child: Tap(
          onTap: () => onOpen(t.target),
          scale: 0.98,
          semanticsLabel: '${t.count} ${t.label}',
          child: Container(
            constraints: BoxConstraints(minHeight: 40 + 34 * scale),
            padding: const EdgeInsets.all(Spacing.sm + 2),
            decoration: BoxDecoration(
              color: on ? t.tone[500]!.withValues(alpha: isDark ? 0.14 : 0.08) : c.surface,
              border: Border.all(color: on ? t.tone[500]!.withValues(alpha: 0.35) : c.cardBorder),
              borderRadius: BorderRadius.circular(Radii.lg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Icon(t.icon, size: 16, color: fg),
                    Expanded(
                      child: AppText('${t.count}', variant: TextVariant.heading, color: on ? fg : c.foreground, maxLines: 1),
                    ),
                  ],
                ),
                AppText(t.label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              ],
            ),
          ),
        ),
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.listTodo, size: 18, color: c.primary),
              const Expanded(child: AppText('Today', variant: TextVariant.heading, maxLines: 1)),
              if (offline) Icon(LucideIcons.cloudOff, size: 14, color: c.mutedForeground, semanticLabel: 'Offline copy'),
              AppText(formatDisplayDateIST(data.date, 'EEE, d MMM'), variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
          for (final k in toMark) classRow(k),
          if (toMark.isEmpty)
            Row(
              spacing: Spacing.sm,
              children: [
                Icon(
                  data.classes.isEmpty ? LucideIcons.calendarOff : LucideIcons.circleCheck,
                  size: 16,
                  color: data.classes.isEmpty ? c.mutedForeground : Palette.emerald[600],
                ),
                Expanded(
                  child: AppText(
                    data.classes.isEmpty ? 'No classes scheduled today' : "Today's register${data.classes.length == 1 ? ' is' : 's are'} saved",
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                  ),
                ),
              ],
            ),
          if (tiles.isNotEmpty)
            LayoutBuilder(
              builder: (context, box) {
                const gap = Spacing.sm;
                final cols = (box.maxWidth / (104 * scale)).floor().clamp(2, tiles.length < 2 ? 2 : tiles.length);
                final w = (box.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(spacing: gap, runSpacing: gap, children: [for (final t in tiles) tile(t, w)]);
              },
            ),
        ],
      ),
    );
  }
}
