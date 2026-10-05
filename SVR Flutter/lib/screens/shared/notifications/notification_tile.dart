import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/date_utils.dart';
import '../../../lib/device_profile.dart';
import '../../../lib/haptics.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'notification_feed.dart';

typedef KindVisual = ({Color bg, Color fg, IconData icon, String cta});

KindVisual kindVisual(NotificationKind kind, bool isDark) => switch (kind) {
  NotificationKind.message => (bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : Palette.rose[100]!, fg: Palette.rose[isDark ? 400 : 600]!, icon: LucideIcons.messageSquare, cta: 'Reply'),
  NotificationKind.homeworkDue => (bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[100]!, fg: Palette.amber[isDark ? 400 : 600]!, icon: LucideIcons.clock, cta: 'Submit'),
  NotificationKind.testDue => (bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.2) : Palette.blue[100]!, fg: Palette.blue[isDark ? 400 : 600]!, icon: LucideIcons.fileText, cta: 'View'),
  NotificationKind.result => (bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100]!, fg: Palette.emerald[isDark ? 400 : 600]!, icon: LucideIcons.award, cta: 'Results'),
  NotificationKind.announcement ||
  NotificationKind.general => (bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]!, fg: Palette.indigo[isDark ? 400 : 600]!, icon: LucideIcons.bell, cta: 'Open'),
};

const _radius = Radius.circular(Radii.xl);

/// One inbox row inside a grouped (inset) section. Swipe right toggles read state, swipe left dismisses;
/// both are also exposed as semantics actions and via long-press for switch/screen-reader users.
class NotificationTile extends HookConsumerWidget {
  final NotificationItem item;
  final bool first;
  final bool last;

  /// Entrance delay in ms; negative = mount in place (already seen, or past the stagger budget).
  final int entranceDelay;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// null = no read toggle (reminders have no read state; a read chat message cannot be un-read without
  /// revoking the sender's blue tick).
  final VoidCallback? onToggleRead;
  final VoidCallback onDismiss;

