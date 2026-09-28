import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../models/marks.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/read_only_notice.dart';
import 'components/student_selector.dart';
import 'hooks/use_linked_students.dart';

/// Header numbers over EVERY exam of one child (the list below only holds the pages loaded so far).
class ResultStats {
  final String studentId;
  final int total;
  final double average, highest, lowest;
  const ResultStats({required this.studentId, required this.total, required this.average, required this.highest, required this.lowest});

  Map<String, dynamic> toJson() => {'studentId': studentId, 'total': total, 'average': average, 'highest': highest, 'lowest': lowest};
  factory ResultStats.fromJson(Map<String, dynamic> j) => ResultStats(
        studentId: j['studentId'] as String,
        total: (j['total'] as num).toInt(),
        average: (j['average'] as num).toDouble(),
        highest: (j['highest'] as num).toDouble(),
        lowest: (j['lowest'] as num).toDouble(),
      );
}

num _totalOf(Object? exam) {
  final t = exam is Map ? exam['total_marks'] : null;
  return (t is num && t != 0) ? t : 100;
}

/// Count / average / best / worst percentage from narrow rows (`score`, `exam(total_marks)`).
ResultStats resultStats(String studentId, Iterable<Map<String, dynamic>> rows) {
  var n = 0;
  var sum = 0.0, hi = 0.0, lo = 0.0;
  for (final r in rows) {
    final score = r['score'];
    final pct = ((score is num ? score : num.tryParse('$score') ?? 0) / _totalOf(r['exam'])) * 100;
    hi = n == 0 || pct > hi ? pct : hi;
    lo = n == 0 || pct < lo ? pct : lo;
    sum += pct;
    n++;
  }
  return ResultStats(studentId: studentId, total: n, average: n == 0 ? 0 : sum / n, highest: hi, lowest: lo);
}

/// Two numbers per exam, read in 1000-row pages (PostgREST's cap), so the maths covers the whole history.
Future<ResultStats> _loadStats(String studentId) async {
  const page = 1000;
  final rows = <Map<String, dynamic>>[];
  for (var at = 0;; at += page) {
    final chunk = await supabase.from('marks').select('score, exam:exams(total_marks)').eq('student_id', studentId).order('id', ascending: true).range(at, at + page - 1);
    rows.addAll(chunk);
    if (chunk.length < page) break;
  }
  return resultStats(studentId, rows);
}

/// One page of results, newest first (`id` breaks ties so offset pages never skip a row). Only the columns a
/// card prints: no marksheet photos or grader columns.
Future<List<Marks>> _loadMarksPage(String studentId, PageRequest<Marks> page) async {
  final data = await supabase
      .from('marks')
      .select('id, exam_id, student_id, score, remarks, created_at, exam:exams(name, description, total_marks, exam_date, batch:batches(name))')
      .eq('student_id', studentId)
      .order('created_at', ascending: false)
      .order('id', ascending: true)
      .range(page.from, page.to);
  return data.map(Marks.fromJson).toList();
}

Color _gradeColor(double p) =>
    p >= 90 ? Palette.emerald[500]! : p >= 80 ? Palette.green[500]! : p >= 70 ? Palette.blue[500]! : p >= 60 ? Palette.amber[500]! : p >= 40 ? Palette.orange[500]! : Palette.red[500]!;
Color _barColor(double p) => p >= 80 ? Palette.green[500]! : p >= 60 ? Palette.blue[500]! : p >= 40 ? Palette.amber[500]! : Palette.red[500]!;
String _letterGrade(double p) => p >= 90 ? 'A+' : p >= 80 ? 'A' : p >= 70 ? 'B+' : p >= 60 ? 'B' : p >= 50 ? 'C' : p >= 40 ? 'D' : 'F';

double _pctOf(Marks m) => (m.score / _totalOf(m.exam)) * 100;

/// JS prints 46 as "46" and 46.5 as "46.5".
String _n(num v) => v == v.truncate() ? v.toInt().toString() : v.toString();

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;

