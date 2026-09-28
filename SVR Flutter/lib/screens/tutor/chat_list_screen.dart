import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption, PostgrestException, PostgrestFilterBuilder, PostgrestList;

import '../../auth/auth_provider.dart';
import '../../components/chat/chat_inbox.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import '../admin/components/admin_data.dart' show ilikeTerm;

class _StudentLite {
  final String id;
  final String? fullName;
  final String email;
  final String role;
  const _StudentLite({required this.id, this.fullName, required this.email, required this.role});

  factory _StudentLite.fromJson(Map<String, dynamic> j) =>
      _StudentLite(id: (j['id'] as String?) ?? '', fullName: j['full_name'] as String?, email: (j['email'] as String?) ?? '', role: (j['role'] as String?) ?? '');

  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'role': role};
}

const _cols = 'id, full_name, email, role';

Future<List<String>> _batchIds(String uid) async {
  try {
    return [for (final r in await tutorBatchLinkRows(uid)) r['batch_id'] as String];
  } on PostgrestException {
    return const [];
  }
}

/// Active students of the tutor's batches, filtered on the server: one inner join on `enrollments` instead of
/// every enrollment row + an `id=in.(…)` list of every student (which outgrows the URL at a few hundred).
PostgrestFilterBuilder<PostgrestList> _students(List<String> batchIds, String term, {String cols = _cols}) {
  final q = supabase.from('profiles').select('$cols, enrollments!inner(batch_id)').inFilter('enrollments.batch_id', batchIds).eq('enrollments.is_active', true).eq('is_active', true);
  return term.isEmpty ? q : q.or('full_name.ilike.%$term%,email.ilike.%$term%');
}

/// One page by name. [term] must come from [ilikeTerm].
Future<List<_StudentLite>> _fetchStudents(String uid, String term, PageRequest<_StudentLite> page) async {
  final batchIds = await _batchIds(uid);
  if (batchIds.isEmpty) return const [];
  try {
    final rows = await _students(batchIds, term).order('full_name', ascending: true).order('id', ascending: true).range(page.from, page.to);
    return rows.map(_StudentLite.fromJson).toList();
  } on PostgrestException {
    // Inner join refused (relationship not in the schema cache): the original two reads, still paged and searched.
  }
  final List<Map<String, dynamic>> enrollments;
  try {
    enrollments = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true);
  } on PostgrestException {
    return const [];
  }
  if (enrollments.isEmpty) return const [];
  final base = supabase.from('profiles').select(_cols).inFilter('id', enrollments.map((e) => e['student_id'] as String).toSet().toList()).eq('is_active', true);
  final rows = await (term.isEmpty ? base : base.or('full_name.ilike.%$term%,email.ilike.%$term%')).order('full_name', ascending: true).order('id', ascending: true).range(page.from, page.to);
  return rows.map(_StudentLite.fromJson).toList();
}

/// How many students match (the header badge), without their rows. Null when the server cannot say.
Future<int?> _countStudents(String uid, String term) async {
  final batchIds = await _batchIds(uid);
  if (batchIds.isEmpty) return 0;
  try {
    return (await _students(batchIds, term, cols: 'id').limit(1).count(CountOption.exact)).count;
  } on PostgrestException {
    return null;
  }
}

class _Unread {
  final Map<String, int> counts;

  /// Senders with unread messages, most unread first (pinned above the alphabetical list).
  final List<_StudentLite> people;
  const _Unread(this.counts, this.people);

  Map<String, dynamic> toJson() => {'counts': counts, 'people': [for (final p in people) p.toJson()]};
  factory _Unread.fromJson(Object? json) {
    final j = Map<String, dynamic>.from(json as Map);
    return _Unread(
      {for (final e in ((j['counts'] as Map?) ?? const {}).entries) e.key.toString(): (e.value as num).toInt()},
      [for (final p in (j['people'] as List?) ?? const []) _StudentLite.fromJson(Map<String, dynamic>.from(p as Map))],
    );
  }
}

/// Unread badges from one narrow read (sender ids only), then the names of the few senders to pin.
Future<_Unread> _loadUnread(String uid) async {
  final rows = await supabase.from('messages').select('sender_id').eq('receiver_id', uid).eq('is_read', false).limit(1000);
  final counts = unreadBySender(rows);
  final top = sendersByUnread(counts);
  if (top.isEmpty) return _Unread(counts, const []);
  final profiles = await supabase.from('profiles').select(_cols).inFilter('id', top);
  final byId = {for (final p in profiles) p['id'] as String: _StudentLite.fromJson(p)};
  return _Unread(counts, [for (final id in top) ?byId[id]]);
}

class TutorChatListScreen extends HookConsumerWidget {
  const TutorChatListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final searchCtl = useTextEditingController();
    // Keystrokes stay in the field; the server search runs once typing pauses.
    final term = ilikeTerm(useDebouncedText(searchCtl, 300));

