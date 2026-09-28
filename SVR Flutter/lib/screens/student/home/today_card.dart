import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart';
import '../../../lib/study_plan.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'study_plan_sheet.dart';
import 'today_summary.dart';

Widget _icon(IconData icon, Color color, bool isDark) => Container(
  width: 40,
  height: 40,
  decoration: BoxDecoration(
    color: color.withValues(alpha: isDark ? 0.2 : 0.12),
    borderRadius: BorderRadius.circular(Radii.md),
  ),
  child: Icon(icon, size: 19, color: color),
);

String _date(String iso) => formatDisplayDateIST(iso, 'EEE, d MMM');

/// Body of the dashboard's "Today" card: only the rows that have something in them, or one friendly nudge.
class TodayBody extends ConsumerWidget {
  final TodaySummary summary;
  const TodayBody({super.key, required this.summary});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final c = ref.watch(colorsProvider);
    final s = summary;
    if (s.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          const AppText('Nothing due today — try a practice quiz', variant: TextVariant.subheading, fontWeight: FontWeight.w700),
          const AppText(
            'No classes, deadlines or fees need you right now. A quick quiz keeps your streak going.',
            variant: TextVariant.caption,
            tone: TextTone.muted,
          ),
          AppButton(
            title: 'Practice quizzes',
            size: ButtonSize.sm,
            color: Palette.violet[600],
            icon: const Icon(LucideIcons.listChecks, size: 14, color: Palette.white),
            onPressed: () => context.push('/student/quizzes'),
          ),
        ],
      );
    }
    final next = s.next;
    final hwMore = s.homeworkCount - s.homeworkTitles.length;
    return Stagger(
      spacing: Spacing.sm,
      children: [
        if (s.holiday != null)
          ListRow(
            left: _icon(LucideIcons.treePalm, Palette.rose[500]!, isDark),
            title: 'Holiday today',
            subtitle: s.holiday!.isEmpty ? 'Tuition closed' : s.holiday,
            onTap: () => context.push('/student/calendar'),
          ),
        if (s.classes.isNotEmpty)
          ListRow(
            left: _icon(LucideIcons.graduationCap, Palette.emerald[isDark ? 400 : 600]!, isDark),
            title: s.classes.length == 1 ? 'Class today' : '${s.classes.length} classes today',
            subtitle: s.classes.map((k) => '${k.name} · ${k.time}').join('\n'),
            onTap: () => context.push('/student/calendar'),
          ),
        if (s.homeworkCount > 0)
          ListRow(
            left: _icon(LucideIcons.bookOpen, Palette.amber[isDark ? 400 : 600]!, isDark),
            title: '${s.homeworkCount} homework due today or tomorrow',
            subtitle: '${s.homeworkTitles.join(', ')}${hwMore > 0 ? ' +$hwMore more' : ''}',
            onTap: () => context.go('/student/homework'),
          ),
        if (next != null)
          ListRow(
            left: _icon(next.isExam ? LucideIcons.calendarClock : LucideIcons.fileText, Palette.indigo[isDark ? 400 : 600]!, isDark),
            title: next.title,
            subtitle: '${next.isExam ? 'Exam' : 'Test paper'} · ${_date(next.date)} · ${next.when}',
            onTap: () => context.push(next.isExam ? '/student/exams' : '/student/test-papers'),
          ),
        if (s.feeMonth != null)
          ListRow(
            left: _icon(LucideIcons.receiptText, c.destructive, isDark),
            title: '${s.feeMonth} fee is due',
            subtitle: s.feeAmountPaise != null ? '${formatRupees(s.feeAmountPaise)} · tap to pay' : 'Tap to pay or view receipts',
            onTap: () => context.push('/student/payments'),
          ),
      ],
    );
  }
}

/// Body of the exam countdown card. Tap: the study-plan sheet for that exam.
class ExamCountdownBody extends HookConsumerWidget {
  final NextExam? next;
  final String uid;
  const ExamCountdownBody({super.key, required this.next, required this.uid});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final e = next;
    final rev = useState(0);
    final progress = useMemoized(() => e == null ? null : studyProgress(loadStudyPlan(uid, e.planId, e.description)), [
      e?.planId,
      e?.description,
      uid,
      rev.value,
    ]);
    if (e == null || progress == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          const AppText('No exams scheduled. Check the calendar for classes and deadlines.', variant: TextVariant.caption, tone: TextTone.muted),
          AppButton(
            title: 'Open calendar',
            size: ButtonSize.sm,
            variant: ButtonVariant.outline,
            icon: Icon(LucideIcons.calendarDays, size: 14, color: c.primary),
            onPressed: () => context.push('/student/calendar'),
          ),
        ],
      );
    }
    final accent = e.days <= 3 ? Palette.rose[isDark ? 400 : 600]! : Palette.indigo[isDark ? 400 : 600]!;
    Future<void> open() async {
      await showStudyPlanSheet(context, uid: uid, planId: e.planId, title: e.title, subtitle: _date(e.date), description: e.description);
      if (context.mounted) rev.value++;
    }

    final p = progress;
    return Semantics(
      button: true,
      label: '${e.title} ${e.when}. Open study plan',
      child: Tap(
        onTap: open,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Row(
              spacing: Spacing.md,
              children: [
                Container(
                  width: 64,
                  constraints: const BoxConstraints(minHeight: 64),
                  padding: const EdgeInsets.all(Spacing.xs),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: isDark ? 0.2 : 0.1),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: accent.withValues(alpha: 0.3)),
                  ),
                  child: ExcludeSemantics(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: e.days <= 1
                          ? [Icon(LucideIcons.alarmClock, size: 24, color: accent)]
                          : [
                              AppText('${e.days}', fontSize: 24, fontWeight: FontWeight.w900, color: accent, maxLines: 1),
                              AppText('days', variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700, maxLines: 1),
                            ],
                    ),
                  ),
                ),
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText('${e.title} ${e.when}', variant: TextVariant.subheading, fontWeight: FontWeight.w800, maxLines: 2),
                        AppText([?e.subject, _date(e.date)].join(' · '), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (p.total > 0)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  AppText('Study plan: ${p.done} of ${p.total} topics done', variant: TextVariant.label, fontWeight: FontWeight.w700),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.full),
                    child: LinearProgressIndicator(value: p.done / p.total, minHeight: 8, backgroundColor: c.muted, color: Palette.emerald[500]),
                  ),
                ],
              )
            else
              const AppText('Plan your revision: list the topics and tick them off.', variant: TextVariant.caption, tone: TextTone.muted),
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(
                title: p.total > 0 ? 'Open study plan' : 'Make a study plan',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                icon: Icon(LucideIcons.listChecks, size: 14, color: c.primary),
                onPressed: open,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
