import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/offline_queue.dart';
import '../../lib/upload.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart' hide formatDateISO;
import 'homework/due_soon.dart';
import 'homework/hero_illustration.dart';
import 'homework/homework_card.dart';
import 'homework/homework_index.dart';
import 'homework/homework_item.dart';
import 'homework/homework_shared.dart';
import 'homework/submit_homework_sheet.dart';
import 'paging/paged_by_ids.dart';

typedef _Tab = HomeworkTab;

/// "Due soon" rows loaded at once (the header says how many more are in the list below).
const _dueSoonMax = 5;

class _LocalSub {
  final String fileUrl;
  final bool pending;
  const _LocalSub(this.fileUrl, {required this.pending});
}

class _Section {
  final String title;
  final List<HomeworkItem> items;
  const _Section(this.title, this.items);
}

class StudentHomeworkScreen extends HookConsumerWidget {
  const StudentHomeworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final perf = ref.watch(perfProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    // Numbers (tab counts, completion, section order) from the narrow index; cards a page of rows at a time.
    final index = useAsyncData<HomeworkIndex>(
      () => loadHomeworkIndex(uid),
      cacheKey: 'student-homework-index:$uid',
      keys: [uid],
      decode: (j) => HomeworkIndex.fromJson(Map<String, dynamic>.from(j as Map)),
      encode: (v) => v.toJson(),
    );
    final idx = index.data;
    final local = useState<Map<String, _LocalSub>>(const {});
    final tab = useState(_Tab.all);
    final searchCtl = useTextEditingController();
    final search = useState('');
    final selectedSubject = useState('all');
    final batchFilter = useState('all');
    final today = getTodayIST();
    // Set further down, once the page hook exists: what to do when a queued submission has gone through.
    final onSynced = useRef<void Function(String homeworkId)?>(null);

    // Title / description are searched on the server once typing pauses (they are not in the index); batch
    // name and subject match on the index. Results are tagged with their query so a slower, older answer
    // is never applied to newer text.
    final query = useDebouncedText(searchCtl, 350).trim().toLowerCase();
    final found = useAsyncData<({String query, Set<String> ids})>(
      () async => (query: query, ids: await searchHomeworkIds(uid, query)),
      keys: [uid, query],
      enabled: query.isNotEmpty,
      refetchOnFocus: false,
    );
    final matchIds = query.isEmpty ? const <String>{} : (found.data?.query == query ? found.data!.ids : null);

    // Restore queued (offline) submissions + listen for flush results
    Future<void> restoreQueued() async {
      final entries = await getQueuedEntries('homework-submit');
      final restored = <String, _LocalSub>{};
      for (final e in entries) {
        restored[e.meta.clientId] = _LocalSub(((e.body as Map?)?['fileUrl'] ?? '').toString(), pending: true);
      }
      if (restored.isNotEmpty && context.mounted) local.value = {...restored, ...local.value};
    }

    // This tab stays alive in the IndexedStack, so a submission queued on the view screen only shows up
    // as "Queued for sync" if the queue is re-read when the route becomes visible again.
    useRouteRefocus(() => restoreQueued());

    useEffect(() {
      restoreQueued();
      return onQueueEvent((event, entry, _) {
        if (entry.meta.kind != 'homework-submit') return;
        if (event == QueueEvent.flushed) {
          local.value = {...local.value}..remove(entry.meta.clientId);
          onSynced.value?.call(entry.meta.clientId);
        } else {
          local.value = {...local.value, entry.meta.clientId: _LocalSub(((entry.body as Map?)?['fileUrl'] ?? '').toString(), pending: false)};
          toast.error('Homework submission failed to sync. Please resubmit.');
        }
      });
    }, const []);

    final view = useMemoized(
      () => idx == null
          ? HomeworkView.empty
          : buildHomeworkView(
              idx,
              today: today,
              tab: tab.value,
              batchFilter: batchFilter.value,
              subject: selectedSubject.value,
              query: query,
              matchIds: matchIds ?? const {},
              localSubmitted: local.value.keys.toSet(),
            ),
      [idx, today, tab.value, batchFilter.value, selectedSubject.value, query, matchIds, local.value],
    );
    final batchById = useMemoized(() => {for (final b in idx?.batches ?? const <BatchLite>[]) b.id: b}, [idx]);
    final filterKey = '${tab.value.name}:${batchFilter.value}:${selectedSubject.value}';
    final paged = usePagedByIds<HomeworkItem>(
      view.ids,
      (ids) => loadHomeworkRows(uid, ids, batchById),
      idOf: (h) => h.id,
      // One cached first page per tab + filter: switching back repaints at once. Searches are not cached.
      cacheKey: query.isEmpty ? 'student-homework:$uid:$filterKey' : null,
      keys: [uid, filterKey, query],
      enabled: idx != null && matchIds != null && view.ids.isNotEmpty,
      decodeItem: (j) => HomeworkItem.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (h) => h.toJson(),
    );

    // "Due soon", pinned on the All tab (not while searching): the index says which, a handful of rows say what.
    final showSoon = tab.value == _Tab.all && query.isEmpty;
    final soonIds = useMemoized(
      () => idx == null || !showSoon ? const <String>[] : dueSoonIds(idx, today: today, batchFilter: batchFilter.value, subject: selectedSubject.value, localSubmitted: local.value.keys.toSet()),
      [idx, today, showSoon, batchFilter.value, selectedSubject.value, local.value],
    );
    final soonShown = soonIds.take(_dueSoonMax).toList();
    final soonKey = soonShown.join(',');
    final soon = useAsyncData<List<HomeworkItem>>(
      () => loadHomeworkRows(uid, soonShown, batchById),
      cacheKey: 'student-homework-soon:$uid',
      keys: [uid, soonKey],
      enabled: soonShown.isNotEmpty,
      decode: (j) => [for (final h in j as List) HomeworkItem.fromJson(Map<String, dynamic>.from(h as Map))],
      encode: (v) => [for (final h in v) h.toJson()],
    );
    // Rows follow the ids (a cached set or a just-submitted one drops out at once), in index order.
    final soonItems = useMemoized(() {
      final byId = {for (final h in soon.data ?? const <HomeworkItem>[]) h.id: h};
      return [for (final id in soonShown) ?byId[id]];
    }, [soon.data, soonKey]);

    final homework = useMemoized<List<HomeworkItem>>(() {
      return paged.items.map((h) {
        final ls = local.value[h.id];
        if (ls == null) return h;
        return h.withSubmission(Submission(
          id: 'pending-${h.id}',
          homeworkId: h.id,
          fileUrl: ls.fileUrl,
          submittedAt: DateTime.now().toUtc().toIso8601String(),
          isPending: ls.pending,
          isFailed: !ls.pending,
        ));
      }).toList();
    }, [paged.items, local.value]);

    final batches = view.batches;
    final availableSubjects = view.subjects;
    final pendingCount = view.pending;
    final overdueCount = view.overdue;
    final submittedCount = view.submitted;
    final completionRate = view.completionRate;

    // Rows arrive in the display order of the index (sections in order of first appearance), so grouping
    // the loaded rows gives the same sections as before; the next page only ever extends the last one.
    final sections = useMemoized<List<_Section>>(() {
      final groups = <String, List<HomeworkItem>>{};
      for (final hw in homework) {
        (groups[homeworkSection(submitted: hw.submission != null, dueDate: hw.dueDate, today: today)] ??= []).add(hw);
      }
      return [for (final e in groups.entries) _Section(e.key, e.value)];
    }, [homework, today]);

    Future<void> refreshAll() => Future.wait([index.refresh(), paged.refresh(), if (soonShown.isNotEmpty) soon.refresh()]);
    // The latest pager for callbacks that finish after an upload: an older one would write back an older list.
    final pagedRef = useRef(paged)..value = paged;

    // A submission that just went through: the index and the card are patched in place (counts and section
    // move at once, loaded pages stay), then the index is re-read in the background.
    Future<void> markSubmitted(String homeworkId) async {
      index.setData((prev) => prev == null ? prev : HomeworkIndex(batches: prev.batches, refs: prev.refs, submitted: {...prev.submitted, homeworkId}));
      try {
        final fresh = await loadHomeworkRows(uid, [homeworkId], batchById);
        if (fresh.isNotEmpty && context.mounted) pagedRef.value.update((items) => [for (final h in items) h.id == homeworkId ? fresh.first : h]);
      } catch (_) {
        // The background re-read below (or the next refresh) brings the row.
      }
      if (context.mounted) await index.refetch();
    }

    onSynced.value = markSubmitted;

    Future<void> submitWith(String homeworkId, String fileUrl, [bool resubmit = false]) async {
      final hwTitle = homework.where((h) => h.id == homeworkId).firstOrNull?.title ?? 'assignment';
      final res = await sendOrQueue<dynamic>(
        '/api/student/homework/submit',
        {'homeworkId': homeworkId, 'fileUrl': fileUrl},
        QueueMeta(kind: 'homework-submit', clientId: homeworkId, label: 'Homework: $hwTitle · ${resubmit ? 'resubmission' : 'submission'}'),
      );
      if (res.queued) {
        local.value = {...local.value, homeworkId: _LocalSub(fileUrl, pending: true)};
        toast.info('You are offline. Submission queued for sync.');
        return;
      }
      local.value = {...local.value}..remove(homeworkId);
      toast.success(resubmit ? 'Homework re-submitted successfully!' : 'Homework submitted successfully!');
      // The sheet pops on this future: awaiting the refetch would park it at "Uploading… 100%".
      unawaited(markSubmitted(homeworkId));
    }

    void openSubmit(HomeworkItem hw) {
      showSubmitHomeworkSheet(
        context,
        title: hw.title,
        batchName: hw.batch?.name,
        onConfirm: (file, onProgress) async {
          // A dropped connection mid-upload is tried once more before the student has to.
          final up = await withRetry(() => uploadFile(file, UploadEntityType.homeworkSubmission, subPath: uid, options: UploadFileOptions(onProgress: (f, _, _) => onProgress(f))), retries: 1);
          await submitWith(hw.id, up.url);
        },
      );
    }

    Future<void> retry(HomeworkItem h) async {
      final url = h.submission?.fileUrl;
      if (url == null || url.isEmpty) return;
      try {
        await submitWith(h.id, url, true);
      } catch (e) {
        toast.error(e is ApiError ? e.message : 'Failed to resubmit homework');
      }
    }

    void discard(HomeworkItem h) => local.value = {...local.value}..remove(h.id);

    void openView(HomeworkItem hw) => context.push('/student/homework/${hw.id}/view');

    final tabs = <({_Tab v, String label, int count, Color? color})>[
      (v: _Tab.all, label: 'All', count: view.total, color: null),
      (v: _Tab.pending, label: 'Pending', count: pendingCount, color: const Color(0xFFF59E0B)),
      if (overdueCount > 0) (v: _Tab.overdue, label: 'Overdue', count: overdueCount, color: const Color(0xFFF43F5E)),
      (v: _Tab.submitted, label: 'Submitted', count: submittedCount, color: const Color(0xFF10B981)),
    ];

    final filteredActive = search.value.trim().isNotEmpty || batchFilter.value != 'all' || selectedSubject.value != 'all' || tab.value != _Tab.all;
    final activeBatch = batches.where((b) => b.id == batchFilter.value).firstOrNull;

    void clearAll() {
      searchCtl.clear();
      search.value = '';
      batchFilter.value = 'all';
      selectedSubject.value = 'all';
      tab.value = _Tab.all;
    }

    void openFilterSheet() {
      final options = [
        (id: 'all', label: 'All Batches & Subjects'),
        for (final b in batches) (id: b.id, label: '${b.name} • ${b.subject ?? 'All Subjects'}'),
      ];
      showAppSheet<void>(
        context,
        title: 'Filter by Batch / Subject',
        subtitle: 'Select a batch to narrow down your homework view.',
        builder: (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final o in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: batchFilter.value == o.id ? c.secondary : c.surface,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md), side: BorderSide(color: c.cardBorder)),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      batchFilter.value = o.id;
                      Navigator.of(ctx).pop();
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: kTouchTarget),
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
                      child: AppText(o.label, variant: batchFilter.value == o.id ? TextVariant.label : TextVariant.body),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // ---- Header (RN ListHeaderComponent) ----
    Widget header() {
      final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
      return Reveal(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            // 1. Hero card
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isDark ? c.card : const Color(0xFFFFFDF9),
                borderRadius: BorderRadius.circular(Radii.xxl),
                border: Border.all(color: isDark ? c.cardBorder : const Color(0xFFFED7AA)),
              ),
              child: Stack(
                children: [
                  const AmbientOrb(top: -24, right: -24, size: 90, color: Color(0xFFF59E0B), opacity: 0.12),
                  const AmbientOrb(bottom: -20, left: -20, size: 80, color: Color(0xFF6366F1), opacity: 0.1),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              Row(
                                spacing: 8,
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(color: const Color(0xFFF59E0B), borderRadius: BorderRadius.circular(8)),
                                    child: const Icon(LucideIcons.notebookPen, size: 16, color: Palette.white),
                                  ),
                                  Flexible(child: AppText('Homework & Tasks', fontSize: 19, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.4))),
                                ],
                              ),
                              Wrap(
                                spacing: 5,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _heroChip(
                                    isDark: isDark,
                                    bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : const Color(0xFFFFFBEB),
                                    border: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color(0xFFFDE68A),
                                    fg: isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
                                    icon: LucideIcons.clock,
                                    label: '$pendingCount Pending',
                                  ),
                                  if (overdueCount > 0)
                                    _heroChip(
                                      isDark: isDark,
                                      bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.15) : const Color(0xFFFFF1F2),
                                      border: isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : const Color(0xFFFECDD3),
                                      fg: isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48),
                                      icon: LucideIcons.circleAlert,
                                      label: '$overdueCount Overdue',
                                    ),
                                  _heroChip(
                                    isDark: isDark,
                                    bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : const Color(0xFFECFDF5),
                                    border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0),
                                    fg: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF059669),
                                    icon: LucideIcons.circleCheck,
                                    label: '$submittedCount Done',
                                  ),
                                ],
                              ),
                              // Completion progress
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Column(
                                  spacing: 4,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        AppText('Overall Completion', fontSize: 10.5, fontWeight: FontWeight.w600, color: c.mutedForeground),
                                        AppText('$completionRate%', fontSize: 11, fontWeight: FontWeight.w800, color: indigo),
                                      ],
                                    ),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(3),
                                      child: Container(
                                        height: 5,
                                        width: double.infinity,
                                        color: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : const Color(0xFFF1F5F9),
                                        child: FractionallySizedBox(
                                          alignment: Alignment.centerLeft,
                                          widthFactor: completionRate / 100,
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: completionRate == 100
                                                  ? const Color(0xFF10B981)
                                                  : completionRate > 50
                                                      ? const Color(0xFF5B4DF0)
                                                      : const Color(0xFFF59E0B),
                                              borderRadius: BorderRadius.circular(3),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Padding(padding: EdgeInsets.only(right: 2), child: RepaintBoundary(child: HomeworkHeroIllustration())),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // 2. Search & batch filter
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: AppInput(
                    minHeight: 40,
                    controller: searchCtl,
                    placeholder: 'Search homework or subjects...',
                    onChanged: (v) => search.value = v,
                    radius: BorderRadius.circular(Radii.xl),
                    left: Icon(LucideIcons.search, size: 15, color: c.mutedForeground),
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
                              child: Padding(padding: const EdgeInsets.all(4), child: Icon(LucideIcons.x, size: 14, color: c.mutedForeground)),
                            ),
                          )
                        : null,
                  ),
                ),
                Semantics(
                  button: true,
                  label: 'Filter by batch',
                  child: Tap(
                    onTap: openFilterSheet,
                    scale: 1,
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: batchFilter.value != 'all' ? const Color(0xFFF59E0B) : c.card,
                        borderRadius: BorderRadius.circular(Radii.xl),
                        border: Border.all(color: batchFilter.value != 'all' ? const Color(0xFFF59E0B) : (isDark ? c.cardBorder : Palette.slate[200]!)),
                      ),
                      child: Icon(LucideIcons.slidersHorizontal, size: 15, color: batchFilter.value != 'all' ? Palette.white : c.foreground),
                    ),
                  ),
                ),
              ],
            ),

            // 3. Status tabs
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in tabs)
                  Builder(builder: (_) {
                    final isSel = tab.value == t.v;
                    final selColor = t.color ?? (isDark ? const Color(0xFF5B4DF0) : Palette.slate[900]!);
                    return Tap(
                      onTap: () => tab.value = t.v,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5.5),
                        decoration: BoxDecoration(
                          color: isSel ? selColor : c.card,
                          borderRadius: BorderRadius.circular(Radii.full),
                          border: Border.all(color: isSel ? selColor : c.cardBorder),
                        ),
                        child: AppText('${t.label} (${t.count})', fontSize: 11.5, fontWeight: isSel ? FontWeight.w700 : FontWeight.w600, color: isSel ? Palette.white : c.foreground),
                      ),
                    );
                  }),
              ],
            ),

            // 4. Subject chips
            if (availableSubjects.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  spacing: 6,
                  children: [
                    _subjectChip(
                      onTap: () => selectedSubject.value = 'all',
                      bg: selectedSubject.value == 'all' ? (isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : Palette.slate[800]!) : c.card,
                      border: selectedSubject.value == 'all' ? (isDark ? const Color.fromRGBO(255, 255, 255, 0.2) : Palette.slate[800]!) : c.cardBorder,
                      dot: null,
                      label: 'All Subjects',
                      fg: selectedSubject.value == 'all' ? Palette.white : c.foreground,
                    ),
                    for (final sub in availableSubjects)
                      Builder(builder: (_) {
                        final isSel = selectedSubject.value.toLowerCase() == sub.toLowerCase();
                        final st = getSubjectTheme(sub, isDark);
                        return _subjectChip(
                          onTap: () => selectedSubject.value = isSel ? 'all' : sub,
                          bg: isSel ? st.bg : c.card,
                          border: isSel ? st.border : c.cardBorder,
                          dot: isSel ? st.dot : c.mutedForeground,
                          label: sub,
                          fg: isSel ? st.text : c.foreground,
                        );
                      }),
                  ],
                ),
              ),

            // Active batch indicator
            if (activeBatch != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.28) : const Color(0xFFFDE68A)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          text: 'Filtered by: ',
                          style: textStyleFor(TextVariant.body, c).copyWith(fontSize: 11, color: c.foreground),
                          children: [TextSpan(text: '${activeBatch.name} • ${activeBatch.subject ?? 'All Subjects'}', style: const TextStyle(fontWeight: FontWeight.w700))],
                        ),
                      ),
                    ),
                    Semantics(
                      button: true,
                      label: 'Reset batch filter',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => batchFilter.value = 'all',
                        child: const Padding(padding: EdgeInsets.all(6), child: AppText('Reset', fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFD97706))),
                      ),
                    ),
                  ],
                ),
              ),

            // 5. Due soon (overdue first)
            if (soonItems.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: HomeworkDueSoon(items: soonItems, total: soonIds.length, today: today, onOpen: openView),
              ),
          ],
        ),
      );
    }

    Widget emptyComponent() {
      if (index.loading && idx == null) return const SkeletonList(count: 3, lines: 3);
      if (index.error != null && idx == null) return ErrorState(error: index.error, onRetry: index.refetch);
      // Search still on its way, or the first page of this tab.
      if (matchIds == null) return found.error != null ? ErrorState(error: found.error, onRetry: found.refetch) : const SkeletonList(count: 3, lines: 3);
      if (paged.error != null) return ErrorState(error: paged.error, onRetry: paged.refetch);
      if (paged.loading) return const SkeletonList(count: 3, lines: 3);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        child: DashedBorderBox(
          color: c.border,
          fill: c.card,
          radius: Radii.xl,
          padding: const EdgeInsets.all(Spacing.xl),
          child: Column(
            spacing: 6,
            children: [
              Container(
                width: 48,
                height: 48,
                margin: const EdgeInsets.only(bottom: 2),
                decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
                child: Icon(LucideIcons.bookOpen, size: 24, color: Palette.amber[500]),
              ),
              AppText('No homework found', fontSize: 15, fontWeight: FontWeight.w800, color: c.foreground),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: AppText(
                  filteredActive ? 'Try clearing your search terms or subject filters to view other assignments.' : 'You have no homework assigned right now. Great job keeping up!',
                  fontSize: 12,
                  color: c.mutedForeground,
                  textAlign: TextAlign.center,
                  style: const TextStyle(height: 17 / 12),
                ),
              ),
              if (filteredActive)
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: AppButton(title: 'Clear All Filters', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: clearAll),
                )
              else ...[
                AppText('All caught up. Try a practice quiz?', fontSize: 12, fontWeight: FontWeight.w700, color: c.foreground, textAlign: TextAlign.center),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.xs),
                  child: AppButton(
                    title: 'Practice a quiz',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: () => context.push('/student/quizzes'),
                    icon: Icon(LucideIcons.listChecks, size: 14, color: c.foreground),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    // Flatten sections (RN SectionList) into rows for ListView.builder. Memoised so a keystroke only
    // re-filters when the search/filter inputs actually changed.
    final rows = useMemoized(() {
      final out = <Object>[];
      for (final s in sections) {
        out.add(s);
        for (var i = 0; i < s.items.length; i++) {
          out.add((hw: s.items[i], index: i));
        }
      }
      return out;
    }, [sections]);
    // Header, then either the empty / loading / error block or the rows and the "next page" footer.
    final itemCount = 1 + (rows.isEmpty ? 1 : rows.length + 1);

    return AppScreen(
      scroll: false,
      padded: false,
      child: RefreshIndicator(
        onRefresh: refreshAll,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.separated(
          padding: const EdgeInsets.all(Spacing.md).copyWith(bottom: 40),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: itemCount,
          separatorBuilder: (_, _) => const SizedBox(height: Spacing.md),
          itemBuilder: (_, i) {
            if (i == 0) return header();
            if (rows.isEmpty) return emptyComponent();
            if (i > rows.length) return PagedFooter(data: paged);
            final row = rows[i - 1];
            if (row is _Section) {
              final color = row.title.contains('OVERDUE')
                  ? (isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48))
                  : row.title.contains('DUE TODAY')
                      ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706))
                      : c.mutedForeground;
              return Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 2),
                child: Row(
                  spacing: 8,
                  children: [
                    Flexible(child: AppText(row.title, fontSize: 11, fontWeight: FontWeight.w900, color: color, maxLines: 1, style: const TextStyle(letterSpacing: 0.8))),
                    Expanded(child: Container(height: 1 / MediaQuery.devicePixelRatioOf(context), color: isDark ? c.cardBorder : Palette.slate[200])),
                  ],
                ),
              );
            }
            final r = row as ({HomeworkItem hw, int index});
            return HomeworkCard(
              key: ValueKey(r.hw.id),
              hw: r.hw,
              index: r.index,
              onOpen: () => openView(r.hw),
              onSubmit: () => openSubmit(r.hw),
              onRetry: () => retry(r.hw),
              onDiscard: () => discard(r.hw),
            );
          },
        ),
      ),
    );
  }
}

Widget _heroChip({required bool isDark, required Color bg, required Color border, required Color fg, required IconData icon, required String label}) => PillBox(
      bg: bg,
      border: border,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      children: [
        Icon(icon, size: 11, color: fg),
        AppText(label, fontSize: 11, fontWeight: FontWeight.w700, color: fg),
      ],
    );

Widget _subjectChip({required VoidCallback onTap, required Color bg, required Color border, required Color? dot, required String label, required Color fg}) => Tap(
      onTap: onTap,
      scale: 1,
      child: PillBox(
        bg: bg,
        border: border,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        gap: 5,
        children: [
          if (dot != null) Container(width: 6, height: 6, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          AppText(label, fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
        ],
      ),
    );
