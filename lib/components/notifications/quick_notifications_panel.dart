import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class QuickNotificationItem {
  final String id;
  final String title;
  final String? message;
  final String createdAt;
  final String? link;
  final String? kind;
  final bool? isRead;
  const QuickNotificationItem({required this.id, required this.title, this.message, required this.createdAt, this.link, this.kind, this.isRead});
}

const _pageSize = 4;

({IconData icon, Color color, Color soft}) _kindStyle(String? kind) => switch (kind) {
      'message' => (icon: LucideIcons.messageSquare, color: Palette.rose[500]!, soft: const Color.fromRGBO(244, 63, 94, 0.15)),
      'homework-due' => (icon: LucideIcons.bookOpen, color: Palette.amber[500]!, soft: const Color.fromRGBO(245, 158, 11, 0.15)),
      'test-due' => (icon: LucideIcons.fileText, color: Palette.blue[500]!, soft: const Color.fromRGBO(59, 130, 246, 0.15)),
      _ => (icon: LucideIcons.bell, color: Palette.indigo[600]!, soft: const Color.fromRGBO(79, 70, 229, 0.15)),
    };

class QuickNotificationsPanel extends HookConsumerWidget {
  final List<QuickNotificationItem> items;
  const QuickNotificationsPanel({super.key, required this.items});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final role = ref.watch(roleProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final visible = useState(_pageSize);

    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xxl),
        child: Column(
          spacing: 6,
          children: [
            Container(
              width: 56,
              height: 56,
              margin: const EdgeInsets.only(bottom: Spacing.xs),
              decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50], borderRadius: BorderRadius.circular(18), boxShadow: shadows ? Shadows.card : null),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(LucideIcons.bell, size: 24, color: Palette.indigo[isDark ? 400 : 600]),
                  Positioned(top: 8, right: 8, child: Icon(LucideIcons.sparkles, size: 14, color: Palette.amber[500])),
                ],
              ),
            ),
            const AppText('No notifications right now', variant: TextVariant.subheading, textAlign: TextAlign.center, fontWeight: FontWeight.w700),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: AppText('New tutor messages, homework reminders, and exam schedules will appear here.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      );
    }

    final shown = items.take(visible.value).toList();
    final remaining = items.length - shown.length;
    final indigoFg = isDark ? Palette.indigo[300]! : Palette.indigo[700]!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        for (final n in shown)
          () {
            final ks = _kindStyle(n.kind);
            final target = roleTarget(n.link, role);
            final isUnread = n.isRead == false;
            final content = Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: isUnread ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : const Color(0xfff6f8ff)) : c.surface,
                border: Border.all(color: isUnread ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : Palette.indigo[200]!) : c.cardBorder),
                borderRadius: BorderRadius.circular(Radii.xl),
                boxShadow: shadows ? Shadows.card : null,
              ),
              child: Stack(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(Spacing.md),
                    child: Row(
                      spacing: Spacing.md,
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: ks.color, borderRadius: BorderRadius.circular(12), boxShadow: shadows ? Shadows.card : null),
                          child: Icon(ks.icon, size: 18, color: Palette.white),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                spacing: Spacing.xs,
                                children: [
                                  Flexible(child: AppText(n.title, variant: TextVariant.label, maxLines: 1, fontWeight: FontWeight.w700)),
                                  AppText(formatNotificationTime(n.createdAt), variant: TextVariant.small, tone: TextTone.muted, fontWeight: FontWeight.w500, fontSize: 11),
                                ],
                              ),
                              AppText(n.message == null || n.message!.isEmpty ? 'No description provided.' : n.message!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2, style: const TextStyle(height: 17 / 14)),
                            ],
                          ),
                        ),
                        if (n.link != null && target != null)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                            decoration: BoxDecoration(
                              color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50],
                              border: Border.all(color: isDark ? Palette.indigo[700]! : Palette.indigo[200]!),
                              borderRadius: BorderRadius.circular(Radii.full),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 2,
                              children: [
                                AppText('View', variant: TextVariant.small, color: indigoFg, fontWeight: FontWeight.w700, fontSize: 11),
                                Icon(LucideIcons.chevronRight, size: 12, color: indigoFg),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Unread indicator dot
                  if (isUnread) Positioned(top: 6, left: 6, child: Container(width: 6, height: 6, decoration: BoxDecoration(color: Palette.indigo[500], shape: BoxShape.circle))),
                ],
              ),
            );
            if (target == null) return content;
            return Tap(onTap: () => openWebPath(ref, n.link), semanticsLabel: 'View ${n.title}', child: content);
          }(),
        if (remaining > 0)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Tap(
              onTap: () => visible.value += _pageSize,
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.full)),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: Spacing.sm,
                  children: [
                    const AppText('Show more notifications', variant: TextVariant.label, fontWeight: FontWeight.w700),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100], borderRadius: BorderRadius.circular(Radii.full)),
                      child: AppText('+$remaining', variant: TextVariant.small, color: indigoFg, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
