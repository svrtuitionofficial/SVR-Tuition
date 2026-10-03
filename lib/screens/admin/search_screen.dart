import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/admin_scope.dart';
import '../../auth/auth_provider.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../lib/date_utils.dart' show formatRupees, monthNames;
import '../../lib/haptics.dart';
import '../../lib/payment_status.dart';
import '../../models/profile.dart';
import '../../navigation/role_nav.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// ---------------------------------------------------------------------------------------------------
// Pure helpers (port of web src/components/admin/search/search-helpers.ts) — tested in
// test/admin_search_helpers_test.dart.
// ---------------------------------------------------------------------------------------------------

const searchMinChars = 2;
const searchGroupLimit = 5;
const _recentsMax = 8;

enum SearchKind { students, tutors, parents, batches, payments }

extension SearchKindInfo on SearchKind {
  String get label => switch (this) {
        SearchKind.students => 'Students',
        SearchKind.tutors => 'Tutors',
        SearchKind.parents => 'Parents',
        SearchKind.batches => 'Batches',
        SearchKind.payments => 'Payments',
      };
  IconData get icon => switch (this) {
        SearchKind.students => LucideIcons.users,
        SearchKind.tutors => LucideIcons.userCog,
        SearchKind.parents => LucideIcons.heartHandshake,
        SearchKind.batches => LucideIcons.layers,
        SearchKind.payments => LucideIcons.creditCard,
      };
  String get listPath => '/admin/$name';
}

