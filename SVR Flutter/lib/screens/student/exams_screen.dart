import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestFilterBuilder;

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../models/exam.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'home/study_plan_sheet.dart';

// Built once, not per exam row per rebuild.
final _fmtLong = DateFormat('EEE, MMM d, y');
final _fmtShort = DateFormat('MMM d, y');

Future<List<Exam>> _loadExams(String uid) async {
  final enr = await studentEnrollmentRows(uid);
  final ids = enr.map((e) => e['batch_id'].toString()).toList();
  if (ids.isEmpty) return const [];
  // Upcoming in full; past only as deep as the screen shows (newest 10 for each filter), instead of every exam
  // the batches ever had. The batch name/subject is an embed rather than a second query.
  final today = getTodayIST();
  const cols = 'id, name, description, batch_id, category, exam_date, start_time, end_time, total_marks, created_at, batch:batches(name, subject)';
  PostgrestFilterBuilder<List<Map<String, dynamic>>> q() => supabase.from('exams').select(cols).inFilter('batch_id', ids);
  final parts = await Future.wait([
    q().gte('exam_date', today).order('exam_date', ascending: true),
    q().lt('exam_date', today).order('exam_date', ascending: false).limit(10),
    q().lt('exam_date', today).eq('category', 'school').order('exam_date', ascending: false).limit(10),
    q().lt('exam_date', today).or('category.is.null,category.eq.tuition').order('exam_date', ascending: false).limit(10),
  ]);
  final seen = <String>{};
  final rows = [for (final part in parts) ...part.where((x) => seen.add(x['id'].toString()))]..sort((x, y) => (x['exam_date'] ?? '').toString().compareTo((y['exam_date'] ?? '').toString()));
  return rows.map(Exam.fromJson).toList();
}

DateTime _date(String ymd) => DateTime.tryParse(ymd) ?? DateTime.now();

({String label, Color color}) _countdown(String date, String today) {
  final diff = (_date(date).difference(_date(today)).inMilliseconds / 86400000).round();
  if (diff <= 0) return (label: 'Today!', color: Palette.orange[600]!);
  if (diff == 1) return (label: 'Tomorrow', color: Palette.amber[600]!);
  return (label: '$diff days left', color: diff <= 3 ? Palette.red[600]! : Palette.slate[500]!);
}

