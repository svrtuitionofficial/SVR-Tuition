/// Port of RN `screens/student/ResultsScreen.tsx` (student "Results" tab; body only, AppHeader from the shell).
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/device_profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'homework/homework_shared.dart' show AmbientOrb;
import 'paging/paged_by_ids.dart';
import 'results/result_card.dart';
import 'results/result_detail_sheet.dart';
import 'results/results_data.dart';
import 'results/subject_trends.dart';

export 'results/results_data.dart' show getSubjectMeta, parseGradeValue;

class _Section {
  final String title;
  final List<ResultItem> data;
  const _Section(this.title, this.data);
}

/// Flattened SectionList rows (header + section titles + items) for a lazy ListView.
sealed class _Row {
  const _Row();
}

class _HeaderRow extends _Row {
  const _HeaderRow();
}

class _SectionRow extends _Row {
  final String title;
  const _SectionRow(this.title);
}

class _ItemRow extends _Row {
  final ResultItem item;
  const _ItemRow(this.item);
}

class _EmptyRow extends _Row {
  const _EmptyRow();
}

class _FooterRow extends _Row {
  const _FooterRow();
}

class _AnimatedScore extends HookWidget {
  final num value;
  final TextStyle style;
  const _AnimatedScore({required this.value, required this.style});

  @override
  Widget build(BuildContext context) => Text('${useCountUp(value, duration: 800)}%', style: style);
}

