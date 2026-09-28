import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_online.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/admin_data.dart';
import 'components/admin_list.dart' show routeQueryParam;

enum SearchKind { students, parents, tutors, batches }

extension SearchKindInfo on SearchKind {
  String get label => switch (this) {
    SearchKind.students => 'Students',
    SearchKind.parents => 'Parents',
    SearchKind.tutors => 'Tutors',
    SearchKind.batches => 'Batches',
  };

  IconData get icon => switch (this) {
    SearchKind.students => LucideIcons.users,
    SearchKind.parents => LucideIcons.heartHandshake,
    SearchKind.tutors => LucideIcons.userCog,
    SearchKind.batches => LucideIcons.layers,
  };

  /// Full list of this kind (takes `?q=`). Students / tutors / batches are tabs, parents a stacked screen.
  String get listPath => switch (this) {
    SearchKind.students => '/admin/students',
    SearchKind.parents => '/admin/parents',
    SearchKind.tutors => '/admin/tutors',
    SearchKind.batches => '/admin/batches',
  };

  bool get isTab => this != SearchKind.parents;
}

class SearchHit {
  final SearchKind kind;
  final String id;
  final String title;
  final String subtitle;
  final String? avatarUrl;
  final bool active;

  /// What the full list is searched for when this hit is opened there (tutors, parents): the email, which
  /// matches exactly one person.
  final String listQuery;
  const SearchHit({
    required this.kind,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.listQuery,
    this.avatarUrl,
    this.active = true,
  });
}

class SearchGroup {
  final SearchKind kind;
  final List<SearchHit> hits;

  /// The server had more than the group shows: "See all" opens the full list.
  final bool hasMore;
  const SearchGroup({required this.kind, required this.hits, required this.hasMore});
}

/// Rows shown per group; one more is requested to know whether "See all" has anything to add.
const searchGroupLimit = 8;
const searchMinChars = 2;
const _recentsMax = 8;

/// Under the cache prefix so sign-out wipes it with the rest of the account's data.
const recentSearchesKey = '${StorageKeys.cachePrefix}admin-search-recents';

typedef SearchRow = Map<String, dynamic>;

bool _nz(Object? s) => s is String && s.trim().isNotEmpty;

/// [term] first, without its older duplicates (any letter case), at most [max].
List<String> pushRecent(List<String> recents, String term, {int max = _recentsMax}) {
  final t = term.trim();
  if (t.length < searchMinChars) return recents;
  final short = t.length > 40 ? t.substring(0, 40) : t;
  return [short, ...recents.where((r) => r.toLowerCase() != short.toLowerCase())].take(max).toList();
}

/// "email · phone"; when the words matched a parent's name or number instead, that parent is shown so the
/// admin sees why this student came up.
String studentSubtitle(SearchRow s, String term) {
  final t = term.toLowerCase();
  bool hit(String k) => _nz(s[k]) && (s[k] as String).toLowerCase().contains(t);
  if (t.isNotEmpty && !hit('full_name') && !hit('email') && !hit('phone')) {
    for (final p in const ['father', 'mother']) {
      if (hit('${p}_name') || hit('${p}_phone')) {
        return ['${p[0].toUpperCase()}${p.substring(1)}', if (_nz(s['${p}_name'])) s['${p}_name'], if (_nz(s['${p}_phone'])) s['${p}_phone']].join(' · ');
      }
    }
  }
  final phone = [s['phone'], s['father_phone'], s['mother_phone']].where(_nz).firstOrNull;
  return [if (_nz(s['email'])) s['email'], ?phone].join(' · ');
}

SearchHit _person(SearchKind kind, SearchRow p, String term) {
  final email = (p['email'] ?? '').toString();
  return SearchHit(
    kind: kind,
    id: (p['id'] ?? '').toString(),
    title: _nz(p['full_name']) ? (p['full_name'] as String).trim() : (email.isEmpty ? 'Unnamed' : email),
    subtitle: kind == SearchKind.students ? studentSubtitle(p, term) : [if (email.isNotEmpty) email, if (_nz(p['phone'])) p['phone']].join(' · '),
    avatarUrl: p['avatar_url'] as String?,
    active: p['is_active'] != false,
    listQuery: email.isNotEmpty ? email : (p['full_name'] ?? '').toString(),
  );
}

