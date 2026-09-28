import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/device_profile.dart';
import '../../lib/file_validation.dart';
import '../../lib/files.dart';
import '../../lib/upload.dart';
import '../../models/models.dart' hide FileEntityType, fileSizeLimits, allowedExtensions, maxFilesPerEntity;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'question_papers/illustrations.dart';
import 'question_papers/papers_top_nav.dart';
import 'paging/paged_by_ids.dart';
import 'test_papers/paper_card.dart';
import 'test_papers/paper_sheets.dart';
import 'test_papers/papers_data.dart';
import 'test_papers/papers_index.dart';

typedef _Tab = PaperStatusTab;

class _Section {
  final String title;
  final List<Paper> data;
  const _Section(this.title, this.data);
}

class StudentTestPapersScreen extends HookConsumerWidget {
  const StudentTestPapersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final perf = ref.watch(perfProvider);
    final layout = useLayout();
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    // Numbers (three metrics, tab counts, order) from the narrow index; cards a page of rows at a time.
    final index = useAsyncData<PapersIndex>(
      () => loadPapersIndex(uid),
      cacheKey: 'student-test-papers-index:$uid',
      keys: [uid],
      encode: (v) => v.toJson(),
      decode: (j) => PapersIndex.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final idx = index.data;

    final tab = useState(_Tab.all);
    final search = useState('');
    final batchFilter = useState('all'); // 'all' | 'personal' | batchId
    final uploadingId = useState<String?>(null);

    // Title / description are searched on the server once typing pauses; batch name and subject on the index.
    final query = (useDebounced(search.value, const Duration(milliseconds: 350)) ?? search.value).trim().toLowerCase();
    final found = useAsyncData<({String query, Set<String> ids})>(
      () async => (query: query, ids: await searchPaperIds(uid, query)),
      keys: [uid, query],
      enabled: query.isNotEmpty,
      refetchOnFocus: false,
    );
    final matchIds = query.isEmpty ? const <String>{} : (found.data?.query == query ? found.data!.ids : null);

    final view = useMemoized(
      () => idx == null ? PapersView.empty : buildPapersView(idx, tab: tab.value, batchFilter: batchFilter.value, query: query, matchIds: matchIds ?? const {}),
      [idx, tab.value, batchFilter.value, query, matchIds],
    );
    final batches = idx?.batches ?? const <Batch>[];
    final batchById = useMemoized(() => {for (final b in batches) b.id: b}, [idx]);
    final filterKey = '${tab.value.name}:${batchFilter.value}';
    final paged = usePagedByIds<Paper>(
      view.ids,
      (ids) => loadPaperRows(uid, ids, batchById),
      idOf: (p) => p.id,
      cacheKey: query.isEmpty ? 'student-test-papers:$uid:$filterKey' : null,
      keys: [uid, filterKey, query],
      enabled: idx != null && matchIds != null && view.ids.isNotEmpty,
      decodeItem: (j) => Paper.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (p) => p.toJson(),
    );
    final papers = paged.items;
    final pendingCount = view.pending;
    final submittedCount = view.submitted;
    final hasPersonal = view.hasPersonal;

    // Rows arrive newest first, so the date sections only ever grow at the end as pages load.
    final sections = useMemoized(() {
      final groups = <String, List<Paper>>{};
      for (final p in papers) {
        (groups[p.testDate.isNotEmpty ? p.testDate : 'unscheduled'] ??= []).add(p);
      }
      final keys = groups.keys.toList()
        ..sort((a, b) => a == 'unscheduled' ? 1 : b == 'unscheduled' ? -1 : b.compareTo(a));
      return [for (final k in keys) _Section(dateHeader(k), groups[k]!)];
    }, [papers]);

    Future<void> refreshAll() => Future.wait([index.refresh(), paged.refresh()]);
    // The latest pager for callbacks that finish after an upload: an older one would write back an older list.
    final pagedRef = useRef(paged)..value = paged;

    // An answer sheet that just went through: index and card are patched in place (counts move at once,
    // loaded pages stay), then the index is re-read.
    Future<void> markSubmitted(String paperId) async {
      index.setData((prev) => prev == null ? prev : PapersIndex(batches: prev.batches, refs: prev.refs, submitted: {...prev.submitted, paperId}));
      try {
        final fresh = await loadPaperRows(uid, [paperId], batchById);
        if (fresh.isNotEmpty && context.mounted) pagedRef.value.update((items) => [for (final p in items) p.id == paperId ? fresh.first : p]);
      } catch (_) {
        // The re-read below (or the next refresh) brings the row.
      }
      if (context.mounted) await index.refetch();
    }

    Future<void> downloadPaper(Paper p) async {
      try {
        await downloadAndShare('/api/test-papers/${p.id}/view?mode=download', '${p.title}.pdf');
      } catch (e) {
        toast.error(errorMessage(e, 'Unable to download paper'));
      }
    }

    Future<void> viewSubmission(Paper p) async {
      if (p.submission == null) return;
      try {
        await openFile('/api/test-submissions/${p.submission!.id}/view');
      } catch (e) {
        toast.error(errorMessage(e, 'Unable to open submission'));
      }
    }

    Future<void> uploadSheet(Paper p, [BuildContext? sheetContext]) async {
      if (p.isTuition) {
        toast.error('This is an in-class tuition test. Submission is evaluated physically.');
        return;
      }
      final file = await pickAttachment(context, documentExtensions: const ['pdf', 'jpg', 'jpeg', 'png']);
      if (file == null) return;
      final v = validateFile(file, FileEntityType.testSubmission);
      if (!v.valid) {
        toast.error(v.error ?? 'Invalid file');
        return;
      }
      uploadingId.value = p.id;
      try {
        // The signed-in profile is already in memory; no round trip for the name.
        final fullName = ref.read(profileProvider)?.fullName;
        final studentName = fullName?.isNotEmpty == true ? fullName! : 'Student';
        // A dropped connection mid-upload is tried once more before the student has to.
        final up = await withRetry(() => uploadFile(file, UploadEntityType.testSubmission, subPath: '${p.title}/$studentName'), retries: 1);
        final res = await api<Map<String, dynamic>?>(
          '/api/student/test-submissions/submit',
          method: 'POST',
          body: {'testPaperId': p.id, 'fileUrl': up.url, 'fileName': up.fileName.isNotEmpty ? up.fileName : file.name},
        );
        final submissionId = (res?['data'] as Map?)?['id'];
        api<Object?>(
          '/api/test-submissions/notify',
          method: 'POST',
          body: {'testPaperId': p.id, 'testPaperTitle': p.title, 'studentName': studentName, 'submissionId': submissionId},
        ).catchError((_) => null);
        toast.success('Answer sheet submitted successfully!');
        if (sheetContext != null && sheetContext.mounted) Navigator.of(sheetContext).pop();
        await markSubmitted(p.id);
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to submit answer sheet'));
      } finally {
        uploadingId.value = null;
      }
    }

    void openDetail(Paper p) => showPaperDetailSheet(context, detail: p, uploadingId: uploadingId, onUpload: uploadSheet, onDownload: downloadPaper);

    final tabs = [
      (v: _Tab.all, label: 'All Tests', count: view.total, color: Palette.slate[900]!),
      (v: _Tab.pending, label: 'Pending Sheets', count: pendingCount, color: Palette.amber[600]!),
      (v: _Tab.submitted, label: 'Submitted', count: submittedCount, color: Palette.emerald[600]!),
    ];
    final activeBatch = batches.where((b) => b.id == batchFilter.value).firstOrNull;

    Widget metricTile({required Color bg, required Color border, required String caption, required Color captionColor, required String number, required Color numberColor, bool dot = false}) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 10),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: border), boxShadow: perf.shadows ? Shadows.card : null),
          child: Column(
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (dot) Container(width: 5, height: 5, decoration: BoxDecoration(color: Palette.amber[500], shape: BoxShape.circle)),
                  Flexible(child: AppText(caption, fontSize: 9, fontWeight: FontWeight.w800, color: captionColor, maxLines: 1, style: const TextStyle(letterSpacing: 0.6))),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AppText(number, fontSize: 20, fontWeight: FontWeight.w900, color: numberColor, style: const TextStyle(letterSpacing: -0.4)),
              ),
            ],
          ),
        );

    // Three metrics side by side; stacked on very narrow phones.
    Widget metricRow(List<Widget> tiles) => layout.isSmall
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: tiles)
        : Row(spacing: Spacing.sm, children: [for (final t in tiles) Expanded(child: t)]);

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Same destination as the AppBar back arrow: pop when there is a stack, else the Papers Hub.
        PapersTopNav(active: PapersTab.testPapers, onBack: () => context.canPop() ? context.pop() : context.go('/student/papers')),

        // Glowing hero card with 3 quick metrics
        GlowCard(
          color: isDark ? const Color.fromRGBO(30, 27, 75, 0.45) : const Color(0xfffaf8ff),
          borderColor: isDark ? const Color.fromRGBO(147, 51, 234, 0.25) : Palette.purple[200]!,
          margin: const EdgeInsets.only(bottom: Spacing.xs),
          orbs: [
            AmbientOrb(color: Palette.purple[500]!, opacity: isDark ? 0.16 : 0.1, size: 140, top: -20, right: -20),
            AmbientOrb(color: Palette.indigo[500]!, opacity: isDark ? 0.12 : 0.08, size: 120, bottom: -20, left: -20),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: isDark ? const Color.fromRGBO(147, 51, 234, 0.16) : const Color(0xfffaf5ff),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: isDark ? const Color.fromRGBO(147, 51, 234, 0.35) : Palette.purple[200]!),
                      boxShadow: perf.shadows ? Shadows.card : null,
                    ),
                    alignment: Alignment.center,
                    child: clipboardSvg(),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText('Exam & Test Papers', fontSize: 18, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.3)),
                        const AppText('Download papers, submit answer sheets & check grades', variant: TextVariant.caption, tone: TextTone.muted),
                      ],
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(top: Spacing.md),
                child: metricRow([
                    metricTile(
                      bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : const Color(0xfff5f7ff),
                      border: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!,
                      caption: 'TOTAL TESTS',
                      captionColor: Palette.indigo[isDark ? 300 : 700]!,
                      number: '${view.total}',
                      numberColor: Palette.indigo[isDark ? 400 : 700]!,
                    ),
                    metricTile(
                      bg: pendingCount > 0 ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.14) : const Color(0xfffffbeb)) : (isDark ? const Color.fromRGBO(255, 255, 255, 0.04) : Palette.white),
                      border: pendingCount > 0 ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!) : (isDark ? c.cardBorder : Palette.slate[200]!),
                      caption: 'PENDING',
                      captionColor: pendingCount > 0 ? Palette.amber[isDark ? 400 : 700]! : c.mutedForeground,
                      number: '$pendingCount',
                      numberColor: pendingCount > 0 ? Palette.amber[isDark ? 400 : 700]! : c.foreground,
                      dot: pendingCount > 0,
                    ),
                    metricTile(
                      bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : const Color(0xfff0fdf4),
                      border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!,
                      caption: 'SUBMITTED',
                      captionColor: Palette.emerald[isDark ? 400 : 700]!,
                      number: '$submittedCount',
                      numberColor: Palette.emerald[isDark ? 400 : 700]!,
                    ),
                ]),
              ),
            ],
          ),
        ),

        // Search & Batch Filter Toolbar
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppInput(
                placeholder: 'Search by subject, title or batch...',
                value: search.value,
                onChanged: (v) => search.value = v,
                left: Icon(LucideIcons.search, size: 17, color: c.mutedForeground),
                right: search.value.isNotEmpty
                    ? Semantics(
                        button: true,
                        label: 'Clear search',
                        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => search.value = '', child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                      )
                    : null,
              ),
            ),
            Tap(
              semanticsLabel: 'Filter by batch',
              onTap: () async {
                final picked = await showBatchFilterSheet(context, current: batchFilter.value, hasPersonal: hasPersonal, batches: batches);
                if (picked != null) batchFilter.value = picked;
              },
              child: Container(
                  width: kTouchTarget,
                  height: kTouchTarget,
                  decoration: BoxDecoration(
                    color: batchFilter.value != 'all' ? Palette.indigo[600] : c.card,
                    borderRadius: BorderRadius.circular(Radii.xl),
                    border: Border.all(color: batchFilter.value != 'all' ? Palette.indigo[600]! : isDark ? c.cardBorder : Palette.slate[200]!),
                    boxShadow: perf.shadows ? Shadows.card : null,
                  ),
                  child: Icon(LucideIcons.slidersHorizontal, size: 17, color: batchFilter.value != 'all' ? Palette.white : c.mutedForeground),
                ),
              ),
          ],
        ),

        // Status Tabs Row
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final t in tabs)
                    () {
                      final selected = tab.value == t.v;
                      return Semantics(
                        selected: selected,
                        child: Tap(
                          onTap: () => tab.value = t.v,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                            decoration: BoxDecoration(
                              color: selected ? t.color : isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
                              borderRadius: BorderRadius.circular(Radii.full),
                              border: Border.all(color: selected ? t.color : isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
                              boxShadow: selected && perf.shadows ? Shadows.card : null,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                AppText(t.label, fontSize: 12, fontWeight: selected ? FontWeight.w800 : FontWeight.w600, color: selected ? Palette.white : isDark ? Palette.slate[300] : Palette.slate[700]),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: selected ? const Color.fromRGBO(255, 255, 255, 0.22) : isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200],
                                    borderRadius: BorderRadius.circular(Radii.full),
                                  ),
                                  child: AppText('${t.count}', fontSize: 10, fontWeight: FontWeight.w800, color: selected ? Palette.white : isDark ? Palette.slate[300] : Palette.slate[600]),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }(),
                ],
              ),
            ),
            if (batchFilter.value != 'all')
              Tap(
                onTap: () => batchFilter.value = 'all',
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      AppText('Clear Filter', fontSize: 11, fontWeight: FontWeight.w800, color: Palette.indigo[isDark ? 400 : 600]),
                      Icon(LucideIcons.x, size: 12, color: Palette.indigo[isDark ? 400 : 600]),
                    ],
                  ),
                ),
              ),
          ],
        ),

        if (activeBatch != null || batchFilter.value == 'personal')
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text.rich(
              TextSpan(
                text: 'Filtered by: ',
                style: textStyleFor(TextVariant.small, c, TextTone.muted),
                children: [
                  TextSpan(
                    text: batchFilter.value == 'personal' ? 'Personal Tests' : '${activeBatch!.name} • ${activeBatch.subject}',
                    style: textStyleFor(TextVariant.small, c).copyWith(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    Widget sectionHeader(String title) => Padding(
          padding: const EdgeInsets.only(top: Spacing.xs),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Flexible(
                child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
                  borderRadius: BorderRadius.circular(Radii.full),
                  border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    Icon(LucideIcons.calendar, size: 11, color: c.mutedForeground),
                    Flexible(child: AppText(title.toUpperCase(), fontSize: 10, fontWeight: FontWeight.w800, color: c.mutedForeground, maxLines: 1, style: const TextStyle(letterSpacing: 0.5))),
                  ],
                ),
              ),
              ),
              Expanded(child: Container(height: 1 / MediaQuery.devicePixelRatioOf(context), color: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.slate[200])),
            ],
          ),
        );

    Widget empty() {
      if (index.loading && idx == null) return const SkeletonList(count: 3, lines: 2);
      if (index.error != null && idx == null) return ErrorState(error: index.error, onRetry: index.refetch);
      // Search still on its way, or the first page of this tab.
      if (matchIds == null) return found.error != null ? ErrorState(error: found.error, onRetry: found.refetch) : const SkeletonList(count: 3, lines: 2);
      if (paged.error != null) return ErrorState(error: paged.error, onRetry: paged.refetch);
      if (paged.loading) return const SkeletonList(count: 3, lines: 2);
      return GlowCard(
        color: c.card,
        borderColor: isDark ? c.border : Palette.slate[200]!,
        dashed: true,
        shadow: null,
        padding: const EdgeInsets.all(Spacing.xxl),
        child: Column(
          spacing: Spacing.sm,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(147, 51, 234, 0.15) : Palette.purple[50], borderRadius: BorderRadius.circular(18)),
              child: Icon(LucideIcons.fileSpreadsheet, size: 28, color: Palette.purple[600]),
            ),
            AppText(view.total == 0 ? 'No test papers assigned yet' : 'No test papers found', fontSize: 16, fontWeight: FontWeight.w900, color: c.foreground),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: AppText(
                view.total == 0
                    ? 'You are not enrolled in a batch with test papers yet. They appear here as soon as a tutor assigns one.'
                    : tab.value == _Tab.pending
                        ? 'All pending answer sheets have been submitted! 🎉'
                        : 'No test papers found matching your search or filters.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
                textAlign: TextAlign.center,
              ),
            ),
            // What to do next: practise with a quiz while nothing is waiting here.
            if (view.total == 0 || tab.value == _Tab.pending)
              AppButton(
                title: 'Practice a quiz',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                onPressed: () => context.push('/student/quizzes'),
                icon: Icon(LucideIcons.listChecks, size: 14, color: c.foreground),
              ),
          ],
        ),
      );
    }

    // Flattened section rows (data, not widgets): a search keystroke re-filters, it does not rebuild every
    // PaperCard, and the ListView only mounts the cards inside the cache extent.
    final rows = useMemoized(() {
      final out = <Object>[];
      for (final s in sections) {
        out.add(s.title);
        out.addAll(s.data);
      }
      return out;
    }, [sections]);
    // Header, then either the empty / loading / error block or the rows and the "next page" footer.
    final itemCount = 1 + (rows.isEmpty ? 1 : rows.length + 1);

    final uploading = uploadingId.value != null;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Test Papers'),
      // Android back while an answer sheet is uploading: keep the screen (and the in-flight submit) alive.
      body: PopScope(
        canPop: !uploading,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) toast.info('Upload in progress', 'Please wait for the answer sheet to finish saving.');
        },
        child: AppScreen(
          scroll: false,
          padded: false,
          child: RefreshIndicator(
            onRefresh: refreshAll,
            color: c.primary,
            backgroundColor: c.card,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
              addAutomaticKeepAlives: false,
              padding: EdgeInsets.all(Spacing.lg).copyWith(bottom: Spacing.xxl + MediaQuery.paddingOf(context).bottom),
              itemCount: itemCount,
              separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
              itemBuilder: (_, i) {
                if (i == 0) return header;
                if (rows.isEmpty) return empty();
                if (i > rows.length) return PagedFooter(data: paged);
                final row = rows[i - 1];
                if (row is String) return sectionHeader(row);
                final p = row as Paper;
                return PaperCard(
                  key: ValueKey(p.id),
                  paper: p,
                  busy: uploadingId.value == p.id,
                  onInfo: () => openDetail(p),
                  onDownload: () => downloadPaper(p),
                  onViewSubmission: () => viewSubmission(p),
                  onUpload: () => uploadSheet(p),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
