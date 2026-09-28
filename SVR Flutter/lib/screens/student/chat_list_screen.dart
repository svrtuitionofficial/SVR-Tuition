import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/chat/chat_inbox.dart';
import '../../components/chat/chat_vectors.dart';
import '../../components/chat/message_bubble.dart' show kChatAccent;
import '../../core/api.dart';
import '../../components/chat/use_chat_thread.dart' show chatPairFilter;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../lib/chat_presence.dart';
import '../../auth/roles.dart';
import '../../lib/device_profile.dart';
import '../../lib/device_tier.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'account_notice.dart';
import 'homework/homework_shared.dart' show AmbientOrb;

class _LastMessage {
  final String? text;
  final String? attachmentName;
  final String createdAt;
  final bool isMe;
  final bool isRead;
  /// Tutor used "delete for everyone" (content cleared).
  final bool deleted;
  const _LastMessage({this.text, this.attachmentName, required this.createdAt, required this.isMe, required this.isRead, this.deleted = false});

  Map<String, dynamic> toJson() => {'text': text, 'attachmentName': attachmentName, 'createdAt': createdAt, 'isMe': isMe, 'isRead': isRead, 'deleted': deleted};
  factory _LastMessage.fromJson(Map<String, dynamic> j) => _LastMessage(
        text: j['text'] as String?,
        attachmentName: j['attachmentName'] as String?,
        createdAt: (j['createdAt'] ?? '').toString(),
        isMe: (j['isMe'] as bool?) ?? false,
        isRead: (j['isRead'] as bool?) ?? false,
        deleted: (j['deleted'] as bool?) ?? false,
      );
}

class _Tutor {
  final String id;
  final String? fullName;
  final String? email;
  final String role;
  final String? avatarUrl;
  final String? batchName;
  final String? subject;
  final bool isPrimary;
  final _LastMessage? lastMessage;
  final int unreadCount;
  const _Tutor({required this.id, this.fullName, this.email, required this.role, this.avatarUrl, this.batchName, this.subject, this.isPrimary = false, this.lastMessage, this.unreadCount = 0});

  _Tutor withMessages(_LastMessage? last, int unread) => _Tutor(id: id, fullName: fullName, email: email, role: role, avatarUrl: avatarUrl, batchName: batchName, subject: subject, isPrimary: isPrimary, lastMessage: last, unreadCount: unread);

  Map<String, dynamic> toJson() => {
        'id': id,
        'full_name': fullName,
        'email': email,
        'role': role,
        'avatar_url': avatarUrl,
        'batchName': batchName,
        'subject': subject,
        'isPrimary': isPrimary,
        'lastMessage': lastMessage?.toJson(),
        'unreadCount': unreadCount,
      };

  factory _Tutor.fromJson(Map<String, dynamic> j) => _Tutor(
        id: (j['id'] ?? '').toString(),
        fullName: j['full_name'] as String?,
        email: j['email'] as String?,
        role: (j['role'] ?? 'tutor').toString(),
        avatarUrl: j['avatar_url'] as String?,
        batchName: j['batchName'] as String?,
        subject: j['subject'] as String?,
        isPrimary: (j['isPrimary'] as bool?) ?? false,
        lastMessage: j['lastMessage'] is Map ? _LastMessage.fromJson(Map<String, dynamic>.from(j['lastMessage'] as Map)) : null,
        unreadCount: (j['unreadCount'] as num?)?.toInt() ?? 0,
      );
}

bool _sameDay(DateTime a, DateTime b) => a.day == b.day && a.month == b.month && a.year == b.year;

// Built once: DateFormat parses its pattern on construction, and this runs for every row on every build.
final _timeFmt = DateFormat('hh:mm a');
final _dayFmt = DateFormat('d MMM');

String _formatChatTime(String iso) {
  try {
    final d = DateTime.parse(iso).toLocal();
    final now = DateTime.now();
    if (_sameDay(d, now)) return _timeFmt.format(d).toLowerCase();
    if (_sameDay(d, now.subtract(const Duration(days: 1)))) return 'Yesterday';
    return _dayFmt.format(d);
  } catch (_) {
    return '';
  }
}

int _ms(String iso) => DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0;