class ParentResultsScreen extends HookConsumerWidget {
  const ParentResultsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ls = useLinkedStudents(ref);
    final sid = ls.selectedId;
    // Numbers: one narrow read over every exam. Rows: a page at a time, first page cached per child.
    final statsQ = useAsyncData<ResultStats>(
      () => _loadStats(sid!),
      cacheKey: 'parent-results-stats:${ls.uid}:$sid',
      keys: [sid],
      enabled: sid != null,
      encode: (v) => v.toJson(),
      decode: (j) => ResultStats.fromJson((j as Map).cast<String, dynamic>()),
    );
    final paged = usePagedQuery<Marks>(
      (page) => _loadMarksPage(sid!, page),
      cacheKey: 'parent-results:${ls.uid}:$sid',
      keys: [sid],
      enabled: sid != null,
      idOf: (m) => m.id,
      decodeItem: (j) => Marks.fromJson((j as Map).cast<String, dynamic>()),
      encodeItem: (m) => m.raw,
    );
    // Until THIS child's data is in, the previous child's must not show under the new name.
    final stats = statsQ.data?.studentId == sid ? statsQ.data : null;
    final marks = useMemoized(() => [for (final m in paged.items) if (m.studentId == sid) m], [paged.items, sid]);
    final loaded = !paged.loading && paged.error == null || marks.isNotEmpty;
    final expanded = useState<String?>(null);
    Future<void> refresh() async {
      await Future.wait([ls.refresh(), statsQ.refresh(), paged.refresh()]);
    }

    List<Widget> list() {
      if (!loaded) return [paged.error != null ? ErrorState(error: paged.error, onRetry: paged.refetch) : const SkeletonList(count: 3, lines: 2)];
      if (marks.isEmpty) return [EmptyState(title: 'No exam results available yet', icon: Icon(LucideIcons.bookOpen, size: 26, color: c.mutedForeground))];
      return [
        for (final m in marks)
          ResultCard(key: ValueKey(m.id), mark: m, open: expanded.value == m.id, onToggle: () => expanded.value = expanded.value == m.id ? null : m.id),
        PagedFooter(data: paged, auto: false),
      ];
    }

    final avg = stats?.average ?? 0.0;
    return AppScreen(
      refreshing: ls.refreshing || paged.refreshing,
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
              StatTile(label: 'Total Exams', value: stats?.total ?? 0, color: Palette.blue[500], icon: Icon(LucideIcons.bookOpen, size: 20, color: Palette.blue[500])),
              StatTile(label: 'Average', value: '${avg.toStringAsFixed(1)}%', color: _gradeColor(avg), icon: Icon(LucideIcons.trophy, size: 20, color: Palette.amber[500])),
              StatTile(label: 'Highest', value: '${(stats?.highest ?? 0.0).toStringAsFixed(1)}%', color: Palette.green[500], icon: Icon(LucideIcons.trendingUp, size: 20, color: Palette.green[500])),
              StatTile(label: 'Lowest', value: '${(stats?.lowest ?? 0.0).toStringAsFixed(1)}%', color: Palette.red[500], icon: Icon(LucideIcons.trendingDown, size: 20, color: Palette.red[500])),
            ]),
            ...list(),
            const ReadOnlyNotice(text: 'This is a read-only view. Contact the tuition center for any result queries.'),
          ],
        ],
      ),
    );
  }
}

/// One exam result; tap to expand the score bar, description and the teacher's remarks.
class ResultCard extends ConsumerWidget {
  final Marks mark;
  final bool open;
  final VoidCallback onToggle;
  const ResultCard({super.key, required this.mark, required this.open, required this.onToggle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final m = mark;
    final total = _totalOf(m.exam);
    final pct = _pctOf(m);
    final col = _gradeColor(pct);
    final exam = m.exam;
    final batch = exam?['batch'];
    final batchName = batch is Map ? _str(batch['name']) : null;
    final examDate = _str(exam?['exam_date']);
    final description = _str(exam?['description']);
    final remarks = _str(m.remarks);
    final name = _str(exam?['name']) ?? 'Exam';
    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: col.withValues(alpha: isDark ? 0.1 : 0.08),
          border: Border.all(color: col.withValues(alpha: 0.3)),
          borderRadius: BorderRadius.circular(Radii.xl),
          boxShadow: shadows ? Shadows.card : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: open,
              label: '$name, ${_n(m.score)} out of ${_n(total)}, grade ${_letterGrade(pct)}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onToggle,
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
                        child: FittedBox(fit: BoxFit.scaleDown, child: AppText(_letterGrade(pct), variant: TextVariant.heading, color: col, maxLines: 1)),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(name, variant: TextVariant.subheading, maxLines: 2),
                            AppText('${batchName ?? 'Batch'} • ${examDate != null ? formatDisplayDate(examDate) : 'Date unknown'}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          AppText('${_n(m.score)}/${_n(total)}', variant: TextVariant.heading, color: col, maxLines: 1),
                          AppText('${pct.toStringAsFixed(1)}%', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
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
  }
}
