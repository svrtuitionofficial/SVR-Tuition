import '../../lib/chat_presence.dart' show useLastSeen;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../lib/device_profile.dart';
import '../../lib/file_validation.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chat_composer.dart';
import 'chat_message.dart';
import 'chat_sheets.dart';
import 'chat_vectors.dart';
import 'message_bubble.dart';

export 'chat_message.dart';
export 'message_bubble.dart' show kChatAccent;

const defaultQuickDoubts = [
  "⏰ What is today's tuition timing?",
  '📅 Is there tuition class today?',
  "📚 I have a doubt in today's homework",
  '❓ Could you clarify question #4?',
  '⏰ When is our next test session?',
  '✅ Thank you for your help!',
];

class EmptyCopy {
  final String title;
  final String subtitle;
  const EmptyCopy({required this.title, required this.subtitle});
}

sealed class _Row {
  final String id;
  const _Row(this.id);
}

class _DayRow extends _Row {
  final String label;
  const _DayRow(super.id, this.label);
}

class _MsgRow extends _Row {
  final ChatMessage msg;
  const _MsgRow(super.id, this.msg);
}

/// Top of the loaded history: a spinner while the next older page loads, or the start-of-thread marker.
class _EdgeRow extends _Row {
  final bool loading;
  const _EdgeRow(this.loading) : super('edge');
}

/// Master-grade, clean chat conversation UI matching SVR PWA aesthetic fidelity. Presentational: the
/// screen owns loading, realtime and sending (same props as the RN component). Renders its own header
/// (no navigator AppBar); the host screen wraps it in a `Scaffold`.
class ConversationView extends HookConsumerWidget {
  final String myId;
  final ConversationPeer peer;
  final List<ChatMessage> messages;
  final bool loading;
  final List<String> quickPrompts;
  final Color accent;
  final EmptyCopy emptyCopy;
  final Future<void> Function(String text) onSendText;
  final Future<void> Function() onPickAttachment;
  final Future<void> Function(PickedFile file)? onSendVoiceNote;
  final void Function(ChatMessage msg) onRetry;
  final void Function(ChatMessage msg) onDiscard;
  final VoidCallback onRefresh;
  final bool sending;
  final VoidCallback? onBack;
  /// true/false = live presence; null = hidden by privacy settings (neutral status line).
  final bool? peerOnline;
  /// Both sides allow read receipts → blue double tick on read. Default true.
  final bool readReceipts;
  /// When set (tutor chat), long-pressing any sent message offers "Delete for everyone".
  final void Function(ChatMessage msg)? onDeleteForEveryone;
  /// false when the signed-in account may not send (payment lock / suspension): composer and quick
  /// prompts go inert and [restrictionReason] is shown in the input instead of the message hint.
  final bool canSend;
  final String? restrictionReason;
  /// Older history paging (infinite scroll towards the top of the thread).
  final bool hasMore;
  final bool loadingOlder;
  final VoidCallback? onLoadOlder;