Future<List<_Tutor>> _loadStudentTutors(String uid) async {
  var rawTutors = <_Tutor>[];
  const cols = 'id, sender_id, receiver_id, text, attachment_url, attachment_name, is_read, created_at';
  // Neither read needs the tutor list: they leave with it (one round trip, not two in a row).
  // Egress: the newest few rows cover almost every preview, unread badges only need sender ids, and a tutor
  // quiet for longer gets one targeted row (this was a single 500-row pull of full messages).
  final messagesF = (
    supabase.from('messages').select(cols).or('sender_id.eq.$uid,receiver_id.eq.$uid').order('created_at', ascending: false).limit(60),
    supabase.from('messages').select('sender_id').eq('receiver_id', uid).eq('is_read', false).limit(500),
  ).wait;
  // Awaited inside the try below; a failure before that must not surface as an unhandled error.
  messagesF.ignore();

  try {
    final res = await api<Map<String, dynamic>?>('/api/student/chat/tutors');
    final data = res?['data'];
    if (data is List && data.isNotEmpty) {
      rawTutors = data.whereType<Map>().map((m) => _Tutor.fromJson(Map<String, dynamic>.from(m))).toList();
    }
  } catch (_) {
    // API fallback
  }

  if (rawTutors.isEmpty) {
    try {
      final enr = await studentEnrollmentRows(uid);
      final batchIds = enr.map((e) => e['batch_id']).whereType<String>().where((s) => s.isNotEmpty).toList();
      if (batchIds.isNotEmpty) {
        final bt = await supabase.from('batch_tutors').select('tutor_id, is_primary, batch:batches(name, subject)').inFilter('batch_id', batchIds);
        if (bt.isNotEmpty) {
          final tutorIds = bt.map((r) => r['tutor_id']).whereType<String>().where((s) => s.isNotEmpty).toSet().toList();
          final profiles = await supabase.from('profiles').select('id, full_name, email, role, avatar_url').inFilter('id', tutorIds);
          final profileMap = {for (final p in profiles) p['id'].toString(): p};
          final seen = <String>{};
          for (final row in bt) {
            final tutorId = row['tutor_id'] as String?;
            if (tutorId == null || tutorId.isEmpty || seen.contains(tutorId)) continue;
            seen.add(tutorId);
            final p = profileMap[tutorId];
            final batch = row['batch'] is Map ? row['batch'] as Map : null;
            final batchName = (batch?['name'] as String?) ?? 'Academic';
            final isPrimary = row['is_primary'] == true;
            rawTutors.add(_Tutor(
              id: tutorId,
              fullName: (p?['full_name'] as String?) ?? (isPrimary ? '$batchName Lead Faculty' : '$batchName Faculty Tutor'),
              email: (p?['email'] as String?) ?? 'Assigned Faculty',
              role: 'tutor',
              avatarUrl: p?['avatar_url'] as String?,
              batchName: batch?['name'] as String?,
              subject: batch?['subject'] as String?,
              isPrimary: isPrimary,
            ));
          }
        }
      }
    } catch (_) {
      // ignore
    }
  }

  if (rawTutors.isNotEmpty) {
    try {
      final tutorIds = rawTutors.map((t) => t.id).toSet();
      final (recent, unreadRows) = await messagesF;
      final lastRows = <String, Map<String, dynamic>>{};
      for (final m in recent) {
        final senderId = m['sender_id'] as String?;
        final otherId = senderId == uid ? m['receiver_id'] as String? : senderId;
        if (otherId != null && tutorIds.contains(otherId)) lastRows.putIfAbsent(otherId, () => m);
      }
      final quiet = tutorIds.where((id) => !lastRows.containsKey(id)).toList();
      if (quiet.isNotEmpty && recent.length >= 60) {
        final older = await Future.wait([
          for (final id in quiet) supabase.from('messages').select(cols).or(chatPairFilter(uid, id)).order('created_at', ascending: false).limit(1),
        ]);
        for (var i = 0; i < quiet.length; i++) {
          if (older[i].isNotEmpty) lastRows[quiet[i]] = older[i].first;
        }
      }
      final unread = unreadBySender(unreadRows, only: tutorIds);
      final last = {
        for (final e in lastRows.entries)
          e.key: _LastMessage(
            text: e.value['text'] as String?,
            attachmentName: e.value['attachment_name'] as String?,
            createdAt: (e.value['created_at'] ?? '').toString(),
            isMe: e.value['sender_id'] == uid,
            isRead: (e.value['is_read'] as bool?) ?? false,
            deleted: e.value['text'] == null && e.value['attachment_url'] == null,
          ),
      };

      if (last.isNotEmpty || unread.isNotEmpty) {
        rawTutors = rawTutors.map((t) => t.withMessages(last[t.id], unread[t.id] ?? 0)).toList();

        rawTutors.sort((a, b) {
          if (b.unreadCount != a.unreadCount) return b.unreadCount - a.unreadCount;
          if (a.lastMessage != null && b.lastMessage != null) return _ms(b.lastMessage!.createdAt) - _ms(a.lastMessage!.createdAt);
          if (a.lastMessage != null) return -1;
          if (b.lastMessage != null) return 1;
          return (a.fullName ?? '').compareTo(b.fullName ?? '');
        });
      }
    } catch (_) {
      // ignore
    }
  }

  return rawTutors;
}