    // Rows: a page of students by name, searched by the server. Only the unfiltered first page is kept offline.
    final paged = usePagedQuery<_StudentLite>(
      (page) => _fetchStudents(uid, term, page),
      cacheKey: term.isEmpty ? 'tutor-chat-students:$uid' : null,
      keys: [uid, term],
      idOf: (s) => s.id,
      decodeItem: (j) => _StudentLite.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (s) => s.toJson(),
    );
    // Numbers: how many students match, and who has written (neither needs the student rows).
    final total = useAsyncData<int?>(() => _countStudents(uid, term), cacheKey: term.isEmpty ? 'tutor-chat-count:$uid' : null, keys: [uid, term]);
    final unread = useAsyncData<_Unread>(() => _loadUnread(uid), cacheKey: 'tutor-chat-unread:$uid', keys: [uid], encode: (u) => u.toJson(), decode: _Unread.fromJson);
    final counts = unread.data?.counts ?? const <String, int>{};

    // Conversations waiting for a reply lead the list; a search shows plain matches (badges stay).
    final rows = useMemoized(
      () => pinUnreadFirst<_StudentLite>(term.isEmpty ? (unread.data?.people ?? const []) : const [], paged.items, (s) => s.id),
      [paged.items, unread.data, term],
    );

    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    // Back from a thread: its messages are read now, so the badges reload even inside the 30 s freshness window.
    final reloadUnread = useRef(unread.refetch);
    reloadUnread.value = unread.refetch;
    void openChat(_StudentLite s) => context
        .push(Uri(path: '/tutor/chat/${s.id}', queryParameters: {if (s.fullName != null) 'name': s.fullName!, 'email': s.email}).toString())
        .then((_) => reloadUnread.value());

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Flexible(
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : const Color.fromRGBO(217, 119, 6, 0.1), borderRadius: BorderRadius.circular(Radii.md)),
                      child: Center(child: Icon(LucideIcons.messageSquare, size: 18, color: amber)),
                    ),
                    const Flexible(child: AppText('Student Messages & Doubts', variant: TextVariant.title)),
                  ],
                ),
              ),
              // (No "Realtime Active" badge: this list has no realtime subscription behind it.)
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Flexible(
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.users, size: 16, color: amber),
                    const Flexible(child: AppText('Enrolled Students', variant: TextVariant.label, maxLines: 1)),
                  ],
                ),
              ),
              AppBadge(label: '${total.data ?? paged.items.length}'),
            ],
          ),
          AppInput(
            minHeight: 40,
            placeholder: 'Search by student name or email...',
            controller: searchCtl,
            textInputAction: TextInputAction.search,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            right: ValueListenableBuilder<TextEditingValue>(
              valueListenable: searchCtl,
              builder: (_, v, _) => v.text.isEmpty
                  ? const SizedBox.shrink()
                  : AppIconButton(
                      label: 'Clear search',
                      size: 32,
                      onPressed: searchCtl.clear,
                      icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                    ),
            ),
          ),
        ],
      ),
    );

    Widget empty() {
      if (paged.loading) return const SkeletonList(count: 5);
      if (paged.error != null) return ErrorState(error: paged.error, onRetry: paged.refetch);
      return EmptyState(
        title: 'No students found',
        description: term.isNotEmpty ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.',
        icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
      );
    }

    return AppScreen(
      scroll: false,
      padded: false,
      child: RefreshIndicator(
        onRefresh: () {
          invalidateMyBatches();
          return Future.wait([paged.refresh(), total.refresh(), unread.refresh()]);
        },
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          // Header, then the rows and the paging footer (or the one empty / loading / error block).
          itemCount: rows.isEmpty ? 2 : rows.length + 2,
          separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : Spacing.sm),
          itemBuilder: (context, i) {
            if (i == 0) return header;
            if (rows.isEmpty) return empty();
            if (i == rows.length + 1) return PagedFooter(data: paged);
            final item = rows[i - 1];
            return TutorChatRow(
              key: ValueKey(item.id),
              name: item.fullName,
              email: item.email,
              unread: counts[item.id] ?? 0,
              onInfo: () => showStudentQuickSheet(
                context,
                student: QuickStudent(id: item.id, fullName: item.fullName, email: item.email),
                onChat: (s) => openChat(item),
                onRecordFee: (s) => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': s.id}).toString()),
              ),
              onTap: () {
                haptics.lightClick();
                openChat(item);
              },
            );
          },
        ),
      ),
    );
  }
}

/// One student in the tutor's chat list; [unread] > 0 adds the "n unread" badge under the email.
class TutorChatRow extends ConsumerWidget {
  final String? name;
  final String email;
  final int unread;
  final VoidCallback onTap;
  final VoidCallback onInfo;
  const TutorChatRow({super.key, required this.name, required this.email, this.unread = 0, required this.onTap, required this.onInfo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return ListRow(
      title: name ?? 'Student',
      subtitle: email,
      badge: unread > 0 ? AppBadge(label: '${unreadLabel(unread)} unread', tone: BadgeTone.primary) : null,
      left: Avatar(name: name ?? 'Student', email: email, size: 40),
      right: AppIconButton(
        label: 'Overview of ${name ?? 'student'}',
        onPressed: onInfo,
        icon: Icon(LucideIcons.info, size: 18, color: c.mutedForeground),
      ),
      onTap: onTap,
    );
  }
}
