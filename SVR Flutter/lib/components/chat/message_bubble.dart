import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../lib/confirm.dart';
import '../../lib/device_profile.dart';
import '../../lib/files.dart';
import '../../lib/haptics.dart';
import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chat_message.dart';

const kChatAccent = Color(0xff5B4DF0);
const _white75 = Color.fromRGBO(255, 255, 255, 0.75);
const _white70 = Color.fromRGBO(255, 255, 255, 0.7);

/// `expo-image` source: Bearer header only for our own API origin (protected Drive attachments).
({String url, Map<String, String>? headers}) chatImageSource(String url, Map<String, String>? authHeaders) {
  final uri = absoluteApiUrl(url);
  return (url: uri, headers: isApiOrigin(uri) ? authHeaders : null);
}

/// Date separator chip.
class DayChip extends ConsumerWidget {
  final String label;
  const DayChip({super.key, required this.label});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(minWidth: 80),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
            border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
            borderRadius: BorderRadius.circular(Radii.full),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.2, color: c.mutedForeground, leadingDistribution: TextLeadingDistribution.even),
          ),
        ),
      ),
    );
  }
}

class MessageBubble extends ConsumerWidget {
  final ChatMessage message;
  final bool mine;
  final ConversationPeer peer;
  final bool readReceipts;
  final Map<String, String>? authHeaders;
  final VoidCallback onOpenProfile;
  final void Function(ChatMessage) onOpenLightbox;
  final void Function(ChatMessage) onRetry;
  final void Function(ChatMessage) onDiscard;

  /// When set (tutor chat), long-pressing any message offers "Delete for everyone".
  final void Function(ChatMessage)? onDeleteForEveryone;

  /// Swipe right or long-press → reply. Null when the user may not send.
  final void Function(ChatMessage)? onReply;

  /// The quoted message resolved from the loaded thread; null with a [ChatMessage.replyToId] = not loaded.
  final ChatMessage? replyTo;

