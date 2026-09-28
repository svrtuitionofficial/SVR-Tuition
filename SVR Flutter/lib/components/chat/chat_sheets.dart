import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/supabase.dart';
import '../../hooks/use_debounced.dart';
import '../../lib/device_profile.dart';
import '../../lib/files.dart';
import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chat_message.dart';
import 'message_bubble.dart';
import 'use_chat_thread.dart' show chatPairFilter;

/// Image lightbox sheet (title = attachment name, 90% height, "Download Original").
Future<void> showLightboxSheet(BuildContext context, ChatMessage m, Map<String, String>? authHeaders) {
  return showAppSheet<void>(
    context,
    title: m.attachmentName ?? 'Attachment Preview',
    maxHeightFraction: 0.9,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        final isDark = ref.watch(isDarkProvider);
        final url = m.attachmentUrl;
        final src = url == null ? null : chatImageSource(url, authHeaders);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (src != null)
              Container(
                height: 380,
                margin: const EdgeInsets.only(bottom: 12),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: isDark ? c.surface : Palette.slate[100], borderRadius: BorderRadius.circular(Radii.lg)),
                child: CachedNetworkImage(
                  imageUrl: src.url,
                  httpHeaders: src.headers,
                  fadeInDuration: imageFade(),
                  fit: BoxFit.contain,
                  memCacheWidth: cacheWidthFor(ctx, MediaQuery.sizeOf(ctx).width),
                  placeholder: (_, _) => Center(child: CircularProgressIndicator(color: c.primary)),
                  errorWidget: (_, _, _) => Center(child: Icon(LucideIcons.image, color: c.mutedForeground)),
                ),
              ),
            AppButton(
              title: 'Download Original',
              variant: ButtonVariant.outline,
              icon: Icon(LucideIcons.download, size: 16, color: c.foreground),
              onPressed: () {
                if (url != null) downloadAndShare(url, m.attachmentName ?? 'image', resolveRedirect: false).catchError((_) => '');
              },
            ),
          ],
        );
      },
    ),
  );
}

/// Peer faculty profile sheet.
Future<void> showPeerProfileSheet(BuildContext context, ConversationPeer peer) {
  return showAppSheet<void>(
    context,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        final isDark = ref.watch(isDarkProvider);
        Widget infoCard(List<Widget> children) => Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
              child: Row(spacing: 10, children: children),
            );
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: 10,
            children: [
              Avatar(name: peer.name, email: peer.email, size: 70),
              Text(peer.name, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: c.foreground)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : const Color(0xffeef2ff),
                  border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : const Color(0xffc7d2fe)),
                  borderRadius: BorderRadius.circular(Radii.full),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 5,
                  children: [
                    const Icon(LucideIcons.graduationCap, size: 12, color: kChatAccent),
                    Text(peer.profileChip ?? peer.roleLabel, style: const TextStyle(color: kChatAccent, fontSize: 11, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              if (peer.email != null && peer.email!.isNotEmpty)
                infoCard([
                  Icon(LucideIcons.mail, size: 16, color: c.mutedForeground),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Faculty Email', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: c.mutedForeground)),
                        Text(peer.email!, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.foreground)),
                      ],
                    ),
                  ),
                ]),
              infoCard([
                const Icon(LucideIcons.shieldCheck, size: 16, color: kChatAccent),
                Expanded(
                  child: Text(
                    peer.statusLine != null ? '${peer.roleLabel} Status: Active' : 'Faculty Status: Active • Assigned for Homework & Doubts Guidance',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.foreground),
                  ),
                ),
              ]),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  title: 'Back to Conversation',
                  icon: const Icon(LucideIcons.send, size: 15, color: Palette.white),
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Search within one conversation: loaded messages match instantly, then the server `ilike` over the whole
/// pair history (newest 50) merges in. Tapping a hit just closes the sheet.
Future<void> showChatSearchSheet(BuildContext context, {required String myId, required ConversationPeer peer, required List<ChatMessage> messages}) {
  return showAppSheet<void>(
    context,
    title: 'Search messages',
    scroll: false,
    builder: (_) => _ChatSearch(myId: myId, peer: peer, messages: messages),
  );
}

