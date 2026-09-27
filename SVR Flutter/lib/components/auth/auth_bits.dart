import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../navigation/router.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Small shared pieces for the auth + public screens (port of components/auth/AuthBits.tsx).

/// Public pages (contact / privacy / terms) live in the auth stack *and* every role stack. Push the one that
/// belongs to the stack we are currently in so the back button behaves.
void pushPublic(BuildContext context, String name) {
  final loc = GoRouterState.of(context).uri.path;
  if (RegExp(r'^/(student|tutor|parent|admin)').hasMatch(loc)) {
    context.pushShared(name);
  } else {
    context.push('/$name');
  }
}

enum BannerKind { error, success, info }

class AuthBanner extends ConsumerWidget {
  final BannerKind kind;
  final String message;
  const AuthBanner({super.key, required this.kind, required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final fg = switch (kind) { BannerKind.error => c.destructive, BannerKind.success => c.success, BannerKind.info => c.info };
    final bg = switch (kind) {
      BannerKind.error => isDark ? const Color.fromRGBO(248, 113, 113, 0.12) : Palette.red[50]!,
      BannerKind.success => isDark ? const Color.fromRGBO(52, 211, 153, 0.12) : Palette.emerald[50]!,
      BannerKind.info => isDark ? const Color.fromRGBO(34, 211, 238, 0.12) : Palette.cyan[50]!,
    };
    final icon = switch (kind) { BannerKind.error => LucideIcons.circleAlert, BannerKind.success => LucideIcons.circleCheck, BannerKind.info => LucideIcons.info };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(color: bg, border: Border.all(color: fg), borderRadius: BorderRadius.circular(Radii.lg)),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Icon(icon, size: 18, color: fg),
            Expanded(child: AppText(message, variant: TextVariant.caption, color: fg)),
          ],
        ),
      ),
    );
  }
}

/// "Privacy Policy · Terms of Service" + copyright under the auth cards.
class AuthFooter extends StatelessWidget {
  final bool links;
  const AuthFooter({super.key, this.links = true});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Spacing.md),
        child: Column(
          spacing: Spacing.sm,
          children: [
            if (links)
              // Wrap, not Row: at 320 dp with 1.6x system text the two links overflow a single line.
              Wrap(
                alignment: WrapAlignment.center,
                spacing: Spacing.xl,
                runSpacing: Spacing.xs,
                children: [
                  TextLink(onTap: () => pushPublic(context, 'privacy'), child: const Text('Privacy Policy')),
                  TextLink(onTap: () => pushPublic(context, 'terms'), child: const Text('Terms of Service')),
                ],
              ),
            AppText('© ${DateTime.now().year} SVR Tuition · Excellence in Education', variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
      );
}

class TextLink extends StatelessWidget {
  /// A [Text] (its data is rendered as a label) — mirrors RN `children`.
  final Text child;
  final VoidCallback onTap;
  final TextTone tone;
  const TextLink({super.key, required this.child, required this.onTap, this.tone = TextTone.muted});

  @override
  Widget build(BuildContext context) => Semantics(
        link: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.centerLeft,
            child: AppText(child.data ?? '', variant: TextVariant.label, tone: tone),
          ),
        ),
      );
}

class OrDivider extends ConsumerWidget {
  final String label;
  const OrDivider({super.key, this.label = 'or'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final line = Expanded(child: Container(height: 1 / MediaQuery.devicePixelRatioOf(context), color: c.border));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
      child: Row(spacing: Spacing.md, children: [line, AppText(label, variant: TextVariant.small, tone: TextTone.muted), line]),
    );
  }
}

/// Rounded pill with icon (web `inline-flex rounded-full border bg-primary/10`).
class Pill extends ConsumerWidget {
  final Widget? icon;
  final String label;
  final Color? color;
  const Pill({super.key, this.icon, required this.label, this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final col = color ?? ref.watch(colorsProvider).primary;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: col.withValues(alpha: 0.10),
          border: Border.all(color: col.withValues(alpha: 0.33)),
          borderRadius: BorderRadius.circular(Radii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [?icon, AppText(label, variant: TextVariant.small, color: col, fontWeight: FontWeight.w600)],
        ),
      ),
    );
  }
}

/// Square tinted icon container.
class IconTile extends StatelessWidget {
  final Widget child;
  final Color color;
  final double size;
  final bool round;
  const IconTile({super.key, required this.child, required this.color, this.size = 48, this.round = false});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(round ? size / 2 : size / 3.5)),
        child: child,
      );
}

/// Numbered legal section heading + body. [n] is an int (rendered in a tinted square) or a Widget.
class NumberedSection extends ConsumerWidget {
  final Object n;
  final String title;
  final List<Widget> children;
  const NumberedSection({super.key, required this.n, required this.title, required this.children});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            if (n is int)
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                child: AppText('$n', variant: TextVariant.small, tone: TextTone.primary, fontWeight: FontWeight.w700),
              )
            else
              n as Widget,
            Expanded(child: AppText(title, variant: TextVariant.heading)),
          ],
        ),
        ...children,
      ],
    );
  }
}

class Bullet extends ConsumerWidget {
  /// Plain text, or a rich [Widget] (RN nested `<Text>`).
  final Object child;
  final Widget? icon;
  const Bullet({super.key, required this.child, this.icon});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        icon ?? AppText('•', variant: TextVariant.caption, color: c.mutedForeground),
        Expanded(child: child is String ? AppText(child as String, variant: TextVariant.caption, tone: TextTone.muted) : child as Widget),
      ],
    );
  }
}

/// Muted inset box (web `rounded-2xl border bg-muted/30 p-4`).
class InsetBox extends ConsumerWidget {
  final List<Widget> children;
  final Color? borderColor;
  final Color? color;
  final double gap;
  const InsetBox({super.key, required this.children, this.borderColor, this.color, this.gap = Spacing.sm});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(color: color ?? c.surface, border: Border.all(color: borderColor ?? c.border), borderRadius: BorderRadius.circular(Radii.xl)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: gap, children: children),
    );
  }
}

/// Inline tappable text piece (RN nested `<Text onPress>`), for use inside a `Text.rich` via [WidgetSpan].
WidgetSpan linkSpan(String text, VoidCallback onTap, ThemeColors c, {TextVariant variant = TextVariant.caption}) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: GestureDetector(onTap: onTap, child: AppText(text, variant: variant, tone: TextTone.primary)),
    );