/// Text safe inside a PostgREST `or=(col.ilike.%term%)` filter: the grammar's reserved characters
/// (`,` `(` `)` `"` `\` `:`) and the wildcards `%` `*` are dropped, whitespace collapsed.
String ilikeTerm(String input) => input.replaceAll(RegExp(r'[%*,()"\\:]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

/// `_` is ILIKE's single-char wildcard: escape it so "john_doe" matches only the literal underscore.
String _like(String term) => term.replaceAll('_', r'\_');

String _ilikeOr(List<String> cols, String term) => cols.map((c) => '$c.ilike.%${_like(term)}%').join(',');

/// Person by name/email/phone; students also by their parents' names and numbers (kept on the student row).
String profileSearchOr(SearchKind kind, String term) =>
    _ilikeOr(['full_name', 'email', 'phone', if (kind == SearchKind.students) ...['father_name', 'father_phone', 'mother_name', 'mother_phone']], term);

/// Batches by name or subject.
String batchSearchOr(String term) => _ilikeOr(['name', 'subject'], term);

/// "1500", "₹1,500", "1500.50" → paise; anything else → null. (Commas are already spaces after [ilikeTerm].)
int? amountPaise(String term) {
  final t = term.replaceAll(RegExp(r'[\s₹]'), '').replaceFirst(RegExp(r'^rs\.?', caseSensitive: false), '');
  if (!RegExp(r'^\d{1,7}(\.\d{1,2})?$').hasMatch(t)) return null;
  return (double.parse(t) * 100).round();
}

/// Payments by reference / transaction id, plus the exact amount when the term is a number.
String paymentRefOr(String term) {
  final paise = amountPaise(term);
  return [_ilikeOr(['reference_id', 'transaction_id'], term), if (paise != null) 'amount.eq.$paise'].join(',');
}

// ponytail: a term with a digit searches payment refs/amounts, otherwise the payer's name/email — one query
// per search. Searching both at once needs an RPC (or with an embedded-table filter isn't expressible).
bool paymentTermIsRef(String term) => term.contains(RegExp(r'\d'));

/// [term] first, older case-insensitive duplicates dropped, at most [max].
List<String> pushRecent(List<String> recents, String term, [int max = _recentsMax]) {
  final t = term.trim();
  if (t.length < searchMinChars) return recents;
  final short = t.length > 40 ? t.substring(0, 40) : t;
  return [short, ...recents.where((r) => r.toLowerCase() != short.toLowerCase())].take(max).toList();
}

String withQ(String path, String q) => q.isEmpty ? path : '$path?q=${Uri.encodeQueryComponent(q)}';

/// Groups whose destination the (sub-)admin may open; null scope = full admin.
List<SearchKind> searchKindsFor(Set<AdminSection>? scope) => [for (final k in SearchKind.values) if (adminCanOpen(scope, k.listPath)) k];

String _str(Object? v) => v is String ? v.trim() : '';
bool _nz(Object? v) => _str(v).isNotEmpty;

/// "email · phone"; when the words matched a parent instead, that parent is shown so the admin sees why.
String studentSubtitle(Map<String, dynamic> s, String term) {
  final t = term.toLowerCase();
  bool hit(String k) => _nz(s[k]) && _str(s[k]).toLowerCase().contains(t);
  if (t.isNotEmpty && !hit('full_name') && !hit('email') && !hit('phone')) {
    for (final p in ['father', 'mother']) {
      if (hit('${p}_name') || hit('${p}_phone')) {
        return [p == 'father' ? 'Father' : 'Mother', _str(s['${p}_name']), _str(s['${p}_phone'])].where((x) => x.isNotEmpty).join(' · ');
      }
    }
  }
  final phone = [s['phone'], s['father_phone'], s['mother_phone']].where(_nz).map(_str).firstOrNull;
  return [_str(s['email']), ?phone].where((x) => x.isNotEmpty).join(' · ');
}

class SearchHit {
  final String id, title, subtitle, href;
  final String? email;
  final bool active;
  const SearchHit({required this.id, required this.title, required this.subtitle, required this.href, this.email, this.active = true});

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'subtitle': subtitle, 'href': href, 'email': email, 'active': active};
  factory SearchHit.fromJson(Map<String, dynamic> j) =>
      SearchHit(id: '${j['id']}', title: '${j['title']}', subtitle: '${j['subtitle'] ?? ''}', href: '${j['href']}', email: j['email'] as String?, active: j['active'] != false);
}

class SearchGroup {
  final SearchKind kind;
  final List<SearchHit> hits;
  final bool hasMore;
  const SearchGroup({required this.kind, required this.hits, required this.hasMore});

  Map<String, dynamic> toJson() => {'kind': kind.name, 'hits': [for (final h in hits) h.toJson()], 'hasMore': hasMore};
  static SearchGroup? fromJson(Map<String, dynamic> j) {
    final kind = SearchKind.values.where((k) => k.name == j['kind']).firstOrNull;
    if (kind == null) return null;
    return SearchGroup(kind: kind, hits: [for (final h in (j['hits'] as List? ?? const [])) SearchHit.fromJson(Map<String, dynamic>.from(h as Map))], hasMore: j['hasMore'] == true);
  }
}

Map<String, dynamic>? _embed(Object? raw) {
  final v = raw is List ? raw.firstOrNull : raw;
  return v is Map ? Map<String, dynamic>.from(v) : null;
}

/// One row of a server result → the tappable hit.
SearchHit searchHitFor(SearchKind kind, Map<String, dynamic> r, String term) {
  final id = '${r['id']}';
  switch (kind) {
    case SearchKind.batches:
      return SearchHit(id: id, title: _str(r['name']).isEmpty ? 'Batch' : _str(r['name']), subtitle: _str(r['subject']).isEmpty ? 'Batch' : _str(r['subject']), href: '/admin/batches/$id/enrollments', active: r['is_active'] != false);
    case SearchKind.payments:
      final s = _embed(r['student']);
      final name = _str(s?['full_name']), email = _str(s?['email']);
      final m = (r['month'] as num?)?.toInt() ?? 0, y = (r['year'] as num?)?.toInt() ?? 0;
      final ref = [r['reference_id'], r['transaction_id']].where(_nz).map(_str).firstOrNull;
      return SearchHit(
        id: id,
        title: name.isNotEmpty ? name : email.isNotEmpty ? email : 'Payment',
        subtitle: [
          formatRupees(r['amount'] as num?),
          if (m >= 1 && m <= 12 && y > 0) '${monthNames[m - 1].substring(0, 3)} $y',
          formatPaymentStatusLabel(r['status']),
          if (ref != null && paymentTermIsRef(term)) 'Ref $ref',
        ].join(' · '),
        href: withQ(SearchKind.payments.listPath, email.isNotEmpty ? email : name),
      );
    case SearchKind.students || SearchKind.tutors || SearchKind.parents:
      final email = _str(r['email']), name = _str(r['full_name']);
      return SearchHit(
        id: id,
        title: name.isNotEmpty ? name : email.isNotEmpty ? email : 'Unnamed',
        subtitle: kind == SearchKind.students ? studentSubtitle(r, term) : [email, _str(r['phone'])].where((x) => x.isNotEmpty).join(' · '),
        // No per-person detail route: open the list filtered to this one person.
        href: withQ(kind.listPath, email.isNotEmpty ? email : name),
        email: email,
        active: r['is_active'] != false,
      );
  }
}

/// Server rows per kind (null = that query failed) → non-empty groups in [SearchKind] order, each capped at [limit]
/// with `hasMore` when the query returned limit + 1 rows.
List<SearchGroup> groupResults(Map<SearchKind, List<Map<String, dynamic>>?> rows, String term, {int limit = searchGroupLimit}) => [
      for (final k in SearchKind.values)
        if (rows[k] case final list? when list.isNotEmpty)
          SearchGroup(kind: k, hits: [for (final r in list.take(limit)) searchHitFor(k, r, term)], hasMore: list.length > limit),
    ];

// ---------------------------------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------------------------------

/// Narrow parallel queries, each capped at limit + 1. A group failing alone (e.g. a column not deployed yet)
/// is left out; all failing throws.
Future<List<SearchGroup>> _searchEverything(String term, List<SearchKind> kinds) async {
  const n = searchGroupLimit + 1;
  Future<List<Map<String, dynamic>>> people(SearchKind k, String role, String cols) =>
      supabase.from('profiles').select(cols).eq('role', role).or(profileSearchOr(k, term)).order('is_active', ascending: false).order('full_name').order('id').limit(n);
  Future<List<Map<String, dynamic>>> payments() {
    const cols = 'id, amount, status, month, year, reference_id, transaction_id, created_at';
    final q = paymentTermIsRef(term)
        ? supabase.from('payments').select('$cols, student:profiles!payments_student_id_fkey(full_name, email)').or(paymentRefOr(term))
        : supabase.from('payments').select('$cols, student:profiles!payments_student_id_fkey!inner(full_name, email)').or(_ilikeOr(['full_name', 'email'], term), referencedTable: 'student');
    return q.order('created_at', ascending: false).limit(n);
  }

  Future<List<Map<String, dynamic>>> query(SearchKind k) => switch (k) {
        SearchKind.students => people(k, 'student', 'id, full_name, email, phone, is_active, father_name, father_phone, mother_name, mother_phone'),
        SearchKind.tutors => people(k, 'tutor', 'id, full_name, email, phone, is_active'),
        SearchKind.parents => people(k, 'parent', 'id, full_name, email, phone, is_active'),
        SearchKind.batches => supabase.from('batches').select('id, name, subject, is_active').or(batchSearchOr(term)).order('is_active', ascending: false).order('name').order('id').limit(n),
        SearchKind.payments => payments(),
      };

  Object? firstError;
  final results = await Future.wait([
    for (final k in kinds)
      query(k).then<List<Map<String, dynamic>>?>((r) => r, onError: (Object e) {
        firstError ??= e;
        return null;
      }),
  ]);
  if (firstError != null && results.every((r) => r == null)) throw firstError!;
  return groupResults({for (var i = 0; i < kinds.length; i++) kinds[i]: results[i]}, term);
}

List<String> _readRecents(String key) {
  final v = Storage.getJSONSync<Object?>(key, null);
  return v is List ? v.whereType<String>().toList() : <String>[];
}

// ---------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------

class AdminSearchScreen extends HookConsumerWidget {
  const AdminSearchScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final initial = useMemoized(() => GoRouterState.of(context).uri.queryParameters['q'] ?? '');
    final controller = useTextEditingController(text: initial);
    final focus = useFocusNode();
    final hasText = useListenableSelector(controller, () => controller.text.isNotEmpty);
    final term = ilikeTerm(useDebouncedText(controller, 250));
    final ready = term.length >= searchMinChars;

    final kinds = searchKindsFor(ref.watch(adminScopeProvider));
    final scopeTag = kinds.map((k) => k.index).join();
    final uid = ref.watch(userIdProvider) ?? '';
    final recentsKey = '${StorageKeys.cachePrefix}admin-search-recents:$uid';
    final recents = useState(useMemoized(() => _readRecents(recentsKey), [recentsKey]));

    final q = useAsyncData<List<SearchGroup>>(
      () => _searchEverything(term, kinds),
      cacheKey: 'admin-search:$scopeTag:${term.toLowerCase()}',
      keys: [term, scopeTag],
      enabled: ready && kinds.isNotEmpty,
      refetchOnFocus: false,
      encode: (gs) => [for (final g in gs) g.toJson()],
      decode: (j) => [for (final g in j as List) ?SearchGroup.fromJson(Map<String, dynamic>.from(g as Map))],
    );
    // Keep the previous answer on screen while the next keystroke's query runs (a progress bar shows instead of
    // a skeleton flash on every debounce). useAsyncData already drops responses for an outdated term.
    final shown = useRef<List<SearchGroup>?>(null);
    if (!ready) {
      shown.value = null;
    } else if (q.data != null) {
      shown.value = q.data;
    }
    final groups = q.data ?? (q.loading ? shown.value : null);

    void remember() {
      if (!ready) return;
      final next = pushRecent(recents.value, term);
      if (identical(next, recents.value)) return;
      recents.value = next;
      Storage.setJSON(recentsKey, next);
    }

    void clearRecents() {
      haptics.lightClick();
      recents.value = const [];
      Storage.remove(recentsKey);
    }

    void setQuery(String s) {
      controller.value = TextEditingValue(text: s, selection: TextSelection.collapsed(offset: s.length));
      focus.requestFocus();
    }

    void open(String path) {
      final isTab = roleTabs[UserRole.admin]!.any((t) => t.path == Uri.parse(path).path);
      isTab ? context.go(path) : context.push(path);
    }

    void openHit(SearchKind kind, SearchHit h) {
      haptics.lightClick();
      remember();
      if (kind == SearchKind.students) {
        showStudentQuickSheet(context, student: QuickStudent(id: h.id, fullName: h.title, email: h.email ?? ''));
      } else {
        open(h.href);
      }
    }

    void seeAll(SearchKind kind) {
      haptics.selection();
      remember();
      open(withQ(kind.listPath, term));
    }

    final Widget body;
    if (kinds.isEmpty) {
      body = const _Padded(EmptyState(title: 'Search is not part of your access', description: 'Ask a full admin to add People, Batches or Finance to your workspace.', icon: Icon(LucideIcons.lock, size: 26)));
    } else if (!ready) {
      body = ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          if (recents.value.isNotEmpty) RecentSearchesCard(recents: recents.value, onPick: setQuery, onClear: clearRecents),
          EmptyState(
            title: 'Find anyone in the centre',
            description: 'Type at least $searchMinChars letters of a name, a phone number (of the student or a parent), an email, a batch, or a payment amount or reference.',
            icon: Icon(LucideIcons.search, size: 26, color: c.mutedForeground),
          ),
        ],
      );
    } else if (groups == null) {
      body = q.error != null
          ? _Padded(ErrorState(error: q.error, onRetry: q.refetch))
          : const SingleChildScrollView(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 3, lines: 3));
    } else if (groups.isEmpty) {
      body = _Padded(EmptyState(
        title: 'Nothing matches “$term”',
        description: 'Check the spelling, or try a phone number, an email or a payment reference.',
        icon: Icon(LucideIcons.searchX, size: 26, color: c.mutedForeground),
        actionLabel: 'Clear search',
        action: () => setQuery(''),
      ));
    } else {
      body = _Results(groups: groups, onHit: openHit, onSeeAll: seeAll);
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.foreground,
        titleSpacing: context.canPop() ? 0 : Spacing.lg,
        leading: context.canPop() ? BackButton(color: c.foreground, onPressed: () => context.pop()) : null,
        title: TextField(
          controller: controller,
          focusNode: focus,
          autofocus: initial.isEmpty,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) {
            remember();
            focus.requestFocus(); // keep the keyboard up; results stay reachable above it
          },
          style: TextStyle(fontSize: 16, color: c.foreground),
          decoration: InputDecoration(
            hintText: 'Name, phone, email, batch or amount…',
            hintStyle: TextStyle(color: c.mutedForeground),
            border: InputBorder.none,
            isDense: true,
          ),
        ),
        actions: [
          if (hasText)
            AppIconButton(
              label: 'Clear search',
              icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground),
              onPressed: () => setQuery(''),
            ),
          const SizedBox(width: Spacing.xs),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: SizedBox(height: 2, child: ready && q.loading && groups != null ? LinearProgressIndicator(minHeight: 2, color: c.primary, backgroundColor: Colors.transparent) : null),
        ),
      ),
      body: SafeArea(top: false, child: body),
    );
  }
}