class _ChatSearch extends HookConsumerWidget {
  final String myId;
  final ConversationPeer peer;
  final List<ChatMessage> messages;
  const _ChatSearch({required this.myId, required this.peer, required this.messages});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final controller = useTextEditingController();
    final q = useDebouncedText(controller).trim();
    final ready = q.length >= 2;
    final local = useMemoized(() => ready ? searchLoadedMessages(messages, q) : const <ChatMessage>[], [q]);
    final remote = useMemoized<Future<List<ChatMessage>>?>(() {
      if (!ready) return null;
      // LIKE wildcards typed by the user are literal text.
      final pattern = '%${q.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%';
      return supabase
          .from('messages')
          .select('id, sender_id, text, created_at')
          .or(chatPairFilter(myId, peer.id))
          .ilike('text', pattern)
          .order('created_at', ascending: false)
          .limit(50)
          .then((rows) => [for (final r in rows) ChatMessage.fromJson(r)])
          // Offline / failed: the loaded hits still show.
          .catchError((Object _) => const <ChatMessage>[]);
    }, [q]);
    final snap = useFuture(remote, preserveState: false);
    final results = useMemoized(() => mergeChatSearch(local, snap.data ?? const []), [local, snap.data]);
    final searching = remote != null && snap.connectionState != ConnectionState.done;
    const hit = TextStyle(fontWeight: FontWeight.w800, color: kChatAccent);

    Widget note(String t) => Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: AppText(t, tone: TextTone.muted, textAlign: TextAlign.center),
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          controller: controller,
          placeholder: 'Search this conversation…',
          autofocus: true,
          textInputAction: TextInputAction.search,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
        ),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: (MediaQuery.sizeOf(context).height * 0.55).roundToDouble()),
            child: !ready
                ? note('Type at least 2 characters')
                : results.isEmpty
                ? (searching
                      ? const Padding(
                          padding: EdgeInsets.all(Spacing.lg),
                          child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: kChatAccent))),
                        )
                      : note('No messages found'))
                : ListView.builder(
                    shrinkWrap: true,
                    addAutomaticKeepAlives: false,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
                    itemCount: results.length,
                    itemBuilder: (_, i) {
                      final m = results[i];
                      return Material(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(Radii.md),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(),
                          highlightColor: c.muted,
                          child: Padding(
                            padding: const EdgeInsets.all(Spacing.sm),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 2,
                              children: [
                                Row(
                                  spacing: 8,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        chatSenderLabel(m, peer),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: m.senderId == myId ? c.foreground : kChatAccent),
                                      ),
                                    ),
                                    Text('${chatDayLabel(m.createdAt)} · ${chatTime(m.createdAt)}', style: TextStyle(fontSize: 10.5, color: c.mutedForeground)),
                                  ],
                                ),
                                Text.rich(
                                  highlightMatch(m.text ?? '', q, hit),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, color: c.foreground),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// Text with the first case-insensitive match of [q] in [hit] style; a long lead-in is trimmed so the
/// match lands on the first line.
TextSpan highlightMatch(String text, String q, TextStyle hit) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final i = flat.toLowerCase().indexOf(q.toLowerCase());
  // toLowerCase can change length in a few scripts: plain text beats a mis-sliced highlight.
  if (q.isEmpty || i < 0 || i + q.length > flat.length) return TextSpan(text: flat);
  final start = i > 30 ? i - 20 : 0;
  return TextSpan(
    children: [
      TextSpan(text: '${start > 0 ? '…' : ''}${flat.substring(start, i)}'),
      TextSpan(text: flat.substring(i, i + q.length), style: hit),
      TextSpan(text: flat.substring(i + q.length)),
    ],
  );
}