  const MessageBubble({
    super.key,
    required this.message,
    required this.mine,
    required this.peer,
    required this.readReceipts,
    required this.authHeaders,
    required this.onOpenProfile,
    required this.onOpenLightbox,
    required this.onRetry,
    required this.onDiscard,
    this.onDeleteForEveryone,
    this.onReply,
    this.replyTo,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final m = message;
    final isImage = m.attachmentUrl != null && isImageAttachment(m.attachmentName, m.attachmentUrl);
    // WhatsApp ticks: clock = sending · single = sent · double grey = delivered · double blue = read (if allowed)
    final delivered = (m.deliveredAt != null && m.deliveredAt!.isNotEmpty) || m.isRead;
    final statusIcon = m.isPending
        ? LucideIcons.clock
        : m.isFailed
        ? LucideIcons.circleAlert
        : delivered
        ? LucideIcons.checkCheck
        : LucideIcons.check;
    final deleted = m.deletedAt != null && m.deletedAt!.isNotEmpty;
    final settled = !deleted && !m.isPending && !m.isFailed;
    final canDelete = onDeleteForEveryone != null && settled;
    final canReply = onReply != null && settled;

    Future<void> askDelete() async {
      final ok = await confirm(
        context,
        mine ? 'This message will be removed for you and ${peer.name}.' : 'This message from ${peer.name} will be removed for both of you.',
        title: 'Delete for everyone?',
        confirmLabel: 'Delete',
        destructive: true,
      );
      if (ok) onDeleteForEveryone?.call(m);
    }

    // Reply only → act straight away; with delete too (tutor) → a small action sheet.
    Future<void> longPress() async {
      haptics.mediumClick();
      if (!canDelete) {
        onReply!(m);
        return;
      }
      final action = await showAppSheet<String>(
        context,
        scroll: false,
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          spacing: Spacing.sm,
          children: [
            if (canReply)
              ListRow(title: 'Reply', chevron: false, left: const Icon(LucideIcons.reply, size: 18, color: kChatAccent), onTap: () => Navigator.of(ctx).pop('reply')),
            ListRow(title: 'Delete for everyone', chevron: false, left: Icon(LucideIcons.trash2, size: 18, color: c.destructive), onTap: () => Navigator.of(ctx).pop('delete')),
          ],
        ),
      );
      if (!context.mounted) return;
      if (action == 'reply') onReply?.call(m);
      if (action == 'delete') await askDelete();
    }

    final bubbleText = TextStyle(fontSize: 13.5, height: 19 / 13.5, fontWeight: FontWeight.w400, color: mine ? Palette.white : c.foreground);

    final hasText = (m.text ?? '').trim().isNotEmpty;
    final attachment = m.attachmentUrl == null ? null : (isImage ? _imagePreview(context, c, isDark) : _fileCard(c, isDark));
    final meta = Padding(
      padding: const EdgeInsets.only(top: 1.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            chatTime(m.createdAt),
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w500, color: mine ? _white75 : c.mutedForeground),
          ),
          if (mine && !deleted)
            Icon(
              statusIcon,
              size: 13,
              color: m.isFailed
                  ? const Color(0xfffecdd3)
                  : m.isRead && readReceipts
                  ? const Color(0xff38bdf8)
                  : _white75,
            ),
        ],
      ),
    );
    Widget withMeta(Widget content) => Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, runSpacing: 2, children: [content, meta]);

    final bubble = Semantics(
      hint: canDelete ? 'Long press for message actions' : (canReply ? 'Swipe right or long press to reply' : null),
      customSemanticsActions: canReply ? {const CustomSemanticsAction(label: 'Reply'): () => onReply!(m)} : null,
      child: RawGestureDetector(
        // RN `delayLongPress={350}`.
        gestures: canDelete || canReply
            ? {
                LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                  () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 350)),
                  (r) => r.onLongPress = longPress,
                ),
              }
            : const {},
        child: Opacity(
          opacity: m.isPending ? 0.78 : 1,
          child: Container(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: mine
                ? BoxDecoration(
                    color: kChatAccent,
                    borderRadius: const BorderRadius.only(topLeft: Radius.circular(18), topRight: Radius.circular(18), bottomLeft: Radius.circular(18), bottomRight: Radius.circular(4)),
                    boxShadow: shadows ? const [BoxShadow(color: Color(0x405B4DF0), blurRadius: 6, offset: Offset(0, 2))] : null,
                  )
                : BoxDecoration(
                    color: c.card,
                    border: Border.all(color: c.cardBorder),
                    borderRadius: const BorderRadius.only(topLeft: Radius.circular(18), topRight: Radius.circular(18), bottomRight: Radius.circular(18), bottomLeft: Radius.circular(4)),
                    boxShadow: shadows ? const [BoxShadow(color: Color(0x0a0f172a), blurRadius: 4, offset: Offset(0, 1))] : null,
                  ),
            // Time/ticks ride in a Wrap with the last content block: beside a short message, or on their own
            // right-aligned line under a long one. The bubble shrink-wraps without an IntrinsicWidth pass
            // (which laid every bubble's paragraphs out twice).
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                // Peer sender label on incoming messages
                if (!mine)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: Text(
                      '${peer.name} • ${peer.roleLabel}',
                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.2, color: kChatAccent),
                    ),
                  ),

                if (m.replyToId != null && !deleted) _quote(c, isDark),

                if (deleted)
                  withMeta(
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          Icon(LucideIcons.ban, size: 13, color: mine ? _white75 : c.mutedForeground),
                          Flexible(
                            child: Text(
                              mine ? 'You deleted this message' : 'This message was deleted',
                              style: bubbleText.copyWith(color: mine ? _white75 : c.mutedForeground, fontStyle: FontStyle.italic, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (hasText) ...[
                  ?attachment,
                  withMeta(Text(m.text!, style: bubbleText)),
                ] else if (attachment != null)
                  withMeta(attachment)
                else
                  withMeta(
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          Icon(LucideIcons.info, size: 12, color: mine ? _white70 : c.mutedForeground),
                          Text(
                            '(Empty message)',
                            style: bubbleText.copyWith(color: mine ? _white70 : c.mutedForeground, fontStyle: FontStyle.italic, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Failed message actions
                if (m.isFailed && mine)
                  Container(
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.only(top: 4),
                    decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: Color.fromRGBO(255, 255, 255, 0.25), width: 0.5)),
                    ),
                    // Wrap: a short failed message makes a narrow bubble; at large text the actions drop a line.
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _failAction(LucideIcons.refreshCw, Palette.white, 'Retry', () => onRetry(m)),
                        const Text('•', style: TextStyle(color: Color.fromRGBO(255, 255, 255, 0.5), fontSize: 11)),
                        _failAction(LucideIcons.trash2, const Color.fromRGBO(255, 255, 255, 0.8), 'Discard', () => onDiscard(m)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return _SwipeToReply(
      onReply: canReply ? () => onReply!(m) : null,
      iconBg: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.slate[100]!,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3.5),
        child: Row(
          mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 6,
          children: [
            // Peer avatar on incoming messages
            if (!mine)
              Semantics(
                button: true,
                child: GestureDetector(
                  onTap: onOpenProfile,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Avatar(name: peer.name, email: peer.email, size: 30),
                  ),
                ),
              ),
            Flexible(child: bubble),
          ],
        ),
      ),
    );
  }

  /// Compact quote of the replied-to message (no tap action).
  Widget _quote(ThemeColors c, bool isDark) {
    final r = replyTo;
    final gone = r != null && (r.deletedAt ?? '').isNotEmpty;
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 5),
      decoration: BoxDecoration(
        color: mine
            ? const Color.fromRGBO(255, 255, 255, 0.16)
            : isDark
            ? const Color.fromRGBO(99, 102, 241, 0.14)
            : const Color(0xffeef2ff),
        border: Border(left: BorderSide(color: mine ? Palette.white : kChatAccent, width: 3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          if (r != null)
            Text(
              chatSenderLabel(r, peer),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: mine ? Palette.white : kChatAccent),
            ),
          Text(
            r == null ? 'Original message not loaded' : (gone ? 'Deleted message' : chatSnippet(r)),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, height: 16 / 12, fontStyle: r == null || gone ? FontStyle.italic : null, color: mine ? _white75 : c.mutedForeground),
          ),
        ],
      ),
    );
  }

  Widget _failAction(IconData icon, Color color, String label, VoidCallback onTap) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      // Retry is what a parent on a weak signal reaches for: a full-height tap area, not an 11 dp line of text.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kTouchTarget - 8, minWidth: kTouchTarget),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 4,
          children: [
            Icon(icon, size: 11, color: color),
            Text(
              label,
              style: const TextStyle(color: Palette.white, fontSize: 10.5, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _imagePreview(BuildContext context, ThemeColors c, bool isDark) {
    final m = message;
    final src = chatImageSource(m.attachmentUrl!, authHeaders);
    return Semantics(
      button: true,
      image: true,
      label: m.attachmentName ?? 'Image attachment',
      child: GestureDetector(
        onTap: () => onOpenLightbox(m),
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
          child: Stack(
            children: [
              CachedNetworkImage(
                imageUrl: src.url,
                httpHeaders: src.headers,
                width: 210,
                height: 140,
                fit: BoxFit.cover,
                // Decode at thumbnail size: a 12 MP camera shot must not become a 12 MP bitmap per bubble.
                memCacheWidth: cacheWidthFor(context, 210),
                fadeInDuration: imageFade(200),
                placeholder: (_, _) => Container(width: 210, height: 140, color: isDark ? c.surface : Palette.slate[100]),
                errorWidget: (_, _, _) => Container(
                  width: 210,
                  height: 140,
                  color: isDark ? c.surface : Palette.slate[100],
                  child: Icon(LucideIcons.image, color: c.mutedForeground),
                ),
              ),
              Positioned(
                bottom: 6,
                right: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(color: const Color.fromRGBO(0, 0, 0, 0.65), borderRadius: BorderRadius.circular(Radii.sm)),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Icon(LucideIcons.eye, size: 11, color: Palette.white),
                      Text(
                        'View Photo',
                        style: TextStyle(color: Palette.white, fontSize: 9.5, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fileCard(ThemeColors c, bool isDark) {
    final m = message;
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: () => openFile(m.attachmentUrl!).catchError((_) {}),
        child: Container(
          constraints: const BoxConstraints(minWidth: 180, maxWidth: 240),
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: mine
                ? const Color.fromRGBO(255, 255, 255, 0.16)
                : isDark
                ? const Color.fromRGBO(255, 255, 255, 0.05)
                : Palette.slate[50],
            border: Border.all(color: mine ? const Color.fromRGBO(255, 255, 255, 0.25) : c.cardBorder),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            spacing: 8,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: mine
                      ? const Color.fromRGBO(255, 255, 255, 0.2)
                      : isDark
                      ? const Color.fromRGBO(99, 102, 241, 0.2)
                      : const Color(0xffeef2ff),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Center(child: Icon(LucideIcons.fileText, size: 16, color: mine ? Palette.white : kChatAccent)),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 1,
                  children: [
                    Text(
                      m.attachmentName ?? 'Attached Document',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: mine ? Palette.white : c.foreground),
                    ),
                    Text('Tap to open file', style: TextStyle(fontSize: 9.5, color: mine ? _white75 : c.mutedForeground)),
                  ],
                ),
              ),
              Semantics(
                button: true,
                label: 'Download file',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => downloadAndShare(m.attachmentUrl!, m.attachmentName ?? 'attachment', resolveRedirect: false).catchError((_) => ''),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: mine
                          ? const Color.fromRGBO(255, 255, 255, 0.2)
                          : isDark
                          ? const Color.fromRGBO(255, 255, 255, 0.08)
                          : Palette.slate[100],
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(child: Icon(LucideIcons.download, size: 13, color: mine ? Palette.white : c.foreground)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipe a bubble right to reply: the row follows the finger (capped), a reply icon fades in behind it,
/// one selection haptic at the threshold, and it snaps back on release. Only this row repaints; the
/// controller is created on the first drag, so idle rows hold no ticker.
class _SwipeToReply extends StatefulWidget {
  final Widget child;
  final VoidCallback? onReply;
  final Color iconBg;
  const _SwipeToReply({required this.child, required this.onReply, required this.iconBg});

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> with SingleTickerProviderStateMixin {
  static const _max = 72.0;
  static const _trigger = 52.0;
  AnimationController? _ctrl;
  var _armed = false;

  void _start(DragStartDetails _) {
    if (_ctrl == null) setState(() => _ctrl = AnimationController(vsync: this, upperBound: _max));
    _ctrl!.stop();
  }

  void _update(DragUpdateDetails d) {
    final c = _ctrl!;
    c.value += d.primaryDelta ?? 0;
    final armed = c.value >= _trigger;
    if (armed && !_armed) haptics.selection();
    _armed = armed;
  }

  void _end([Object? _]) {
    final c = _ctrl;
    if (c == null) return;
    if (_armed) widget.onReply?.call();
    _armed = false;
    c.animateBack(0, duration: Duration(milliseconds: (180 * perfBudget.motionScale).round()), curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onReply != null;
    return GestureDetector(
      onHorizontalDragStart: on ? _start : null,
      onHorizontalDragUpdate: on ? _update : null,
      onHorizontalDragEnd: on ? _end : null,
      onHorizontalDragCancel: on ? _end : null,
      child: AnimatedBuilder(
        animation: _ctrl ?? kAlwaysDismissedAnimation,
        child: widget.child,
        builder: (context, child) {
          final dx = _ctrl?.value ?? 0;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 4,
                top: 0,
                bottom: 0,
                child: Opacity(
                  opacity: (dx / _trigger).clamp(0.0, 1.0),
                  child: Center(
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(color: widget.iconBg, shape: BoxShape.circle),
                      child: const Icon(LucideIcons.reply, size: 14, color: kChatAccent),
                    ),
                  ),
                ),
              ),
              Transform.translate(offset: Offset(dx, 0), child: child),
            ],
          );
        },
      ),
    );
  }
}