  const NotificationTile({
    super.key,
    required this.item,
    required this.first,
    required this.last,
    required this.entranceDelay,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleRead,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final motion = ref.watch(perfProvider.select((p) => p.motionScale));
    final still = useReducedMotion() || motion == 0;
    Duration dur(int base) => Duration(milliseconds: still ? 0 : (base * motion).round());

    // Fade + rise driven by transitions (repaint only, no per-frame rebuild). Decided once per row: only rows
    // that animate in carry the wrapper (and its opacity layer), and the tree shape never changes afterwards.
    final animates = useMemoized(() => entranceDelay >= 0 && !still);
    final entrance = useAnimationController(duration: dur(320), initialValue: animates ? 0 : 1);
    useEffect(() {
      if (entrance.isCompleted) return null;
      final t = Timer(dur(entranceDelay), entrance.forward);
      return t.cancel;
    }, const []);
    final curved = useMemoized(() => CurvedAnimation(parent: entrance, curve: fluidCurve), [entrance]);
    useEffect(() => curved.dispose, [curved]);
    final slide = useMemoized(() => Tween(begin: const Offset(0, 0.18), end: Offset.zero).animate(curved), [curved]);

    final v = kindVisual(item.kind, isDark);
    final unread = item.isUnread;
    final radius = BorderRadius.vertical(top: first ? _radius : Radius.zero, bottom: last ? _radius : Radius.zero);
    final accent = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    final body = AnimatedContainer(
      duration: dur(240),
      curve: Curves.easeOut,
      decoration: BoxDecoration(color: unread ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : Palette.indigo[50]) : c.card, borderRadius: radius),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.md + 2, Spacing.md, Spacing.md, Spacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Spacing.md,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: v.bg, borderRadius: BorderRadius.circular(Radii.md)),
                  child: Icon(v.icon, size: 18, color: v.fg),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(
                            child: AppText(item.title, variant: TextVariant.label, fontWeight: unread ? FontWeight.w800 : FontWeight.w600, maxLines: 1),
                          ),
                          AppText(formatRelativeTime(item.createdAt), variant: TextVariant.small, fontWeight: unread ? FontWeight.w700 : FontWeight.w500, color: unread ? accent : c.mutedForeground),
                        ],
                      ),
                      AppText(item.message, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Row(
                          spacing: 6,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: v.bg, borderRadius: BorderRadius.circular(Radii.full)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 3,
                                children: [
                                  AppText(v.cta, variant: TextVariant.small, fontWeight: FontWeight.w700, color: v.fg),
                                  Icon(LucideIcons.chevronRight, size: 12, color: v.fg),
                                ],
                              ),
                            ),
                            if (item.kind != NotificationKind.message && (item.senderName ?? '').isNotEmpty)
                              Flexible(
                                child: AppText('From ${item.senderName}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                              ),
                            const Spacer(),
                            // Reminders are excluded from the unread count, so they must not show its dot either.
                            AnimatedScale(
                              scale: unread ? 1 : 0,
                              duration: dur(200),
                              curve: Curves.easeOutBack,
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                              ),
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
          if (!last)
            Padding(
              padding: const EdgeInsets.only(left: 66),
              child: SizedBox(
                height: hairline,
                child: ColoredBox(color: c.border),
              ),
            ),
        ],
      ),
    );

    Widget swipeBg(Color color, IconData icon, String label, {required bool leading}) => DecoratedBox(
      decoration: BoxDecoration(color: color, borderRadius: radius),
      child: Align(
        alignment: leading ? Alignment.centerLeft : Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.xxl),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: Spacing.sm,
            children: [
              Icon(icon, size: 18, color: Palette.white),
              Text(
                label,
                style: const TextStyle(color: Palette.white, fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    );

    final toggleLabel = item.isRead ? 'Mark unread' : 'Mark read';
    final toggle = onToggleRead;

    final row = Dismissible(
      key: ValueKey('swipe-${item.id}'),
      direction: toggle != null ? DismissDirection.horizontal : DismissDirection.endToStart,
      dismissThresholds: const {DismissDirection.startToEnd: 0.28, DismissDirection.endToStart: 0.4},
      movementDuration: dur(200),
      resizeDuration: still ? null : dur(220),
      background: swipeBg(accent, item.isRead ? LucideIcons.mail : LucideIcons.mailOpen, toggleLabel, leading: true),
      secondaryBackground: swipeBg(isDark ? Palette.slate[600]! : Palette.slate[500]!, LucideIcons.bellOff, 'Dismiss', leading: false),
      onUpdate: (d) {
        if (d.reached && !d.previousReached) haptics.selection();
      },
      // Read toggle: act and spring back (Mail-style), the row stays in the list.
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          toggle?.call();
          return false;
        }
        return true;
      },
      onDismissed: (_) => onDismiss(),
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: toggleLabel): ?toggle,
          const CustomSemanticsAction(label: 'Dismiss'): onDismiss,
        },
        child: Tap(onTap: onTap, onLongPress: onLongPress, haptic: false, scale: 0.985, child: body),
      ),
    );
    return animates
        ? FadeTransition(
            opacity: curved,
            child: SlideTransition(position: slide, child: row),
          )
        : row;
  }
}

/// Section title above each inset group ("Today", "Due soon"…).
class NotificationGroupHeader extends StatelessWidget {
  final String label;
  final int count;
  const NotificationGroupHeader({super.key, required this.label, required this.count});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Spacing.xs, Spacing.lg, Spacing.xs, Spacing.sm),
    child: Semantics(
      header: true,
      child: Row(
        spacing: Spacing.sm,
        children: [
          AppText(label.toUpperCase(), variant: TextVariant.small, tone: TextTone.muted, fontWeight: FontWeight.w800),
          AppText('$count', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    ),
  );
}