/// Raw rows (each list fetched with `limit + 1`) → the groups to show, empty groups dropped. Pure, for tests.
List<SearchGroup> buildSearchGroups({
  required String term,
  List<SearchRow> students = const [],
  List<SearchRow> parents = const [],
  List<SearchRow> tutors = const [],
  List<SearchRow> batches = const [],
  int limit = searchGroupLimit,
}) {
  SearchGroup group(SearchKind kind, List<SearchRow> rows, SearchHit Function(SearchRow) hit) =>
      SearchGroup(kind: kind, hits: [for (final r in rows.take(limit)) hit(r)], hasMore: rows.length > limit);
  return [
    group(SearchKind.students, students, (r) => _person(SearchKind.students, r, term)),
    group(SearchKind.parents, parents, (r) => _person(SearchKind.parents, r, term)),
    group(SearchKind.tutors, tutors, (r) => _person(SearchKind.tutors, r, term)),
    group(
      SearchKind.batches,
      batches,
      (b) => SearchHit(
        kind: SearchKind.batches,
        id: (b['id'] ?? '').toString(),
        title: (b['name'] ?? 'Batch').toString(),
        subtitle: _nz(b['subject']) ? (b['subject'] as String) : 'Batch',
        active: b['is_active'] != false,
        listQuery: (b['name'] ?? '').toString(),
      ),
    ),
  ].where((g) => g.hits.isNotEmpty).toList();
}

/// One parallel round: three narrow `profiles` searches + batches, each capped at [searchGroupLimit] + 1.
/// A group that fails alone is left out; when every group fails the first error surfaces (offline, etc.).
Future<List<SearchGroup>> searchEverything(String term) async {
  const n = searchGroupLimit + 1;
  Object? firstError;
  Future<List<SearchRow>?> guard(Future<List<SearchRow>> f) => f.then<List<SearchRow>?>(
    (v) => v,
    onError: (Object e) {
      firstError ??= e;
      return null;
    },
  );
  Future<List<SearchRow>?> people(String role, String columns) => guard(
    supabase
        .from('profiles')
        .select(columns)
        .eq('role', role)
        .or(profileSearchOr(role, term))
        .order('is_active', ascending: false)
        .order('full_name')
        .order('id')
        .limit(n),
  );
  final r = await Future.wait([
    people('student', 'id, full_name, email, phone, is_active, avatar_url, father_name, father_phone, mother_name, mother_phone'),
    people('parent', 'id, full_name, email, phone, is_active, avatar_url'),
    people('tutor', 'id, full_name, email, phone, is_active, avatar_url'),
    guard(
      supabase
          .from('batches')
          .select('id, name, subject, is_active')
          .or(batchSearchOr(term))
          .order('is_active', ascending: false)
          .order('name')
          .order('id')
          .limit(n),
    ),
  ]);
  if (r.every((x) => x == null) && firstError != null) throw firstError!;
  return buildSearchGroups(term: term, students: r[0] ?? const [], parents: r[1] ?? const [], tutors: r[2] ?? const [], batches: r[3] ?? const []);
}

/// Global admin search: students, parents, tutors (name / email / phone, server side) and batches (name /
/// standard) from one box. Route: /admin/search (optional `?q=`).
class AdminSearchScreen extends HookConsumerWidget {
  final String? initialQuery;
  const AdminSearchScreen({super.key, this.initialQuery});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final online = useOnline();
    final seed = useMemoized(() => initialQuery ?? routeQueryParam(context, 'q') ?? '');
    final ctl = useTextEditingController(text: seed);
    final focus = useFocusNode();
    // The field owns the keystrokes; the four queries run only after the typing pause.
    final term = ilikeTerm(useDebouncedText(ctl));
    final ready = term.length >= searchMinChars;
    final recents = useState<List<String>>(const []);
    useEffect(() {
      Storage.getJSON<List<dynamic>>(recentSearchesKey, const []).then((v) {
        if (context.mounted) recents.value = [for (final s in v) s.toString()];
      });
      return null;
    }, const []);

    final q = useAsyncData<List<SearchGroup>>(() => searchEverything(term), keys: [term], enabled: ready, refetchOnFocus: false);

    void remember() {
      if (!ready) return;
      recents.value = pushRecent(recents.value, term);
      Storage.setJSON(recentSearchesKey, recents.value);
    }

    void pick(String text) {
      ctl.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      focus.unfocus();
    }

