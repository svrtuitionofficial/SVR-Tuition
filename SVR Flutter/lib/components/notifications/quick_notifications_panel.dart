import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../navigation/role_nav.dart';
import '../../navigation/router.dart';
import '../../screens/shared/notifications/notification_feed.dart' show NotificationKind, kindFor;
import '../../screens/shared/notifications/notification_tile.dart' show kindVisual;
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

/// The dashboard shows a glance, not the inbox: past this many rows "View all" opens the full screen.
const _maxShown = 12;

/// Same icon/colour language as the inbox rows. Stored rows arrive as 'announcement' and are refined from
/// their link (attendance, fees, results…).
NotificationKind _kindOf(QuickNotificationItem n) => switch (n.kind) {
  'message' => NotificationKind.message,
  'homework-due' => NotificationKind.homeworkDue,
  'test-due' => NotificationKind.testDue,
  _ => kindFor(null, n.link),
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
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50],
                borderRadius: BorderRadius.circular(18),
                boxShadow: shadows ? Shadows.card : null,
              ),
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
                child: AppText(
                  'New tutor messages, homework reminders, and exam schedules will appear here.',
                  variant: TextVariant.caption,
                  tone: TextTone.muted,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final cap = visible.value.clamp(0, _maxShown);
    final shown = items.take(cap).toList();
    final remaining = items.length - shown.length;
    final canGrow = remaining > 0 && cap < _maxShown;
    final accent = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget row(QuickNotificationItem n, bool last) {
      final v = kindVisual(_kindOf(n), isDark);
      final target = roleTarget(n.link, role);
      final isUnread = n.isRead == false;
      final content = Container(
        color: isUnread ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : Palette.indigo[50]) : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    decoration: BoxDecoration(color: v.bg, borderRadius: BorderRadius.circular(Radii.md)),
                    child: Icon(v.icon, size: 18, color: v.fg),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Row(
                          spacing: Spacing.xs,
                          children: [
                            Expanded(
                              flex: 3,
                              child: AppText(n.title, variant: TextVariant.label, maxLines: 1, fontWeight: isUnread ? FontWeight.w800 : FontWeight.w600),
                            ),
                            // Large text on a narrow phone: the time yields (ellipsis) before the row overflows.
                            Flexible(
                              flex: 2,
                              child: AppText(
                                formatNotificationTime(n.createdAt),
                                variant: TextVariant.small,
                                fontWeight: isUnread ? FontWeight.w700 : FontWeight.w500,
                                fontSize: 11,
                                color: isUnread ? accent : c.mutedForeground,
                                maxLines: 1,
                                textAlign: TextAlign.end,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          spacing: Spacing.sm,
                          children: [
                            Expanded(
                              child: AppText(
                                n.message == null || n.message!.isEmpty ? 'No description provided.' : n.message!,
                                variant: TextVariant.caption,
                                tone: TextTone.muted,
                                maxLines: 2,
                                style: const TextStyle(height: 17 / 14),
                              ),
                            ),
                            if (isUnread)
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                              ),
                            if (!isUnread && target != null) Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (!last)
              Padding(
                padding: const EdgeInsets.only(left: 62),
                child: SizedBox(
                  height: hairline,
                  child: ColoredBox(color: c.border),
                ),
              ),
          ],
        ),
      );
      if (target == null) return content;
      return Tap(onTap: () => openWebPath(ref, n.link), semanticsLabel: '${isUnread ? 'Unread: ' : ''}${n.title}', scale: 0.985, child: content);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        // One inset group, like the inbox: rows separated by hairlines instead of a card per row.
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.cardBorder),
            borderRadius: BorderRadius.circular(Radii.xl),
            boxShadow: shadows ? Shadows.card : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [for (var i = 0; i < shown.length; i++) row(shown[i], i == shown.length - 1)],
          ),
        ),
        if (remaining > 0)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Tap(
              onTap: canGrow ? () => visible.value += _pageSize : () => context.pushShared('notifications'),
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border.all(color: c.border),
                  borderRadius: BorderRadius.circular(Radii.full),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: Spacing.sm,
                  children: [
                    Flexible(
                      child: AppText(
                        canGrow ? 'Show more notifications' : 'View all notifications',
                        variant: TextVariant.label,
                        fontWeight: FontWeight.w700,
                        maxLines: 1,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100],
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                      child: AppText(
                        '+$remaining',
                        variant: TextVariant.small,
                        color: isDark ? Palette.indigo[300]! : Palette.indigo[700]!,
                        fontWeight: FontWeight.w700,
                      ),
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