class StudentExamsScreen extends HookConsumerWidget {
  const StudentExamsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final res = useAsyncData<List<Exam>>(
      () => _loadExams(uid),
      cacheKey: 'student-exams:v2:$uid',
      keys: [uid],
      encode: (v) => v.map((e) => e.raw).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => Exam.fromJson(Map<String, dynamic>.from(m))).toList(),
    );
    final data = res.data;
    final filter = useState('all');
    final today = getTodayIST();
    final split = useMemoized(() {
      final list = (data ?? const <Exam>[]).where((e) => filter.value == 'all' || (e.category ?? 'tuition') == filter.value).toList();
      final upcoming = list.where((e) => e.examDate.compareTo(today) >= 0).toList();
      final past = list.where((e) => e.examDate.compareTo(today) < 0).toList()..sort((a, b) => b.examDate.compareTo(a.examDate));
      return (upcoming: upcoming, past: past.take(10).toList());
    }, [data, filter.value, today]);
    // Upcoming can run long (school + tuition for a whole year): page it inside the scroll column.
    final upcomingWindow = useWindowed(split.upcoming);
    final upcoming = upcomingWindow.visible;
    final past = split.past;
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Exam Timetable'),
      body: AppScreen(
        onRefresh: res.refresh,
        refreshing: res.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const Reveal(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText('Exam Timetable', variant: TextVariant.title, fontWeight: FontWeight.w800),
                  AppText('View upcoming and past exams for your enrolled batches', variant: TextVariant.caption, tone: TextTone.muted),
                ],
              ),
            ),
            Reveal(
              delay: 40,
              child: Segmented<String>(
                value: filter.value,
                onChanged: (v) => filter.value = v,
                options: const [SegmentOption(value: 'all', label: 'All Exams'), SegmentOption(value: 'tuition', label: 'Tuition Exams'), SegmentOption(value: 'school', label: 'School Exams')],
              ),
            ),
            if (res.loading && data == null)
              const SkeletonList(count: 3)
            else if (res.error != null && data == null)
              ErrorState(error: res.error, onRetry: res.refetch)
            else if ((data ?? const []).isEmpty)
              EmptyState(
                title: 'No exams scheduled for your batches',
                description: 'Your tutor adds exams here. Meanwhile, check the calendar for classes and homework deadlines.',
                icon: Icon(LucideIcons.calendarDays, size: 26, color: c.mutedForeground),
                actionLabel: 'Open calendar',
                action: () => context.push('/student/calendar'),
              )
            else ...[
              Reveal(delay: 80, child: SectionHeader(title: 'Upcoming Exams (${split.upcoming.length})')),
              if (upcoming.isEmpty)
                EmptyState(
                  title: 'No upcoming exams',
                  description: 'Nothing scheduled right now. Keep sharp with a practice quiz.',
                  actionLabel: 'Practice quizzes',
                  action: () => context.push('/student/quizzes'),
                )
              else
                for (var idx = 0; idx < upcoming.length; idx++)
                  () {
                    final e = upcoming[idx];
                    final school = e.category == 'school';
                    final cd = _countdown(e.examDate, today);
                    final isToday = e.examDate == today;
                    return Reveal(
                      key: ValueKey(e.id),
                      delay: 100 + idx * 40,
                      child: RepaintBoundary(
                      child: Container(
                        padding: const EdgeInsets.all(Spacing.lg),
                        decoration: BoxDecoration(
                          color: c.card,
                          border: Border.all(color: isToday ? Palette.orange[500]! : c.cardBorder, width: isToday ? 2 : 1),
                          borderRadius: BorderRadius.circular(Radii.xl),
                          boxShadow: shadows ? Shadows.card : null,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: Spacing.md,
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: school ? (isDark ? const Color.fromRGBO(34, 197, 94, 0.2) : Palette.green[50]) : (isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50]),
                                borderRadius: BorderRadius.circular(Radii.md),
                              ),
                              child: Center(child: school ? Icon(LucideIcons.school, size: 20, color: Palette.green[600]) : Icon(LucideIcons.bookOpen, size: 20, color: Palette.indigo[600])),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 2,
                                children: [
                                  AppText(e.name, variant: TextVariant.subheading, fontWeight: FontWeight.w700, maxLines: 2),
                                  AppText('${e.batch?['name'] ?? ''} - ${e.batch?['subject'] ?? ''}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                  AppText(_fmtLong.format(_date(e.examDate)), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                  if (e.startTime != null && e.startTime!.isNotEmpty)
                                    Row(
                                      spacing: Spacing.sm,
                                      children: [
                                        Icon(LucideIcons.clock, size: 12, color: c.mutedForeground),
                                        Flexible(child: AppText('${formatTime12h(e.startTime)} - ${formatTime12h(e.endTime)}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                                      ],
                                    ),
                                  AppText('Total Marks: ${e.totalMarks}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Wrap(
                                      spacing: Spacing.sm,
                                      runSpacing: Spacing.xs,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        AppBadge(label: school ? 'School' : 'Tuition', tone: school ? BadgeTone.success : BadgeTone.violet),
                                        AppText(cd.label, variant: TextVariant.label, color: cd.color, fontWeight: FontWeight.w700, maxLines: 1),
                                        StudyPlanButton(uid: uid, planId: e.id, title: e.name, subtitle: _fmtShort.format(_date(e.examDate)), description: e.description),
                                      ],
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
                  }(),
              ShowMore(remaining: upcomingWindow.remaining, pageSize: upcomingWindow.pageSize, onTap: upcomingWindow.showMore),
              Reveal(delay: 160, child: SectionHeader(title: 'Past Exams (${past.length})')),
              if (past.isEmpty)
                const AppText('No past exams', variant: TextVariant.caption, tone: TextTone.muted)
              else
                Reveal(
                  delay: 200,
                  child: AppCard(
                    padded: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < past.length; i++)
                          Container(
                            key: ValueKey(past[i].id),
                            padding: const EdgeInsets.all(Spacing.md),
                            decoration: i < past.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 0.5))) : null,
                            child: Row(
                              spacing: Spacing.md,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(past[i].name, variant: TextVariant.label, fontWeight: FontWeight.w700, maxLines: 2),
                                      AppText('${past[i].batch?['name'] ?? ''} • ${_fmtShort.format(_date(past[i].examDate))}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                    ],
                                  ),
                                ),
                                AppText('${past[i].totalMarks} marks', variant: TextVariant.small, tone: TextTone.muted, fontWeight: FontWeight.w600),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
