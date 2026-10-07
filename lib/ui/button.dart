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

class AppButton extends HookConsumerWidget {
  final String? title;
  final VoidCallback? onPressed;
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
    final isDisabled = disabled || loading || onPressed == null;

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
                // Flexible + ellipsis: the button has a fixed height, so a long label in a width-constrained
                // slot (nav Wrap at 320 dp with 1.6x system text) must shrink rather than overflow the Row.
                Flexible(
                  child: AppText(title!, variant: size == ButtonSize.sm ? TextVariant.label : TextVariant.subheading, color: fg, maxLines: 1, overflow: TextOverflow.ellipsis),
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
          onTap: isDisabled
              ? null
              : () {
                  if (haptic) haptics.lightClick();
                  onPressed!();
                },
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

    return Semantics(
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
    final button = AnimatedScale(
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
        );
    // Tooltip needs an Overlay; global banners (UploadProgressBanner, PushPrompt) sit above the Navigator's.
    final tooltip = semanticLabel != null && semanticLabel.isNotEmpty && Overlay.maybeOf(context) != null;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: tooltip ? Tooltip(message: semanticLabel, child: button) : button,
    );
  }
}
