import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../models/marks.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/read_only_notice.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

class _MarksData {
  final String key;
  final List<Marks> marks; // `exam:exams(name, description, total_marks, exam_date, batch:batches(name))` embed on `.exam`
  const _MarksData(this.key, this.marks);
  Map<String, dynamic> toJson() => {'key': key, 'marks': marks.map((m) => m.raw).toList()};
  factory _MarksData.fromJson(Map<String, dynamic> j) =>
      _MarksData(j['key'] as String, ((j['marks'] as List?) ?? const []).map((e) => Marks.fromJson((e as Map).cast<String, dynamic>())).toList());
}

Future<_MarksData> _loadMarks(String studentId) async {
  final data = await supabase
      .from('marks')
      .select('*, exam:exams(name, description, total_marks, exam_date, batch:batches(name))')
      .eq('student_id', studentId)
      .order('created_at', ascending: false);
  return _MarksData(studentId, data.map(Marks.fromJson).toList());
}

Color _gradeColor(double p) =>
    p >= 90 ? Palette.emerald[500]! : p >= 80 ? Palette.green[500]! : p >= 70 ? Palette.blue[500]! : p >= 60 ? Palette.amber[500]! : p >= 40 ? Palette.orange[500]! : Palette.red[500]!;
Color _barColor(double p) => p >= 80 ? Palette.green[500]! : p >= 60 ? Palette.blue[500]! : p >= 40 ? Palette.amber[500]! : Palette.red[500]!;
String _letterGrade(double p) => p >= 90 ? 'A+' : p >= 80 ? 'A' : p >= 70 ? 'B+' : p >= 60 ? 'B' : p >= 50 ? 'C' : p >= 40 ? 'D' : 'F';

num _totalMarks(Marks m) {
  final t = m.exam?['total_marks'];
  return (t is num && t != 0) ? t : 100;
}

double _pctOf(Marks m) => (m.score / _totalMarks(m)) * 100;

/// JS prints 46 as "46" and 46.5 as "46.5".
String _n(num v) => v == v.truncate() ? v.toInt().toString() : v.toString();

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;

class ParentResultsScreen extends HookConsumerWidget {
  const ParentResultsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final ls = useLinkedStudents(ref);
    final sid = ls.selectedId;
    final q = useAsyncData<_MarksData>(
      () => _loadMarks(sid ?? ''),
      cacheKey: 'parent-results:${ls.uid}:$sid',
      keys: [sid],
      enabled: sid != null,
      encode: (v) => v.toJson(),
      decode: (j) => _MarksData.fromJson((j as Map).cast<String, dynamic>()),
    );
    final d = q.data;
    final marks = (d != null && d.key == sid) ? d.marks : null;
    final expanded = useState<String?>(null);
    Future<void> refresh() async {
      await Future.wait([ls.refresh(), q.refresh()]);
    }

    final shown = useWindowed(marks ?? const <Marks>[]);
    final pcts = (marks ?? const <Marks>[]).map(_pctOf).toList();
    final avg = pcts.isNotEmpty ? pcts.fold<double>(0, (a, b) => a + b) / pcts.length : 0.0;
    final highest = pcts.isNotEmpty ? pcts.reduce((a, b) => a > b ? a : b) : 0.0;
    final lowest = pcts.isNotEmpty ? pcts.reduce((a, b) => a < b ? a : b) : 0.0;