class _Padded extends StatelessWidget {
  final Widget child;
  const _Padded(this.child);
  @override
  Widget build(BuildContext context) => SingleChildScrollView(padding: const EdgeInsets.all(Spacing.lg), child: child);
}

class _Results extends HookWidget {
  final List<SearchGroup> groups;
  final void Function(SearchKind kind, SearchHit hit) onHit;
  final void Function(SearchKind kind) onSeeAll;
  const _Results({required this.groups, required this.onHit, required this.onSeeAll});

  @override
  Widget build(BuildContext context) {
    final cols = useLayout().isWide ? 2 : 1;
    final rows = (groups.length / cols).ceil();
    Widget card(SearchGroup g) => SearchGroupCard(group: g, onHit: (h) => onHit(g.kind, h), onSeeAll: () => onSeeAll(g.kind));
    return ListView.builder(
      padding: const EdgeInsets.all(Spacing.lg),
      itemCount: rows,
      addAutomaticKeepAlives: false,
      itemBuilder: (_, i) => Padding(
        padding: EdgeInsets.only(bottom: i == rows - 1 ? 0 : Spacing.lg),
        child: cols == 1
            ? card(groups[i])
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.lg,
                children: [
                  for (var j = i * cols; j < i * cols + cols; j++) Expanded(child: j < groups.length ? card(groups[j]) : const SizedBox.shrink()),
                ],
              ),
      ),
    );
  }
}