class StudentChatListScreen extends HookConsumerWidget {
  const StudentChatListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profile = ref.watch(profileProvider);
    final uid = profile!.id;
    final res = useAsyncData<List<_Tutor>>(
      () => _loadStudentTutors(uid),
      cacheKey: 'student-chat-tutors:$uid',
      keys: [uid],
      encode: (v) => v.map((t) => t.toJson()).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => _Tutor.fromJson(Map<String, dynamic>.from(m))).toList(),
    );
    final data = res.data;

    // The field owns the keystrokes: the screen filters once typing pauses, not on every character.
    final searchCtl = useTextEditingController();
    final query = useDebouncedText(searchCtl, 200);
    final selectedFilter = useState('all');
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    // Back from a thread: its messages are read now, so previews and badges reload even inside the freshness window.
    final reload = useRef(res.refetch);
    reload.value = res.refetch;
    // Tutors who hid their online status never broadcast presence, so they simply show no dot.
    // Lite phones only listen (a presence heartbeat is one more websocket timer on a 2 GB device).
    final broadcast = ref.watch(perfProvider.select((p) => p.presenceBroadcast));
    final online = usePresence(uid, profile.showOnlineStatus && broadcast);

    final availableSubjects = useMemoized(() {
      final subs = <String>{};
      for (final t in data ?? const <_Tutor>[]) {
        if (t.subject != null && t.subject!.isNotEmpty) subs.add(t.subject!);
      }
      return subs.toList();
    }, [data]);

    final totalUnread = useMemoized(() => (data ?? const <_Tutor>[]).fold<int>(0, (acc, t) => acc + t.unreadCount), [data]);

    final tutors = useMemoized(() {
      final s = query.trim().toLowerCase();
      final f = selectedFilter.value;
      return (data ?? const <_Tutor>[]).where((t) {
        if (f == 'unread' && t.unreadCount <= 0) return false;
        if (f != 'all' && f != 'unread') {
          if ((t.subject ?? '').toLowerCase() != f.toLowerCase()) return false;
        }
        if (s.isEmpty) return true;
        return (t.fullName ?? '').toLowerCase().contains(s) ||
            (t.email ?? '').toLowerCase().contains(s) ||
            (t.subject ?? '').toLowerCase().contains(s) ||
            (t.batchName ?? '').toLowerCase().contains(s) ||
            (t.lastMessage?.text ?? '').toLowerCase().contains(s);
      }).toList();
    }, [data, query, selectedFilter.value]);

    Widget heroChip({required Color bg, required Color border, required List<Widget> children}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.full)),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [for (final w in children) w is Text ? Flexible(child: w) : w]),
        );

    // The pill keeps its compact look; the transparent space around it makes the tap area a full touch target.
    Widget filterPill(String label, bool selected, VoidCallback onTap) => Semantics(
          button: true,
          selected: selected,
          child: Tap(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kTouchTarget),
              child: Center(
                widthFactor: 1,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: selected ? kChatAccent : c.card,
                    border: Border.all(color: selected ? kChatAccent : c.cardBorder),
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: selected ? Palette.white : c.foreground)),
                ),
              ),
            ),
          ),
        );

    final filtering = query.isNotEmpty || selectedFilter.value != 'all';

    return AppScreen(
      onRefresh: res.refresh,
      refreshing: res.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          // Suspended / payment-locked: say so here instead of only failing when a message is sent.
          ?accountNotice(chatRestriction(profile)),

          // 1. Sleek, compact hero banner
          Reveal(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(30, 27, 75, 0.4) : const Color(0xfff6f7fe),
                border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.22) : const Color(0xffe0e7ff)),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Stack(
                children: [
                  // Alpha in the fill colour, not an Opacity layer (saves an offscreen buffer per orb).
                  const AmbientOrb(top: -20, right: -15, size: 120, color: Color(0xff6366F1), opacity: 0.14),
                  const AmbientOrb(bottom: -25, left: -15, size: 100, color: Color(0xff10B981), opacity: 0.1),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(
                      spacing: 8,
                      children: [
                        // Left content
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              Row(
                                spacing: 8,
                                children: [
                                  Container(
                                    width: 32,
                                    height: 32,
                                    decoration: BoxDecoration(color: kChatAccent, borderRadius: BorderRadius.circular(10), boxShadow: shadows ? const [BoxShadow(color: Color(0x4d5B4DF0), blurRadius: 6, offset: Offset(0, 2))] : null),
                                    child: const Center(child: Icon(LucideIcons.messageSquare, size: 17, color: Palette.white)),
                                  ),
                                  Flexible(child: Text('Faculty Messages', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -0.2, color: c.foreground))),
                                ],
                              ),
                              // Status chips
                              Wrap(
                                spacing: 5,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  heroChip(
                                    bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.14) : Palette.emerald[50]!,
                                    border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!,
                                    children: [
                                      Container(width: 6, height: 6, decoration: BoxDecoration(color: Palette.emerald[500], shape: BoxShape.circle)),
                                      Text('Realtime Active', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: isDark ? const Color(0xff34d399) : const Color(0xff059669))),
                                    ],
                                  ),
                                  heroChip(
                                    bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.14) : Palette.indigo[50]!,
                                    border: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!,
                                    children: [
                                      Icon(LucideIcons.graduationCap, size: 11, color: isDark ? const Color(0xff818cf8) : const Color(0xff4f46e5)),
                                      Text('${data?.length ?? 0} Assigned Mentors', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: isDark ? const Color(0xff818cf8) : const Color(0xff4f46e5))),
                                    ],
                                  ),
                                  if (totalUnread > 0)
                                    heroChip(
                                      bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.14) : Palette.rose[50]!,
                                      border: isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : Palette.rose[200]!,
                                      children: [
                                        Text('● $totalUnread Unread', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: isDark ? const Color(0xfffb7185) : const Color(0xffe11d48))),
                                      ],
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        // Right vector illustration (static: rasterised once)
                        const SizedBox(width: 80, height: 68, child: Center(child: RepaintBoundary(child: MessengerHeroIllustration()))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 2. Filter tabs & search bar
          Reveal(
            delay: 60,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Wrap(
                    spacing: 6,
                    children: [
                      filterPill('All Mentors (${data?.length ?? 0})', selectedFilter.value == 'all', () => selectedFilter.value = 'all'),
                      if (totalUnread > 0) filterPill('● Unread ($totalUnread)', selectedFilter.value == 'unread', () => selectedFilter.value = 'unread'),
                      for (final sub in availableSubjects)
                        () {
                          final isSel = selectedFilter.value.toLowerCase() == sub.toLowerCase();
                          return filterPill(sub, isSel, () => selectedFilter.value = isSel ? 'all' : sub);
                        }(),
                    ],
                  ),
                  // Search box
                  AppInput(
                    minHeight: 40,
                    placeholder: 'Search mentor by name, subject, or message...',
                    controller: searchCtl,
                    textInputAction: TextInputAction.search,
                    radius: BorderRadius.circular(12),
                    left: Icon(LucideIcons.search, size: 15, color: c.mutedForeground),
                    right: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: searchCtl,
                      builder: (_, v, _) => v.text.isEmpty
                          ? const SizedBox.shrink()
                          : AppIconButton(label: 'Clear search', size: 32, onPressed: searchCtl.clear, icon: Icon(LucideIcons.x, size: 14, color: c.mutedForeground)),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. Conversations list
          Reveal(
            delay: 90,
            child: AppCard(
              padded: false,
              margin: const EdgeInsets.only(top: 4),
              radius: BorderRadius.circular(Radii.xxl),
              child: Padding(
                padding: const EdgeInsets.all(Spacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 5,
                  children: [
                    if (res.loading && data == null)
                      const SkeletonList(count: 3, lines: 2)
                    else if (res.error != null && data == null)
                      ErrorState(error: res.error, onRetry: res.refetch)
                    else if (tutors.isEmpty)
                      EmptyState(
                        title: filtering ? 'No mentors found' : 'No tutor assigned yet',
                        description: filtering
                            ? 'Try clearing the search query or selecting a different filter tab.'
                            : "You're not enrolled in a batch yet. Your faculty mentors appear here as soon as you are.",
                        icon: Icon(LucideIcons.messageSquare, size: 24, color: c.mutedForeground),
                      )
                    else
                      for (var i = 0; i < tutors.length; i++)
                        Reveal(
                          key: ValueKey(tutors[i].id),
                          delay: i < staggerLimit ? 100 + i * 30 : 0,
                          child: _TutorCard(
                            tutor: tutors[i],
                            online: online.contains(tutors[i].id),
                            onTap: () => context
                                .push(Uri(
                                  path: '/student/chat/${tutors[i].id}',
                                  queryParameters: {'name': ?tutors[i].fullName, 'email': ?tutors[i].email},
                                ).toString())
                                .then((_) => reload.value()),
                          ),
                        ),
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

class _TutorCard extends ConsumerWidget {
  final _Tutor tutor;
  final bool online;
  final VoidCallback onTap;
  const _TutorCard({required this.tutor, required this.online, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final t = tutor;
    final hasUnread = t.unreadCount > 0;
    final last = t.lastMessage;
    final cardBg = hasUnread
        ? isDark
            ? const Color.fromRGBO(99, 102, 241, 0.08)
            : const Color(0xfff5f7ff)
        : isDark
            ? const Color.fromRGBO(255, 255, 255, 0.02)
            : const Color(0xffffffff);
    final cardBorder = hasUnread
        ? isDark
            ? const Color.fromRGBO(99, 102, 241, 0.3)
            : const Color(0xffc7d2fe)
        : c.cardBorder;

    Widget badge({required Color bg, required Color border, required Widget child, double? maxWidth}) => Container(
          constraints: maxWidth == null ? null : BoxConstraints(maxWidth: maxWidth),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.sm)),
          child: child,
        );

    return Tap(
      onTap: onTap,
      // Own layer so the row is not re-rasterised by the Reveal entrance / press scale around it.
      child: RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(color: cardBg, border: Border.all(color: cardBorder), borderRadius: BorderRadius.circular(16)),
        child: Row(
          spacing: 11,
          children: [
            // Avatar with online pulse dot
            Stack(
              children: [
                Avatar(name: t.fullName, email: t.email, url: t.avatarUrl, size: 48),
                if (online)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Palette.emerald[500],
                        shape: BoxShape.circle,
                        border: Border.all(width: 2, color: hasUnread ? (isDark ? const Color(0xff1e1b4b) : const Color(0xfff5f7ff)) : c.card),
                      ),
                    ),
                  ),
              ],
            ),
            // Middle details column
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  // Top: name & timestamp
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(child: Text(t.fullName ?? 'Academic Tutor', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: c.foreground))),
                      if (last != null)
                        Text(_formatChatTime(last.createdAt), style: TextStyle(fontSize: 11, fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w500, color: hasUnread ? kChatAccent : c.mutedForeground)),
                    ],
                  ),
                  // Badges: subject & role tags
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      badge(
                        bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!,
                        border: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!,
                        child: Text(t.isPrimary ? 'Lead Faculty' : 'Faculty Mentor', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: c.mutedForeground)),
                      ),
                      if ((t.subject ?? '').isNotEmpty || (t.batchName ?? '').isNotEmpty)
                        badge(
                          maxWidth: 180,
                          bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : const Color(0xffeef2ff),
                          border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : const Color(0xffc7d2fe),
                          child: Text(
                            (t.subject ?? '').isNotEmpty ? '${t.subject}${(t.batchName ?? '').isNotEmpty ? ' • ${t.batchName}' : ''}' : t.batchName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: isDark ? const Color(0xffa5b4fc) : const Color(0xff4f46e5)),
                          ),
                        ),
                    ],
                  ),
                  // Bottom: last message snippet + unread pill / arrow
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Row(
                      spacing: 6,
                      children: [
                        Expanded(
                          child: last != null
                              ? Row(
                                  spacing: 4,
                                  children: [
                                    if (last.isMe) Icon(LucideIcons.checkCheck, size: 13, color: last.isRead ? const Color(0xff38bdf8) : c.mutedForeground),
                                    Expanded(
                                      child: Text(
                                        '${last.isMe ? 'You: ' : ''}${(last.text ?? '').isNotEmpty ? last.text : (last.attachmentName != null ? '📎 ${last.attachmentName}' : last.deleted ? '🚫 Message deleted' : 'Attachment')}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11.5, fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w400, color: hasUnread ? c.foreground : c.mutedForeground),
                                      ),
                                    ),
                                  ],
                                )
                              : Align(
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                                    decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : const Color(0xffeef2ff), borderRadius: BorderRadius.circular(Radii.full)),
                                    child: const Text('💬 Tap to ask your doubt', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: kChatAccent)),
                                  ),
                                ),
                        ),
                        // Unread pill or chevron
                        if (hasUnread)
                          Container(
                            constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: kChatAccent, borderRadius: BorderRadius.circular(9)),
                            child: Text('${t.unreadCount}', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Palette.white)),
                          )
                        else
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.05) : Palette.slate[100], borderRadius: BorderRadius.circular(7)),
                            child: Center(child: Icon(LucideIcons.chevronRight, size: 13, color: c.mutedForeground)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