    List<Widget> list() {
      if (marks == null) return [q.error != null ? ErrorState(error: q.error, onRetry: q.refetch) : const SkeletonList(count: 3, lines: 2)];
      if (marks.isEmpty) return [EmptyState(title: 'No exam results available yet', icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground))];
      return [
        for (final m in shown.visible)
          () {
            final total = _totalMarks(m);
            final pct = _pctOf(m);
            final col = _gradeColor(pct);
            final open = expanded.value == m.id;
            final exam = m.exam;
            final batch = exam?['batch'];
            final batchName = batch is Map ? _str(batch['name']) : null;
            final examDate = _str(exam?['exam_date']);
            final description = _str(exam?['description']);
            final remarks = _str(m.remarks);
            return RepaintBoundary(
              key: ValueKey(m.id),
              child: Container(
              decoration: BoxDecoration(
                color: col.withValues(alpha: isDark ? 0.1 : 0.08),
                border: Border.all(color: col.withValues(alpha: 0.3)),
                borderRadius: BorderRadius.circular(Radii.xl),
                boxShadow: Shadows.card,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    button: true,
                    expanded: open,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => expanded.value = open ? null : m.id,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 64),
                        padding: const EdgeInsets.all(Spacing.md),
                        child: Row(
                          spacing: Spacing.md,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.md)),
                              child: AppText(_letterGrade(pct), variant: TextVariant.heading, color: col),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText(_str(exam?['name']) ?? 'Exam', variant: TextVariant.subheading, maxLines: 2),
                                  AppText('${batchName ?? 'Batch'} • ${examDate != null ? formatDisplayDate(examDate) : 'Date unknown'}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                AppText('${_n(m.score)}/${_n(total)}', variant: TextVariant.heading, color: col),
                                AppText('${pct.toStringAsFixed(1)}%', variant: TextVariant.small, tone: TextTone.muted),
                              ],
                            ),
                            RotatedBox(quarterTurns: open ? 2 : 0, child: Icon(LucideIcons.chevronDown, size: 18, color: c.mutedForeground)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (open)
                    Container(
                      padding: const EdgeInsets.only(left: Spacing.md, right: Spacing.md, top: Spacing.md, bottom: Spacing.md),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    const AppText('Score', variant: TextVariant.small, tone: TextTone.muted),
                                    AppText('${pct.toStringAsFixed(1)}%', variant: TextVariant.small, color: col),
                                  ],
                                ),
                              ),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(Radii.full),
                                child: Container(
                                  height: 10,
                                  color: c.border,
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: pct.clamp(0, 100) / 100,
                                    child: Container(decoration: BoxDecoration(color: _barColor(pct), borderRadius: BorderRadius.circular(Radii.full))),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (description != null)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const AppText('Description', variant: TextVariant.small, tone: TextTone.muted),
                                AppText(description),
                              ],
                            ),
                          if (remarks != null)
                            Container(
                              padding: const EdgeInsets.all(Spacing.md),
                              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(padding: EdgeInsets.only(bottom: 2), child: AppText("Teacher's Remarks", variant: TextVariant.small, tone: TextTone.muted)),
                                  AppText(remarks),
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
          }(),
        ShowMore(remaining: shown.remaining, pageSize: shown.pageSize, onTap: shown.showMore),
      ];
    }

    return AppScreen(
      refreshing: ls.refreshing || q.refreshing,
      onRefresh: refresh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: const Color.fromRGBO(59, 130, 246, 0.15), borderRadius: BorderRadius.circular(Radii.md)),
                child: Icon(LucideIcons.bookOpen, size: 24, color: Palette.blue[500]),
              ),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText('Exam Results', variant: TextVariant.title),
                    AppText("View your child's exam scores and progress", variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
            ],
          ),
          StudentSelector(students: ls.students, value: ls.selectedId, onChange: ls.select),
          if (ls.loading && ls.students.isEmpty)
            const LoadingState()
          else if (ls.error != null && ls.students.isEmpty)
            ErrorState(error: ls.error, onRetry: ls.refetch)
          else if (sid == null)
            const NoStudentsLinked()
          else ...[
            StatGrid(children: [
              StatTile(label: 'Total Exams', value: marks?.length ?? 0, color: Palette.blue[500], icon: Icon(LucideIcons.bookOpen, size: 20, color: Palette.blue[500])),
              StatTile(label: 'Average', value: '${avg.toStringAsFixed(1)}%', color: _gradeColor(avg), icon: Icon(LucideIcons.trophy, size: 20, color: Palette.amber[500])),
              StatTile(label: 'Highest', value: '${highest.toStringAsFixed(1)}%', color: Palette.green[500], icon: Icon(LucideIcons.trendingUp, size: 20, color: Palette.green[500])),
              StatTile(label: 'Lowest', value: '${lowest.toStringAsFixed(1)}%', color: Palette.red[500], icon: Icon(LucideIcons.trendingDown, size: 20, color: Palette.red[500])),
            ]),
            ...list(),
            const ReadOnlyNotice(text: 'This is a read-only view. Contact the tuition center for any result queries.'),
          ],
        ],
      ),
    );
  }
}