/// One result group: "Students (5+)" header with See all, then up to [searchGroupLimit] hits.
class SearchGroupCard extends ConsumerWidget {
  final SearchGroup group;
  final ValueChanged<SearchHit> onHit;
  final VoidCallback onSeeAll;
  const SearchGroupCard({super.key, required this.group, required this.onHit, required this.onSeeAll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.sm, Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(group.kind.icon, size: 16, color: c.mutedForeground),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: AppText(
                  '${group.kind.label} (${group.hits.length}${group.hasMore ? '+' : ''})',
                  variant: TextVariant.subheading,
                  fontWeight: FontWeight.w700,
                  maxLines: 1,
                  style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
              Semantics(
                button: true,
                label: 'See all ${group.kind.label.toLowerCase()}',
                excludeSemantics: true,
                child: TextButton(
                  onPressed: onSeeAll,
                  style: TextButton.styleFrom(minimumSize: const Size(kTouchTarget, kTouchTarget), foregroundColor: c.primary),
                  child: const Text('See all'),
                ),
              ),
            ],
          ),
          for (final h in group.hits) SearchHitRow(hit: h, icon: group.kind.icon, onTap: () => onHit(h)),
        ],
      ),
    );
  }
}

class SearchHitRow extends ConsumerWidget {
  final SearchHit hit;
  final IconData icon;
  final VoidCallback onTap;
  const SearchHitRow({super.key, required this.hit, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Semantics(
      button: true,
      label: 'Open ${hit.title}',
      hint: [hit.subtitle, if (!hit.active) 'Inactive'].where((x) => x.isNotEmpty).join(', '),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kTouchTarget + 4),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
            child: Row(
              spacing: Spacing.md,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(Radii.md)),
                  child: Icon(icon, size: 16, color: c.primary),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(hit.title, variant: TextVariant.label, fontWeight: FontWeight.w600, maxLines: 1),
                      if (hit.subtitle.isNotEmpty)
                        AppText(hit.subtitle, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                    ],
                  ),
                ),
                if (!hit.active) const AppBadge(label: 'Inactive', tone: BadgeTone.destructive),
                Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class RecentSearchesCard extends ConsumerWidget {
  final List<String> recents;
  final ValueChanged<String> onPick;
  final VoidCallback onClear;
  const RecentSearchesCard({super.key, required this.recents, required this.onPick, required this.onClear});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return AppCard(
      margin: const EdgeInsets.only(bottom: Spacing.lg),
      padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.sm, Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: AppText('Recent searches', variant: TextVariant.subheading, fontWeight: FontWeight.w700, maxLines: 1)),
              Semantics(
                button: true,
                label: 'Clear recent searches',
                excludeSemantics: true,
                child: TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(minimumSize: const Size(kTouchTarget, kTouchTarget), foregroundColor: c.mutedForeground),
                  child: const Text('Clear'),
                ),
              ),
            ],
          ),
          for (final r in recents)
            Semantics(
              button: true,
              label: 'Search $r again',
              excludeSemantics: true,
              child: InkWell(
                onTap: () => onPick(r),
                borderRadius: BorderRadius.circular(Radii.md),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: kTouchTarget),
                  child: Row(
                    spacing: Spacing.md,
                    children: [
                      Icon(LucideIcons.history, size: 16, color: c.mutedForeground),
                      Expanded(child: AppText(r, maxLines: 1)),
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
