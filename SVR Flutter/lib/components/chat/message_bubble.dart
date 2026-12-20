import '../../core/supabase.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../data/repositories/portal_workflows_repository.dart';
import '../../lib/confirm.dart';
import '../../lib/device_profile.dart';
import '../../lib/files.dart';
import '../../lib/haptics.dart';
import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chat_message.dart';
import 'voice_note_widgets.dart';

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
  final VoidCallback? onEdited;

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
    this.onEdited,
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
    final canDelete = onDeleteForEveryone != null && !deleted && !m.isPending && !m.isFailed;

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

    Future<void> forwardText() async {
      final toast = ref.read(toastProvider);
      try {
        final tutors = await supabase.rpc('chat_forward_tutors') as List;
        if (!context.mounted) return;
        final tutorId = await showDialog<String>(
          context: context,
          builder: (_) => SimpleDialog(
            title: const Text('Forward text to tutor'),
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('The tutor receives the student name and message text in notifications. Attachments stay in this chat.'),
              ),
              for (final tutor in tutors)
                SimpleDialogOption(
                  onPressed: () => Navigator.of(context).pop(tutor['id'] as String),
                  child: Text(tutor['full_name'] as String? ?? 'Tutor'),
                ),
            ],
          ),
        );
        if (tutorId == null || !context.mounted) return;
        final sent = await supabase.rpc('staff_forward_chat_text', params: {'p_message_id': m.id, 'p_tutor_id': tutorId});
        if (sent != true) throw StateError('Message not forwarded');
        toast.success('Forwarded to tutor notifications');
      } catch (_) {
        if (context.mounted) toast.error('Could not forward the message');
      }
    }

    String fmtTimestamp(String? iso, String fallback) {
      if (iso == null || iso.isEmpty) return fallback;
      final d = DateTime.tryParse(iso)?.toLocal();
      return d == null ? fallback : DateFormat('d MMM y, h:mm a').format(d);
    }

    Future<void> actions() async {
      final hasCopyText = !deleted && (m.text ?? '').trim().isNotEmpty;
      final canEdit = mine && hasCopyText && !m.isPending && !m.isFailed;
      await showAppSheet<void>(
        context,
        title: 'Message actions',
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasCopyText)
              ListTile(
                leading: const Icon(LucideIcons.copy, size: 18),
                title: const Text('Copy text'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await Clipboard.setData(ClipboardData(text: m.text ?? ''));
                  ref.read(toastProvider).success('Message copied');
                },
              ),
            ListTile(
              leading: const Icon(LucideIcons.info, size: 18),
              title: const Text('Message info'),
              onTap: () {
                Navigator.of(ctx).pop();
                showAppSheet<void>(
                  context,
                  title: 'Message info',
                  subtitle: 'Delivery & read details',
                  builder: (_) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      AppCard(
                        padding: const EdgeInsets.all(Spacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Spacing.xs,
                          children: [
                            AppText('Sent: ${fmtTimestamp(m.createdAt, '—')}', variant: TextVariant.small),
                            AppText('Delivered: ${fmtTimestamp(m.deliveredAt, 'Not confirmed')}', variant: TextVariant.small),
                            AppText('Read: ${readReceipts ? (m.isRead ? 'Yes' : 'Not yet') : 'Receipts disabled'}', variant: TextVariant.small),
                            if (m.editedAt != null) AppText('Edited: ${fmtTimestamp(m.editedAt, '—')}', variant: TextVariant.small),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            if (canEdit)
              ListTile(
                leading: const Icon(LucideIcons.pencil, size: 18),
                title: const Text('Edit message'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final text = await showDialog<String>(
                    context: context,
                    builder: (_) => _EditMessageDialog(initialText: m.text ?? ''),
                  );
                  if (text == null || text.trim().isEmpty) return;
                  try {
                    await const PortalWorkflowsRepository().editMessage(messageId: m.id, text: text);
                    onEdited?.call();
                    ref.read(toastProvider).success('Message updated');
                  } catch (e) {
                    ref.read(toastProvider).error(errorMessage(e));
                  }
                },
              ),
            if (!deleted && m.attachmentUrl != null && !m.isPending && !m.isFailed)
              ListTile(
                leading: const Icon(LucideIcons.download, size: 18),
                title: const Text('Save attachment for offline use'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  try {
                    await downloadAndShare(m.attachmentUrl!, m.attachmentName ?? 'attachment', resolveRedirect: false);
                  } catch (_) {
                    if (context.mounted) ref.read(toastProvider).error('Could not save the attachment');
                  }
                },
              ),
            if (canDelete && hasCopyText && !mine)
              ListTile(
                leading: const Icon(LucideIcons.forward, size: 18),
                title: const Text('Forward text to tutor'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  forwardText();
                },
              ),
            if (canDelete)
              ListTile(
                leading: Icon(LucideIcons.trash2, size: 18, color: Palette.rose[600]),
                title: Text('Delete for everyone', style: TextStyle(color: Palette.rose[600])),
                onTap: () {
                  Navigator.of(ctx).pop();
                  askDelete();
                },
              ),
          ],
        ),
      );
    }

    final bubbleText = TextStyle(fontSize: 13.5, height: 19 / 13.5, fontWeight: FontWeight.w400, color: mine ? Palette.white : c.foreground);

    final hasText = (m.text ?? '').trim().isNotEmpty;
    final isAudio = m.attachmentUrl != null && isAudioAttachment(m.attachmentName, m.attachmentUrl);
    final attachment = m.attachmentUrl == null
        ? null
        : isImage
            ? _imagePreview(context, c, isDark)
            : isAudio
                ? VoiceNotePlayer(url: m.attachmentUrl!, name: m.attachmentName, mine: mine, authHeaders: authHeaders)
                : _fileCard(c, isDark);
    final meta = Padding(
      padding: const EdgeInsets.only(top: 1.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Text(
            '${m.editedAt != null ? 'Edited · ' : ''}${chatTime(m.createdAt)}',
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
      hint: 'Long press for message actions',
      child: RawGestureDetector(
        // RN `delayLongPress={350}`.
        gestures: !m.isPending && !m.isFailed
            ? {
                LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                  () => LongPressGestureRecognizer(duration: const Duration(milliseconds: 350)),
                  (r) => r.onLongPress = () {
                    haptics.mediumClick();
                    actions();
                  },
                ),
              }
            : const {},
        child: Opacity(
          opacity: m.isPending ? 0.78 : 1,
          child: Container(
            // Capped so a bubble on a landscape tablet stays a readable line length (phones never reach the cap).
            constraints: BoxConstraints(maxWidth: (MediaQuery.sizeOf(context).width * 0.78).clamp(0.0, 620.0)),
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

    return Padding(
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
    );
  }

  Widget _failAction(IconData icon, Color color, String label, VoidCallback onTap) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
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

class _EditMessageDialog extends StatefulWidget {
  final String initialText;
  const _EditMessageDialog({required this.initialText});

  @override
  State<_EditMessageDialog> createState() => _EditMessageDialogState();
}

class _EditMessageDialogState extends State<_EditMessageDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Edit message'),
        content: TextField(controller: _controller, maxLength: 4000, maxLines: 4, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Save')),
        ],
      );
}