    void open(SearchHit h) {
      remember();
      focus.unfocus();
      switch (h.kind) {
        case SearchKind.students:
          context.push('/admin/students/${h.id}');
        case SearchKind.batches:
          context.push('/admin/batches/${h.id}/enrollments');
        case SearchKind.parents || SearchKind.tutors:
          _openList(context, h.kind, h.listQuery);
      }
    }

    void seeAll(SearchKind kind) {
      remember();
      _openList(context, kind, term);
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
                Storage.remove(recentSearchesKey);
              },
            ),
          EmptyState(
            title: 'Find anyone in the centre',
            description: 'Type at least $searchMinChars letters of a name, a phone number (of the student or a parent), an email or a batch.',
            icon: Icon(LucideIcons.search, size: 26, color: c.mutedForeground),
          ),
        ],
      );
    } else if (q.data == null) {
      body = q.error != null ? ErrorState(error: q.error, onRetry: q.refetch, title: 'Search failed') : const SkeletonList(count: 4, lines: 2);
    } else if (q.data!.isEmpty) {
      body = EmptyState(
        title: 'Nothing matches "$term"',
        description: 'Check the spelling, or try a phone number or email.',
        icon: Icon(LucideIcons.searchX, size: 26, color: c.mutedForeground),
      );
    } else {
      body = SearchResultsView(groups: q.data!, onOpen: open, onSeeAll: seeAll);
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Search'),
      body: AppScreen(
        onRefresh: ready ? q.refresh : null,
        refreshing: q.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppInput(
              controller: ctl,
              focusNode: focus,
              autofocus: seed.isEmpty,
              placeholder: 'Name, phone, email or batch…',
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
            if (!online) const AppText('You are offline. Search needs a connection.', variant: TextVariant.small, tone: TextTone.muted),
            body,
          ],
        ),
      ),
    );
  }
}

void _openList(BuildContext context, SearchKind kind, String query) {
  // `t` makes every "See all" a new location, so the list takes the words again even when they repeat.
  final uri = Uri(path: kind.listPath, queryParameters: {'q': query, 't': '${DateTime.now().millisecondsSinceEpoch}'}).toString();
  kind.isTab ? context.go(uri) : context.push(uri);
}

/// Grouped results: one card per kind, two card columns on tablets. Public so layout tests can pump it.
class SearchResultsView extends ConsumerWidget {
  final List<SearchGroup> groups;
  final ValueChanged<SearchHit> onOpen;
  final ValueChanged<SearchKind> onSeeAll;
  const SearchResultsView({super.key, required this.groups, required this.onOpen, required this.onSeeAll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cards = [
      for (final g in groups)
        AppCard(
          key: ValueKey(g.kind),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(
                title: '${g.kind.label} (${g.hits.length}${g.hasMore ? '+' : ''})',
                right: AppButton(title: 'See all', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => onSeeAll(g.kind)),
              ),
              for (final h in g.hits)
                Semantics(
                  key: ValueKey(h.id),
                  button: true,
                  label: 'Open ${h.title}',
                  child: InkWell(
                    onTap: () => onOpen(h),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: kTouchTarget + 8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            if (h.kind == SearchKind.batches)
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(color: Palette.indigo[600]!.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                                child: Icon(h.kind.icon, size: 18, color: Palette.indigo[600]),
                              )
                            else
                              Avatar(name: h.title, url: h.avatarUrl, size: 36),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText(h.title, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                                  if (h.subtitle.isNotEmpty)
                                    AppText(h.subtitle, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                            if (!h.active) const AppBadge(label: 'Inactive', tone: BadgeTone.destructive),
                            Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
    ];
    if (!layoutOf(context).isTablet || cards.length < 2) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: cards);
    }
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
  }
}

/// The last few searches, newest first; a tap runs it again.
class RecentSearches extends ConsumerWidget {
  final List<String> recents;
  final ValueChanged<String> onPick;
  final VoidCallback onClear;
  const RecentSearches({super.key, required this.recents, required this.onPick, required this.onClear});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(
            title: 'Recent searches',
            right: AppButton(title: 'Clear', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: onClear),
          ),
          for (final r in recents)
            Semantics(
              key: ValueKey(r),
              button: true,
              label: 'Search $r again',
              child: InkWell(
                onTap: () => onPick(r),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: kTouchTarget),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Icon(LucideIcons.rotateCcwClock, size: 16, color: c.mutedForeground),
                      Expanded(
                        child: AppText(r, variant: TextVariant.body, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      Icon(LucideIcons.arrowUpLeft, size: 16, color: c.mutedForeground),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
