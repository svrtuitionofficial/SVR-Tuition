import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../theme/theme.dart';
import 'motion.dart';
import 'text.dart';

enum ButtonVariant { primary, secondary, outline, ghost, destructive, success }

enum ButtonSize { sm, md, lg }

/// Natural width a button label may take before it ellipsises (about 45 characters at the default size).
const double _labelMaxWidth = 360;

class AppButton extends HookConsumerWidget {
  final String? title;
  final VoidCallback? onPressed;

  /// Async handler with a built-in double-submit guard: until the returned future completes, further taps are
  /// ignored and the button shows its spinner. Takes the place of [onPressed] plus a hand-kept `saving` flag
  /// (see also `useSubmitGuard` when several widgets share the flag).
  final Future<void> Function()? onPressedAsync;
  final VoidCallback? onLongPress;
  final ButtonVariant variant;
  final ButtonSize size;
  final Widget? icon;
  final Widget? rightIcon;
  final bool loading;
  final bool disabled;
  final bool fullWidth;
  final bool haptic;
  /// Background override (RN `style.backgroundColor`).
  final Color? color;
  final EdgeInsets? padding;
  /// RN `style.borderRadius` override (e.g. `Radii.full` pills). Default `Radii.lg`.
  final BorderRadius? borderRadius;
  /// RN `children` when no [title].
  final Widget? child;

  const AppButton({
    super.key,
    this.title,
    this.onPressed,
    this.onPressedAsync,
    this.onLongPress,
    this.variant = ButtonVariant.primary,
    this.size = ButtonSize.md,
    this.icon,
    this.rightIcon,
    this.loading = false,
    this.disabled = false,
    this.fullWidth = false,
    this.haptic = true,
    this.color,
    this.padding,
    this.borderRadius,
    this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final reduced = useReducedMotion() || ref.watch(perfProvider.select((p) => p.motionScale == 0));
    final pressed = useState(false);
    final running = useState(false);
    final loading = this.loading || running.value;
    final isDisabled = disabled || loading || (onPressed == null && onPressedAsync == null);
    void press() {
      if (haptic) haptics.lightClick();
      final run = onPressedAsync;
      if (run == null) return onPressed!();
      // Set before the first await: a second tap in the same frame finds the button already busy.
      if (running.value) return;
      running.value = true;
      run().whenComplete(() {
        if (context.mounted) running.value = false;
      });
    }

    final bg = color ??
        switch (variant) {
          ButtonVariant.primary => c.primary,
          ButtonVariant.secondary => c.secondary,
          ButtonVariant.destructive => c.destructive,
          ButtonVariant.success => c.success,
          _ => Colors.transparent,
        };
    final fg = switch (variant) {
      ButtonVariant.primary => Palette.white,
      ButtonVariant.destructive || ButtonVariant.success => isDark ? const Color(0xff0b1220) : Palette.white,
      ButtonVariant.secondary => c.secondaryForeground,
      ButtonVariant.outline => c.foreground,
      ButtonVariant.ghost => c.primary,
    };
    final height = switch (size) { ButtonSize.sm => 40.0, ButtonSize.lg => 56.0, ButtonSize.md => kTouchTarget };
    final outline = variant == ButtonVariant.outline;

    final body = loading
        ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
        : Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: Spacing.sm,
            children: [
              ?icon,
              if (title != null)
                // Flexible: a long label in a width-constrained slot (two dialog buttons on a 320 dp phone at
                // 1.6x text) must give way rather than overflow the Row. It scales down to fit, so "Confirm" stays
                // "Confirm" and not "Confir…"; past [_labelMaxWidth] of natural width it ellipsises first.
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: _labelMaxWidth),
                      child: AppText(title!, variant: size == ButtonSize.sm ? TextVariant.label : TextVariant.subheading, color: fg, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                )
              else
                ?child,
              ?rightIcon,
            ],
          );

    final button = Opacity(
      opacity: isDisabled ? 0.55 : pressed.value ? 0.9 : 1,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius ?? BorderRadius.circular(Radii.lg),
          side: outline ? BorderSide(color: c.inputBorder) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: isDisabled ? null : press,
          onLongPress: isDisabled ? null : onLongPress,
          onHighlightChanged: (v) => pressed.value = v,
          splashColor: variant == ButtonVariant.primary ? Colors.white.withValues(alpha: 0.25) : Palette.slate[300]!.withValues(alpha: 0.5),
          highlightColor: Colors.transparent,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: padding ?? EdgeInsets.symmetric(horizontal: size == ButtonSize.sm ? Spacing.md : Spacing.lg),
            alignment: Alignment.center,
            child: body,
          ),
        ),
      ),
    );

    // container: its own node, like Material's buttons. Without it a lone button merged into the card around it
    // and a screen-reader double tap anywhere on that card pressed the button.
    return Semantics(
      container: true,
      button: true,
      enabled: !isDisabled,
      child: AnimatedScale(
        scale: pressed.value && !reduced && !isDisabled ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: fullWidth ? SizedBox(width: double.infinity, child: button) : button,
      ),
    );
  }
}

/// Round, borderless icon button (RN `IconButton`). [label] is the accessibility label.
class AppIconButton extends HookConsumerWidget {
  final Widget icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final double size;
  final String? label;
  final String? accessibilityLabel;
  final bool haptic;
  /// Optional filled background (RN passes `style.backgroundColor`).
  final Color? color;
  final ButtonVariant? variant;

  const AppIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.onLongPress,
    this.size = kTouchTarget,
    this.label,
    this.accessibilityLabel,
    this.haptic = true,
    this.color,
    this.variant,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final reduced = useReducedMotion() || ref.watch(perfProvider.select((p) => p.motionScale == 0));
    final pressed = useState(false);
    final bg = color ??
        switch (variant) {
          ButtonVariant.primary => c.primary,
          ButtonVariant.secondary => c.secondary,
          ButtonVariant.destructive => c.destructive,
          ButtonVariant.success => c.success,
          ButtonVariant.outline => c.card,
          _ => Colors.transparent,
        };
    final semanticLabel = accessibilityLabel ?? label;
    return Semantics(
      container: true,
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      child: Tooltip(
        message: semanticLabel ?? '',
        child: AnimatedScale(
          scale: pressed.value && !reduced ? 0.92 : 1,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          child: Material(
            color: pressed.value ? c.muted : bg,
            shape: variant == ButtonVariant.outline ? CircleBorder(side: BorderSide(color: c.inputBorder)) : const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed == null
                  ? null
                  : () {
                      if (haptic) haptics.lightClick();
                      onPressed!();
                    },
              onLongPress: onLongPress,
              onHighlightChanged: (v) => pressed.value = v,
              splashColor: Palette.slate[300]!.withValues(alpha: 0.5),
              highlightColor: Colors.transparent,
              child: SizedBox(width: size, height: size, child: Center(child: icon)),
            ),
          ),
        ),
      ),
    );
  }
}
