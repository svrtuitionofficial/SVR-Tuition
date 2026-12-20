import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../auth/auth_provider.dart';
import '../../models/profile.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/device_tier.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';

class _StudentLite {
  final String id;
  final String? fullName;
  final String email;
  final String role;
  /// Newest message either way (preview), its time, whether the tutor sent it, and unread messages from the student.
  final String? lastText;
  final String? lastAt;
  final bool lastIsMe;
  final int unread;
  const _StudentLite({required this.id, this.fullName, required this.email, required this.role, this.lastText, this.lastAt, this.lastIsMe = false, this.unread = 0});

  _StudentLite withChat({String? lastText, String? lastAt, bool lastIsMe = false, int unread = 0}) =>
      _StudentLite(id: id, fullName: fullName, email: email, role: role, lastText: lastText, lastAt: lastAt, lastIsMe: lastIsMe, unread: unread);

  factory _StudentLite.fromJson(Map<String, dynamic> j) => _StudentLite(
        id: (j['id'] as String?) ?? '',
        fullName: j['full_name'] as String?,
        email: (j['email'] as String?) ?? '',
        role: (j['role'] as String?) ?? '',
        lastText: j['last_text'] as String?,
        lastAt: j['last_at'] as String?,
        lastIsMe: j['last_is_me'] == true,
        unread: (j['unread'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {'id': id, 'full_name': fullName, 'email': email, 'role': role, 'last_text': lastText, 'last_at': lastAt, 'last_is_me': lastIsMe, 'unread': unread};
}

int _ms(String? iso) => iso == null ? 0 : (DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0);

String _chatTime(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  bool same(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;
  if (same(d, now)) return DateFormat('h:mm a').format(d).toLowerCase();
  if (same(d, now.subtract(const Duration(days: 1)))) return 'Yesterday';
  return DateFormat('d MMM').format(d);
}

/// Unread first, then most recent conversation, then students never messaged (A–Z). Same order as the student side.
int compareChats(({int unread, String? lastAt, String name}) a, ({int unread, String? lastAt, String name}) b) {
  if (b.unread != a.unread) return b.unread - a.unread;
  if (a.lastAt != null && b.lastAt != null) return _ms(b.lastAt) - _ms(a.lastAt);
  if (a.lastAt != null) return -1;
  if (b.lastAt != null) return 1;
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

class TutorChatListScreen extends HookConsumerWidget {
  const TutorChatListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final searchQuery = useState('');

    final data = useAsyncData<List<_StudentLite>>(
      () async {
        final List<Map<String, dynamic>> batchTutors;
        try {
          batchTutors = await tutorBatchLinkRows(uid);
        } on PostgrestException {
          return [];
        }
        if (batchTutors.isEmpty) return [];
        final List<Map<String, dynamic>> enrollments;
        try {
          enrollments = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchTutors.map((bt) => bt['batch_id'] as String).toList()).eq('is_active', true);
        } on PostgrestException {
          return [];
        }
        if (enrollments.isEmpty) return [];
        final profiles = await supabase
            .from('profiles')
            .select('id, full_name, email, role')
            .inFilter('id', enrollments.map((e) => e['student_id'] as String).toSet().toList())
            .eq('is_active', true)
            .order('full_name', ascending: true);
        var students = profiles.map(_StudentLite.fromJson).toList();
        try {
          // Same queries as the student chat list: newest 500 messages for previews, plus every unread row sent to
          // me (sender ids only) so the badge is right even when a batch broadcast fills the newest 500.
          final res = await Future.wait([
            supabase.from('messages').select('sender_id, receiver_id, text, attachment_name, created_at').isFilter('deleted_at', null).or('sender_id.eq.$uid,receiver_id.eq.$uid').order('created_at', ascending: false).limit(500),
            supabase.from('messages').select('sender_id').eq('receiver_id', uid).eq('is_read', false).limit(1000),
          ]);
          final last = <String, Map<String, dynamic>>{};
          for (final m in res[0]) {
            final other = m['sender_id'] == uid ? m['receiver_id'] : m['sender_id'];
            if (other is String) last.putIfAbsent(other, () => m);
          }
          final unread = <String, int>{};
          for (final m in res[1]) {
            final id = (m['sender_id'] ?? '').toString();
            unread[id] = (unread[id] ?? 0) + 1;
          }
          students = [
            for (final s in students)
              () {
                final m = last[s.id];
                final text = (m?['text'] as String?)?.trim();
                final attachment = m?['attachment_name'] as String?;
                return s.withChat(
                  lastText: m == null ? null : (text != null && text.isNotEmpty ? text.split('\n').first : (attachment != null ? '📎 $attachment' : 'Message deleted')),
                  lastAt: m?['created_at'] as String?,
                  lastIsMe: m != null && m['sender_id'] == uid,
                  unread: unread[s.id] ?? 0,
                );
              }(),
          ]..sort((a, b) => compareChats((unread: a.unread, lastAt: a.lastAt, name: a.fullName ?? a.email), (unread: b.unread, lastAt: b.lastAt, name: b.fullName ?? b.email)));
        } catch (_) {
          // Previews are a bonus: the roster still lists every student (A–Z) if messages cannot be read.
        }
        return students;
      },
      cacheKey: 'tutor-chat-students-v2:$uid',
      keys: [uid],
      encode: (list) => [for (final s in list) s.toJson()],
      decode: (j) => [for (final s in (j as List)) _StudentLite.fromJson(Map<String, dynamic>.from(s as Map))],
    );

    final filtered = useMemoized(() {
      final q = searchQuery.value.toLowerCase().trim();
      final list = data.data ?? const <_StudentLite>[];
      if (q.isEmpty) return list;
      return list.where((s) => (s.fullName?.toLowerCase().contains(q) ?? false) || s.email.toLowerCase().contains(q)).toList();
    }, [data.data, searchQuery.value]);

    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    void openChat(_StudentLite s) => context.push(Uri(path: '${ref.read(profileProvider)?.role == UserRole.admin ? '/admin' : '/tutor'}/chat/${s.id}', queryParameters: {if (s.fullName != null) 'name': s.fullName!, 'email': s.email}).toString());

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
              Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.users, size: 16, color: amber),
                  const AppText('Enrolled Students', variant: TextVariant.label),
                ],
              ),
              AppBadge(label: '${filtered.length}'),
            ],
          ),
          AppInput(
            minHeight: 40,
            placeholder: 'Search by student name or email...',
            value: searchQuery.value,
            onChanged: (v) => searchQuery.value = v,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            right: searchQuery.value.isNotEmpty
                ? AppIconButton(
                    label: 'Clear search',
                    size: 32,
                    onPressed: () => searchQuery.value = '',
                    icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
                  )
                : null,
          ),
        ],
      ),
    );

    Widget empty() {
      if (data.loading && data.data == null) return const SkeletonList(count: 5);
      if (data.error != null && data.data == null) return ErrorState(error: data.error, onRetry: data.refetch);
      return EmptyState(
        title: 'No students found',
        description: searchQuery.value.isNotEmpty ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.',
        icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground),
      );
    }

    return AppScreen(
      scroll: false,
      padded: false,
      child: RefreshIndicator(
        onRefresh: data.refresh,
        color: c.primary,
        backgroundColor: c.card,
        child: ListView.separated(
          padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          itemCount: 1 + (filtered.isEmpty ? 1 : filtered.length),
          separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : Spacing.sm),
          itemBuilder: (context, i) {
            if (i == 0) return header;
            if (filtered.isEmpty) return empty();
            final item = filtered[i - 1];
            return ListRow(
              key: ValueKey(item.id),
              title: item.fullName ?? 'Student',
              subtitle: item.lastText == null ? item.email : '${item.lastIsMe ? 'You: ' : ''}${item.lastText}',
              badge: item.lastAt == null && item.unread == 0
                  ? null
                  : Wrap(
                      spacing: Spacing.sm,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (item.lastAt != null) AppText(_chatTime(item.lastAt!), variant: TextVariant.small, tone: item.unread > 0 ? TextTone.primary : TextTone.muted),
                        if (item.unread > 0) AppBadge(label: '${item.unread > 99 ? '99+' : item.unread} unread', tone: BadgeTone.primary),
                      ],
                    ),
              left: Avatar(name: item.fullName ?? 'Student', email: item.email, size: 40),
              right: AppIconButton(
                label: 'Overview of ${item.fullName ?? 'student'}',
                size: 36,
                onPressed: () => showStudentQuickSheet(
                  context,
                  student: QuickStudent(id: item.id, fullName: item.fullName, email: item.email),
                  onChat: (s) => openChat(item),
                  onRecordFee: (s) => context.push(Uri(path: '/tutor/fees', queryParameters: {'studentId': s.id}).toString()),
                ),
                icon: Icon(LucideIcons.info, size: 18, color: c.mutedForeground),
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