  const ConversationView({
    super.key,
    required this.myId,
    required this.peer,
    required this.messages,
    required this.loading,
    required this.quickPrompts,
    required this.accent,
    required this.emptyCopy,
    required this.onSendText,
    required this.onPickAttachment,
    this.onSendVoiceNote,
    required this.onRetry,
    required this.onDiscard,
    required this.onRefresh,
    this.sending = false,
    this.onBack,
    this.peerOnline,
    this.readReceipts = true,
    this.onDeleteForEveryone,
    this.canSend = true,
    this.restrictionReason,
    this.hasMore = false,
    this.loadingOlder = false,
    this.onLoadOlder,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lastSeen = useLastSeen(peerOnline == false ? peer.id : '');
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final perf = ref.watch(perfProvider);
    final insetTop = MediaQuery.paddingOf(context).top;
    final listController = useScrollController();
    // Not listened to here: a keystroke must not rebuild the whole thread. ChatComposer watches it for the send button.
    final textController = useTextEditingController();
    final activePrompts = quickPrompts.isNotEmpty ? quickPrompts : defaultQuickDoubts;

    // Bearer token for protected Drive attachments. Token once per thread: re-running per message gave every
    // image a new source object and re-downloaded the whole thread.
    final authHeaders = useState<Map<String, String>?>(null);
    useEffect(() {
      var alive = true;
      getAccessToken().then((t) {
        if (alive && t != null) authHeaders.value = {'Authorization': 'Bearer $t'};
      });
      return () => alive = false;
    }, const []);

    final rows = useMemoized(() {
      final out = <_Row>[];
      var lastDay = '';
      for (final m in messages) {
        if (m.deletedAt != null) continue;
        final day = chatDayKey(m.createdAt);
        if (day != lastDay) {
          out.add(_DayRow('day-$day', chatDayLabel(m.createdAt)));
          lastDay = day;
        }
        out.add(_MsgRow(m.id, m));
      }
      // Newest first for the inverted list: it opens at the bottom without laying out the whole history first.
      final reversed = out.reversed.toList();
      if (loadingOlder || (!hasMore && messages.isNotEmpty)) reversed.add(_EdgeRow(loadingOlder));
      return reversed;
    }, [messages, loadingOlder, hasMore]);

    // Scroll position lives in a notifier: only the jump-to-latest button listens, never the thread.
    final awayFromLatest = useMemoized(() => ValueNotifier(false));
    useEffect(() => awayFromLatest.dispose, [awayFromLatest]);
    final loadOlderRef = useRef(onLoadOlder);
    loadOlderRef.value = hasMore && !loadingOlder ? onLoadOlder : null;
    useEffect(() {
      void onScroll() {
        final p = listController.position;
        awayFromLatest.value = p.pixels > 600;
        // Inverted list: older history is towards maxScrollExtent. Fetch a page before the user reaches it.
        if (p.extentAfter < p.viewportDimension) loadOlderRef.value?.call();
      }

      listController.addListener(onScroll);
      return () => listController.removeListener(onScroll);
    }, [listController]);

    void jumpToLatest() {
      if (!listController.hasClients) return;
      final p = listController.position;
      // A long way up: jump most of it so the animation is short and does not build every row in between.
      if (p.pixels > 3000) listController.jumpTo(1200);
      listController.animateTo(0, duration: Duration(milliseconds: (320 * perf.motionScale).round().clamp(1, 400)), curve: Curves.easeOutCubic);
    }

    // Follow the conversation only when a new newest message lands (not when older pages load above), and
    // only if the reader is already at the bottom or sent it — never yank someone reading history.
    final newest = messages.isEmpty ? null : messages.last;
    useEffect(() {
      if (newest == null) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!listController.hasClients) return;
        if (listController.position.pixels < 240 || newest.senderId == myId) jumpToLatest();
      });
      return null;
    }, [newest?.id]);

    Future<void> send(String value) async {
      final t = value.trim();
      if (t.isEmpty) return;
      textController.clear();
      await onSendText(t);
    }

    void openProfile() => showPeerProfileSheet(context, peer);

    final roundBtnBg = isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!;
    final roundBtnBorder = isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!;

    Widget headerBtn(Widget icon, VoidCallback onTap, {double size = 34, String? label}) => Tap(
          onTap: onTap,
          semanticsLabel: label,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(color: roundBtnBg, border: Border.all(color: roundBtnBorder), borderRadius: BorderRadius.circular(10)),
            child: Center(child: icon),
          ),
        );

    // 1. Master-grade unified header
    final header = Container(
      padding: EdgeInsets.only(left: 12, right: 12, bottom: 8, top: insetTop > 0 ? insetTop + 2 : 8),
      decoration: BoxDecoration(
        color: c.card,
        border: Border(bottom: BorderSide(color: c.cardBorder, width: 0.5)),
        boxShadow: perf.shadows ? const [BoxShadow(color: Color(0x0a0f172a), blurRadius: 4, offset: Offset(0, 2))] : null,
      ),
      child: Row(
        spacing: 8,
        children: [
          if (onBack != null) headerBtn(Icon(LucideIcons.arrowLeft, size: 18, color: c.foreground), onBack!, size: 36, label: 'Back to messages directory'),
          // Peer info area
          Expanded(
            child: Semantics(
              button: true,
              label: '${peer.name} profile',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: openProfile,
                child: Row(
                  spacing: 8,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Avatar(name: peer.name, email: peer.email, size: 38),
                        if (peerOnline == true)
                          Positioned(
                            right: -1,
                            bottom: -1,
                            child: Container(
                              width: 11,
                              height: 11,
                              decoration: BoxDecoration(color: Palette.emerald[500], shape: BoxShape.circle, border: Border.all(color: c.card, width: 2)),
                            ),
                          ),
                      ],
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            spacing: 6,
                            children: [
                              Flexible(
                                child: Text(peer.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -0.2, color: c.foreground)),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : const Color(0xffeef2ff),
                                  border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : const Color(0xffc7d2fe)),
                                  borderRadius: BorderRadius.circular(Radii.sm),
                                ),
                                child: Text(peer.roleLabel, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: isDark ? const Color(0xff818cf8) : const Color(0xff4f46e5))),
                              ),
                            ],
                          ),
                          Padding(
                            padding: const EdgeInsets.only(top: 0.5),
                            child: Row(
                              spacing: 4,
                              children: [
                                Container(width: 6, height: 6, decoration: BoxDecoration(color: peerOnline == true ? Palette.emerald[500] : c.mutedForeground, shape: BoxShape.circle)),
                                Text(
                                  peerOnline == true
                                      ? 'Online'
                                      : peerOnline == false
                                          ? lastSeen ?? 'Offline'
                                          : (peer.statusLine ?? 'Ready to help'),
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: peerOnline == true ? (isDark ? const Color(0xff34d399) : const Color(0xff059669)) : c.mutedForeground),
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
          ),
          // Right action buttons
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 5,
            children: [
              headerBtn(Icon(LucideIcons.info, size: 15, color: c.mutedForeground), openProfile, label: '${peer.name} info'),
              headerBtn(Icon(LucideIcons.refreshCw, size: 14, color: c.mutedForeground), onRefresh, label: 'Refresh conversation'),
            ],
          ),
        ],
      ),
    );

    // 2. Chat canvas with ambient corner glow
    Widget canvas;
    if (loading && messages.isEmpty) {
      canvas = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            const SizedBox(width: 36, height: 36, child: CircularProgressIndicator(color: kChatAccent, strokeWidth: 3)),
            Text('Loading conversation...', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.mutedForeground)),
          ],
        ),
      );
    } else if (messages.isEmpty) {
      canvas = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Spacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              const EmptyChat3DVector(),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(emptyCopy.title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: -0.2, color: c.foreground)),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Text(emptyCopy.subtitle, textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.mutedForeground)),
              ),
              // Prompt suggestion cards
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text('SUGGESTED QUESTIONS • TAP TO SEND', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: c.mutedForeground)),
                    ),
                    for (final p in activePrompts.take(4))
                      Tap(
                        onTap: () => send(p),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
                          child: Row(
                            children: [
                              Expanded(child: Padding(padding: const EdgeInsets.only(right: 8), child: Text(p, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.foreground)))),
                              Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      canvas = ListView.builder(
        controller: listController,
        reverse: true,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
        scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
        // Off-screen bubbles are rebuilt from rows (cheap); keeping every State alive is what eats a 2 GB heap.
        addAutomaticKeepAlives: false,
        addRepaintBoundaries: true,
        itemCount: rows.length,
        itemBuilder: (_, i) {
          final row = rows[i];
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 1),
            child: switch (row) {
              _DayRow(:final label) => DayChip(label: label),
              _EdgeRow(:final loading) => loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: kChatAccent))),
                    )
                  : const DayChip(label: 'Start of conversation'),
              _MsgRow(:final msg) => MessageBubble(
                  key: ValueKey(msg.id),
                  message: msg,
                  mine: msg.senderId == myId,
                  peer: peer,
                  readReceipts: readReceipts,
                  authHeaders: authHeaders.value,
                  onOpenProfile: openProfile,
                  onOpenLightbox: (m) => showLightboxSheet(context, m, authHeaders.value),
                  onRetry: onRetry,
                  onDiscard: onDiscard,
                  onDeleteForEveryone: onDeleteForEveryone,
                  onEdited: onRefresh,
                ),
            },
          );
        },
      );
    }

    // Alpha in the fill, not an Opacity layer (no saveLayer). Lite phones skip the ambient orbs entirely.
    Widget orb(Color color, double opacity) => IgnorePointer(
          child: Container(width: 180, height: 180, decoration: BoxDecoration(color: color.withValues(alpha: opacity), shape: BoxShape.circle)),
        );
    final orbs = perf.level != PerfLevel.lite;

    // 2b. Thread pane. Keyed so it keeps its element (and scroll position) when the header / quick strip below
    // come and go around it.
    final thread = Expanded(
      key: const ValueKey('thread'),
      child: ClipRect(
        child: Stack(
          children: [
            if (orbs) Positioned(top: -40, right: -30, child: orb(const Color(0xff6366F1), 0.05)),
            if (orbs) Positioned(bottom: -40, left: -30, child: orb(const Color(0xff10B981), 0.04)),
            Positioned.fill(child: canvas),
            Positioned(
              right: 14,
              bottom: 12,
              child: ValueListenableBuilder<bool>(
                valueListenable: awayFromLatest,
                builder: (_, away, child) => AnimatedScale(
                  scale: away ? 1 : 0,
                  duration: Duration(milliseconds: (180 * perf.motionScale).round()),
                  curve: Curves.easeOutBack,
                  child: child,
                ),
                child: Tap(
                  onTap: jumpToLatest,
                  semanticsLabel: 'Jump to latest message',
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.card,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.cardBorder),
                      boxShadow: perf.shadows ? const [BoxShadow(color: Color(0x1a0f172a), blurRadius: 8, offset: Offset(0, 2))] : null,
                    ),
                    child: Icon(LucideIcons.chevronsDown, size: 18, color: c.foreground),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    // 3. Quick doubts strip
    final quick = canSend ? QuickDoubtsBar(prompts: activePrompts, onPick: (p) => textController.text = p) : null;
    // 4. Composer
    final composer = ChatComposer(
      controller: textController,
      peerFirstName: peer.name.split(' ')[0],
      sending: sending,
      onSend: () => send(textController.text),
      onAttach: () => onPickAttachment(),
      onSendVoiceNote: onSendVoiceNote == null ? null : (f) => onSendVoiceNote!(f),
      enabled: canSend,
      disabledHint: restrictionReason,
    );
    final compact = MediaQuery.sizeOf(context).height < 500;

    return ColoredBox(
      color: c.background,
      // Landscape: the notch / camera cut-out sits on the left or right edge (no-op in portrait).
      child: SafeArea(
        top: false,
        bottom: false,
        // Only this builder re-runs while the keyboard animates; it reuses the widgets built above.
        child: LayoutBuilder(
          builder: (_, box) {
            // Landscape phone with the keyboard up leaves ~150 dp: keep the thread and composer and drop the header
            // and quick strip until the keyboard closes. Portrait (height >= 500) always shows all four.
            final tight = compact && box.maxHeight < 240;
            return Column(
              children: [
                tight ? SizedBox(height: insetTop) : header,
                thread,
                if (!tight && quick != null) quick,
                composer,
              ],
            );
          },
        ),
      ),
    );
  }
}
