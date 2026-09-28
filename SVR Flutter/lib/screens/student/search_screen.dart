import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/storage.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_online.dart';
import '../../lib/student_search.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../admin/search_screen.dart' show RecentSearches, pushRecent;
import 'question_papers/qp_data.dart' show RootFolder, loadRoots;

IconData studentSearchIcon(StudentSearchKind k) => switch (k) {
  StudentSearchKind.homework => LucideIcons.clipboardCheck,
  StudentSearchKind.materials => LucideIcons.bookOpen,
  StudentSearchKind.testPapers => LucideIcons.fileText,
  StudentSearchKind.questionPapers => LucideIcons.folderOpen,
  StudentSearchKind.doubts => LucideIcons.messageCircleQuestionMark,
  StudentSearchKind.quizzes => LucideIcons.listChecks,
};

/// Search over the student's own homework, class materials, papers, doubts and quizzes. Route: /student/search.
class StudentSearchScreen extends HookConsumerWidget {
  const StudentSearchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p?.id)) ?? '';
    final online = useOnline();
    final ctl = useTextEditingController();
    final focus = useFocusNode();
    // The field owns the keystrokes; the queries run only after the typing pause.
    final term = studentSearchTerm(useDebouncedText(ctl));
    final ready = term.length >= studentSearchMinChars && uid.isNotEmpty;
    final recents = useState<List<String>>(const []);
    useEffect(() {
      Storage.getJSON<List<dynamic>>(studentRecentSearchesKey, const []).then((v) {
        if (context.mounted) recents.value = [for (final s in v) s.toString()];
      });
      return null;
    }, const []);

    // Question paper folders: the Question Papers screen's own cached list (same key), matched on the device.
    final roots = useAsyncData<List<RootFolder>>(
      () => loadRoots(uid),
      cacheKey: 'question-papers:$uid:root',
      keys: [uid],
      enabled: uid.isNotEmpty,
      refetchOnFocus: false,
      encode: (v) => [for (final f in v) f.toJson()],
      decode: (j) => [for (final f in j as List) RootFolder.fromJson(Map<String, dynamic>.from(f as Map))],
    );
    final rootRows = useMemoized(() => [for (final f in roots.data ?? const <RootFolder>[]) f.toJson()], [roots.data]);

    final q = useAsyncData<List<StudentSearchGroup>>(
      () => searchStudentContent(uid, term, questionPaperRoots: rootRows),
      keys: [uid, term, rootRows],
      enabled: ready && online,
      refetchOnFocus: false,
    );

    void remember() {
      if (!ready) return;
      recents.value = pushRecent(recents.value, term);
      Storage.setJSON(studentRecentSearchesKey, recents.value);
    }

    void pick(String text) {
      ctl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      focus.unfocus();
    }

    void go(String path, bool tab) => tab ? context.go(path) : context.push(path);

    void open(StudentSearchHit h) {
      remember();
      focus.unfocus();
      go(h.path, h.kind.isTab && h.path == h.kind.listPath);
    }

    void seeAll(StudentSearchKind k) {
      remember();
      focus.unfocus();
      go(k.listPath, k.isTab);
    }

    final Widget body;
    if (!ready) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (recents.value.isNotEmpty)
            RecentSearches(
              recents: recents.value,
              onPick: pick,
              onClear: () {
                recents.value = const [];
                Storage.remove(studentRecentSearchesKey);
              },
            ),
          EmptyState(
            title: 'Search your study material',
            description: 'Type at least $studentSearchMinChars letters to find homework, class materials, papers, doubts and quizzes.',
            icon: Icon(LucideIcons.search, size: 26, color: c.mutedForeground),
          ),
        ],
      );
    } else if (!online && q.data == null) {
      body = EmptyState(
        title: 'You are offline',
        description: 'Search needs a connection. Your downloaded files are still available.',
        icon: Icon(LucideIcons.wifiOff, size: 26, color: c.mutedForeground),
        action: () => context.push('/student/downloads'),
        actionLabel: 'Open downloads',
      );
    } else if (q.data == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch, title: 'Search failed') : const SkeletonList(count: 4, lines: 2);
    } else if (q.data!.isEmpty) {
      body = EmptyState(
        title: 'Nothing matches "$term"',
        description: 'Check the spelling or try fewer words. Can\'t find it? Ask your tutor in Doubts.',
        icon: Icon(LucideIcons.searchX, size: 26, color: c.mutedForeground),
        action: () => context.push('/student/doubts'),
        actionLabel: 'Ask a doubt',
      );
    } else {
      body = StudentSearchResultsView(groups: q.data!, onOpen: open, onSeeAll: seeAll);
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Search'),
      body: AppScreen(
        onRefresh: ready && online ? q.refresh : null,
        refreshing: q.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppInput(
              controller: ctl,
              focusNode: focus,
              autofocus: true,
              placeholder: 'Homework, materials, papers, doubts…',
              textInputAction: TextInputAction.search,
              onSubmitted: () {
                remember();
                focus.unfocus();
              },
              left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
              right: ValueListenableBuilder<TextEditingValue>(
                valueListenable: ctl,
                builder: (_, v, _) => v.text.isEmpty
                    ? const SizedBox.shrink()
                    : AppIconButton(
                        label: 'Clear search',
                        size: 40,
                        onPressed: ctl.clear,
                        icon: Icon(LucideIcons.x, size: 18, color: c.mutedForeground),
                      ),
              ),
            ),
            if (!online && q.data != null) const AppText('You are offline. Showing the last results.', variant: TextVariant.small, tone: TextTone.muted),
            body,
          ],
        ),
      ),
    );
  }
}

/// One card per section, two card columns on tablets. Public so layout tests can pump it.
class StudentSearchResultsView extends ConsumerWidget {
  final List<StudentSearchGroup> groups;
  final ValueChanged<StudentSearchHit> onOpen;
  final ValueChanged<StudentSearchKind> onSeeAll;
  const StudentSearchResultsView({super.key, required this.groups, required this.onOpen, required this.onSeeAll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cards = [
      for (final (i, g) in groups.indexed)
        Reveal(
          key: ValueKey(g.kind),
          delay: i * 40,
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(
                  title: '${g.kind.label} (${g.hits.length}${g.hasMore ? '+' : ''})',
                  right: AppButton(title: 'See all', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => onSeeAll(g.kind)),
                ),
                for (final h in g.hits)
                  Semantics(
                    key: ValueKey('${g.kind.name}:${h.id}'),
                    button: true,
                    label: 'Open ${h.title}',
                    child: InkWell(
                      onTap: () => onOpen(h),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: kTouchTarget + 8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                          child: ExcludeSemantics(
                            child: Row(
                              spacing: Spacing.sm,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                                  child: Icon(studentSearchIcon(h.kind), size: 18, color: c.primary),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(h.title, variant: TextVariant.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                                      if (h.subtitle.isNotEmpty)
                                        AppText(h.subtitle, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    ],
                                  ),
                                ),
                                Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 600 || cards.length < 2) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: cards);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.md,
          children: [
            for (final col in [0, 1])
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [for (var i = col; i < cards.length; i += 2) cards[i]],
                ),
              ),
          ],
        );
      },
    );
  }
}
