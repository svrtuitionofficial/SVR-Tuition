import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/files.dart';
import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'chat_message.dart';
import 'message_bubble.dart';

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
                // Landscape phone: the sheet is ~320 dp tall, so a fixed 380 would push the download button off screen.
                height: MediaQuery.sizeOf(ctx).height < 500 ? MediaQuery.sizeOf(ctx).height * 0.4 : 380,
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
