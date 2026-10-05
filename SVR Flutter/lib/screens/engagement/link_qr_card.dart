import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../lib/files.dart' show openExternal;
import '../../lib/share.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// A shareable public link with its QR code, copy, share and open.
class LinkQrCard extends ConsumerWidget {
  final String title, subtitle, url, shareMessage;
  final Widget? extra;
  const LinkQrCard({super.key, required this.title, required this.subtitle, required this.url, required this.shareMessage, this.extra});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(title: title, subtitle: subtitle),
          Center(
            child: Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: Palette.white, borderRadius: BorderRadius.circular(Radii.md)),
              child: RepaintBoundary(child: QrImageView(data: url, size: 150, backgroundColor: Palette.white)),
            ),
          ),
          SelectableText(url, textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w600, color: c.foreground)),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(
                title: 'Copy',
                size: ButtonSize.sm,
                variant: ButtonVariant.outline,
                icon: Icon(LucideIcons.copy, size: 14, color: c.foreground),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: url));
                  toast.success('Link copied');
                },
              ),
              AppButton(title: 'Share', size: ButtonSize.sm, icon: const Icon(LucideIcons.share2, size: 14, color: Colors.white), onPressed: () => shareText(shareMessage, title)),
              AppButton(title: 'Open', size: ButtonSize.sm, variant: ButtonVariant.ghost, icon: Icon(LucideIcons.externalLink, size: 14, color: c.foreground), onPressed: () => openExternal(url, context: context)),
            ],
          ),
          ?extra,
        ],
      ),
    );
  }
}