class StudentResultsScreen extends HookConsumerWidget {
  const StudentResultsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider);
    final layout = useLayout();
    final profile = ref.watch(profileProvider);
    final uid = profile!.id;

    // The index: every evaluation, narrow (statistics, pills, search and order). Cards load a page at a time.
    final d = useAsyncData<StudentResultsData>(
      () => loadStudentResults(uid),
      cacheKey: 'student-results-index:$uid',
      keys: [uid],
      decode: StudentResultsData.fromJson,
      encode: (v) => v.toJson(),
    );
    final data = d.data;
    final search = useState('');
    final searchCtl = useTextEditingController();
    final cat = useState<ResultCategory?>(null); // null = 'all'

    final results = data?.results ?? const <ResultItem>[];
    final stats = data?.stats;
    // Per-subject trend from the index already loaded (no request).
    final trends = useMemoized(() => subjectTrends(results), [results]);

    // Filter and search run on the index (every row, no request); only the visible page is completed with
    // its marksheets.
    final query = (useDebounced(search.value, const Duration(milliseconds: 300)) ?? search.value).trim().toLowerCase();
    final ids = useMemoized(
      () => [
        for (final r in results)
          if ((cat.value == null || r.category == cat.value) && (query.isEmpty || [r.title, r.batchName, r.remarks].any((v) => (v ?? '').toLowerCase().contains(query)))) r.id,
      ],
      [results, query, cat.value],
    );
    final byId = useMemoized(() => {for (final r in results) r.id: r}, [results]);
    final paged = usePagedByIds<ResultItem>(
      ids,
      (page) async {
        final rows = [for (final id in page) ?byId[id]];
        try {
          return await loadResultRows(rows);
        } catch (e) {
          // Offline: the marks themselves are all in the index — show them, the marksheet link comes later.
          if (isNetworkError(e)) return rows;
          rethrow;
        }
      },
      idOf: (r) => r.id,
      cacheKey: query.isEmpty ? 'student-results:$uid:${cat.value?.name ?? 'all'}' : null,
      keys: [uid, cat.value, query],
      enabled: data != null && ids.isNotEmpty,
      decodeItem: (j) => ResultItem.fromJson((j as Map).cast<String, dynamic>()),
      encodeItem: (r) => r.toJson(),
    );

    final sections = useMemoized(() {
      final groups = <String, List<ResultItem>>{};
      for (final r in paged.items) {
        final k = r.date != null && r.date!.isNotEmpty ? (r.date!.length > 10 ? r.date!.substring(0, 10) : r.date!) : 'unscheduled';
        (groups[k] ??= []).add(r);
      }
      final keys = groups.keys.toList()
        ..sort((a, b) => a == 'unscheduled'
            ? 1
            : b == 'unscheduled'
                ? -1
                : b.compareTo(a));
      return [for (final k in keys) _Section(groupHeader(k), groups[k]!)];
    }, [paged.items]);

    final rows = useMemoized(() {
      final out = <_Row>[const _HeaderRow()];
      if (sections.isEmpty) {
        out.add(const _EmptyRow());
      } else {
        for (final s in sections) {
          out.add(_SectionRow(s.title));
          out.addAll(s.data.map(_ItemRow.new));
        }
        out.add(const _FooterRow());
      }
      return out;
    }, [sections]);

    final pills = <(ResultCategory?, String)>[
      (null, 'All (${results.length})'),
      (ResultCategory.tuition, 'Tuition'),
      (ResultCategory.school, 'School'),
      (ResultCategory.test, 'Test Papers'),
      (ResultCategory.quiz, 'Quizzes'),
      (ResultCategory.homework, 'Homework'),
    ];

    final statCaption = TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Palette.slate[400]);
    final statSub = TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: c.mutedForeground);
    TextStyle statValue(Color color) => TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -0.3, color: color);

    Widget statTile(List<Widget> children) => Container(
          padding: const EdgeInsets.all(Spacing.sm),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!), boxShadow: perf.shadows ? Shadows.card : null),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: children),
        );

    // Three-up on phones and tablets; stacked on very narrow phones where 90 dp tiles cannot hold the labels.
    Widget statRow(List<Widget> tiles) => layout.isSmall
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.xs, children: tiles)
        : Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.xs, children: [for (final t in tiles) Expanded(child: t)]);

    Widget heroPill(IconData icon, String text, Color fg, Color bg, Color border) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.full), border: Border.all(color: border)),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [Icon(icon, size: 11, color: fg), Text(text, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg))]),
        );

    Widget header() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            // 1. Hero Banner with Pastel Gradient & 3D Illustration
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(30, 27, 75, 0.5) : const Color(0xfff6f7fe),
                borderRadius: BorderRadius.circular(Radii.xxl),
                border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!),
                boxShadow: perf.shadows ? Shadows.card : null,
              ),
              child: Stack(
                children: [
                  AmbientOrb(size: 140, color: Palette.indigo[500]!, opacity: isDark ? 0.16 : 0.1, top: -20, right: -20),
                  AmbientOrb(size: 120, color: Palette.purple[500]!, opacity: isDark ? 0.14 : 0.08, bottom: -20, left: -20),
                  Padding(
                    padding: const EdgeInsets.all(Spacing.md),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: Spacing.xs,
                            children: [
                              Row(
                                spacing: 8,
                                children: [
                                  Container(width: 32, height: 32, decoration: BoxDecoration(color: resultsAccent, borderRadius: BorderRadius.circular(10)), child: const Center(child: Icon(LucideIcons.award, size: 17, color: Palette.white))),
                                  Flexible(child: Text('Exam Results', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, letterSpacing: -0.3, color: c.foreground))),
                                ],
                              ),
                              const AppText('Track your grades, exam evaluations & scores', variant: TextVariant.caption, tone: TextTone.muted),
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    heroPill(LucideIcons.fileText, '${results.length} Evaluated', Palette.indigo[isDark ? 300 : 700]!, isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[50]!, isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : Palette.indigo[200]!),
                                    // Nothing graded yet is not a 100% average.
                                    heroPill(LucideIcons.percent, stats != null && stats.numericResultCount > 0 ? '${numStr(stats.averageScore)}% Avg' : '— Avg', Palette.emerald[isDark ? 300 : 700]!, isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50]!, isDark ? const Color.fromRGBO(16, 185, 129, 0.35) : Palette.emerald[200]!),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Right 3D Vector Illustration (static: rasterised once)
                        const IgnorePointer(child: RepaintBoundary(child: ReportCardIllustration())),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Performance Summary Overview Strip
            if (stats != null && stats.totalExams > 0)
              statRow([
                  // Tile 1: Average Score with Trend
                  statTile([
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: Text('AVERAGE', style: statCaption, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (stats.recentTrend != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: stats.recentTrend! >= 0 ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50]) : (isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : Palette.rose[50]),
                              borderRadius: BorderRadius.circular(Radii.sm),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 2,
                              children: [
                                Icon(stats.recentTrend! >= 0 ? LucideIcons.trendingUp : LucideIcons.trendingDown, size: 10, color: stats.recentTrend! >= 0 ? Palette.emerald[600] : Palette.rose[600]),
                                Text(
                                  stats.recentTrend! > 0 ? '+${numStr(stats.recentTrend)}%' : '${numStr(stats.recentTrend)}%',
                                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: stats.recentTrend! >= 0 ? Palette.emerald[600] : Palette.rose[600]),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    stats.averageScore != 0 ? _AnimatedScore(value: stats.averageScore, style: statValue(c.foreground)) : Text('—', style: statValue(c.foreground)),
                    Text('${stats.numericResultCount} tests graded', style: statSub),
                  ]),
                  // Tile 2: Pass Rate
                  statTile([
                    Text('PASS RATE', style: statCaption),
                    stats.numericResultCount > 0
                        ? _AnimatedScore(value: (stats.passCount / stats.numericResultCount * 100).round(), style: statValue(Palette.emerald[isDark ? 400 : 600]!))
                        : Text('—', style: statValue(Palette.emerald[isDark ? 400 : 600]!)),
                    Text('${stats.passCount} pass / ${stats.numericResultCount} total', style: statSub),
                  ]),
                  // Tile 3: Highest Score
                  statTile([
                    Text('HIGHEST', style: statCaption),
                    stats.highestScore != 0 ? _AnimatedScore(value: stats.highestScore, style: statValue(Palette.indigo[isDark ? 400 : 600]!)) : Text('—', style: statValue(Palette.indigo[isDark ? 400 : 600]!)),
                    Text('Personal best', style: statSub),
                  ]),
              ]),

            // 2b. By subject: sparkline + change since the previous test.
            if (trends.isNotEmpty) Reveal(delay: 60, once: 'results-by-subject', child: SubjectTrendsSection(trends: trends)),

            // 3. Sleek Search Input
            AppInput(
              placeholder: 'Search results & exams...',
              controller: searchCtl,
              onChanged: (v) => search.value = v,
              left: Icon(LucideIcons.search, size: 17, color: c.mutedForeground),
              right: search.value.isNotEmpty
                  ? Semantics(
                      button: true,
                      label: 'Clear search',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          searchCtl.clear();
                          search.value = '';
                        },
                        child: Padding(padding: const EdgeInsets.all(8), child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                      ),
                    )
                  : null,
            ),

            // 4. Filter Pills Tabs
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                spacing: 6,
                children: [
                  for (final (v, label) in pills)
                    () {
                      final isSel = cat.value == v;
                      return Tap(
                        onTap: () => cat.value = v,
                        semanticsLabel: 'Filter by $label',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: isSel ? resultsAccent : (isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : c.card),
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: isSel ? resultsAccent : (isDark ? c.cardBorder : Palette.slate[200]!)),
                            boxShadow: perf.shadows ? Shadows.card : null,
                          ),
                          child: Text(label, style: TextStyle(fontSize: 11.5, color: isSel ? Palette.white : c.foreground, fontWeight: isSel ? FontWeight.w800 : FontWeight.w600)),
                        ),
                      );
                    }(),
                ],
              ),
            ),
          ],
        );

    Widget empty() {
      if (d.loading && data == null) return const SkeletonList(count: 5);
      if (d.error != null && data == null) return ErrorState(title: 'Failed to load results', error: d.error, onRetry: d.refetch);
      if (paged.error != null) return ErrorState(title: 'Failed to load results', error: paged.error, onRetry: paged.refetch);
      if (paged.loading) return const SkeletonList(count: 5);
      return Container(
        margin: const EdgeInsets.symmetric(vertical: Spacing.md),
        padding: const EdgeInsets.all(Spacing.xxl),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xxl), border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!), boxShadow: perf.shadows ? Shadows.card : null),
        child: Column(
          spacing: Spacing.sm,
          children: [
            Container(
              width: 60,
              height: 60,
              margin: const EdgeInsets.only(bottom: 2),
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50],
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!),
              ),
              child: Center(child: Icon(LucideIcons.award, size: 28, color: Palette.indigo[600])),
            ),
            Text('No evaluations found', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c.foreground)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                search.value.isNotEmpty ? 'No academic evaluations match "${search.value}".' : 'There are currently no evaluations matching your selected filter.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, height: 17 / 12, color: c.mutedForeground),
              ),
            ),
            // What to do next: clear the search / filter, or — nothing graded yet — go take a test or quiz.
            if (search.value.isNotEmpty || cat.value != null)
              AppButton(
                title: 'Show all results',
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                onPressed: () {
                  searchCtl.clear();
                  search.value = '';
                  cat.value = null;
                },
              )
            else if (results.isEmpty) ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text('Scores land here once a tutor grades a test, quiz or homework you handed in.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, height: 17 / 12, color: c.mutedForeground)),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  AppButton(title: 'Take a quiz', variant: ButtonVariant.primary, size: ButtonSize.sm, onPressed: () => context.push('/student/quizzes')),
                  AppButton(title: 'Test papers', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => context.push('/student/test-papers')),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return AppScreen(
      scroll: false,
      padded: false,
      child: RefreshIndicator(
        onRefresh: () => Future.wait([d.refresh(), paged.refresh()]),
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
          addAutomaticKeepAlives: false,
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          itemCount: rows.length,
          separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
          itemBuilder: (context, i) => switch (rows[i]) {
            _HeaderRow() => header(),
            _SectionRow(:final title) => ResultSectionHeader(title: title),
            _ItemRow(:final item) => ResultCard(key: ValueKey(item.id), r: item, onOpen: () => showResultDetailSheet(context, item)),
            _EmptyRow() => empty(),
            _FooterRow() => PagedFooter(data: paged),
          },
        ),
      ),
    );
  }
}
