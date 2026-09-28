import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import 'button.dart';
import 'text.dart';

/// Bottom sheet replacement for Radix Dialog / DialogBase. Resolves with whatever the sheet pops.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  Widget? header,
  required WidgetBuilder builder,
  Widget? footer,
  double maxHeightFraction = 0.9,
  bool scroll = true,
  bool isDismissible = true,
  /// false while a sheet is busy (RN `onClose={() => !saving && close()}`): blocks swipe-to-dismiss.
  bool enableDrag = true,
}) {
  final container = ProviderScope.containerOf(context);
  final c = container.read(colorsProvider);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    backgroundColor: Colors.transparent,
    barrierColor: c.overlay,
    // Tablets / landscape foldables: cap and centre the sheet instead of stretching edge to edge.
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (ctx) => _SheetBody(
      title: title,
      subtitle: subtitle,
      header: header,
      footer: footer,
      maxHeightFraction: maxHeightFraction,
      scroll: scroll,
      child: builder(ctx),
    ),
  );
}

class _SheetBody extends HookConsumerWidget {
  final String? title, subtitle;
  final Widget? header, footer;
  final double maxHeightFraction;
  final bool scroll;
  final Widget child;
  const _SheetBody({this.title, this.subtitle, this.header, this.footer, required this.maxHeightFraction, required this.scroll, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final body = Padding(padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm), child: child);
    final height = MediaQuery.sizeOf(context).height;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final insets = MediaQuery.paddingOf(context);
    // Its share of the window, less the keyboard. In a short window (split screen, landscape) the keyboard can be
    // taller than that share, which made this negative (a layout exception): then the sheet takes whatever is
    // left above the keyboard and below the status bar.
    final room = math.max(0.0, height - keyboard - insets.top);
    final maxHeight = math.max(height * maxHeightFraction - keyboard, math.min(room, 360.0));
    // Keyboard up and little room left (320x568 at 1.6x text, a split-screen half, landscape): the title scrolls
    // away with the content so the field being typed in and the footer's buttons both stay on screen. The body
    // keeps its State (focus, text, scroll) across the switch through the GlobalKey.
    final compact = scroll && keyboard > 0 && maxHeight < 320 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6);
    final bodyKey = useMemoized(GlobalKey.new);
    final keyed = KeyedSubtree(key: bodyKey, child: body);
    final heading = header ??
        (title == null && subtitle == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, bottom: Spacing.sm),
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (title != null) AppText(title!, variant: TextVariant.heading),
                          if (subtitle != null) AppText(subtitle!, variant: TextVariant.caption, tone: TextTone.muted),
                        ],
                      ),
                    ),
                    AppIconButton(label: 'Close', size: 40, onPressed: () => Navigator.of(context).pop(), icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground)),
                  ],
                ),
              ));
    final sheet = Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: EdgeInsets.only(top: Spacing.sm, bottom: insets.bottom + Spacing.md),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.xxl)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 44,
            height: 5,
            margin: const EdgeInsets.only(bottom: Spacing.sm),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.border, borderRadius: BorderRadius.circular(3)),
          ),
          if (!compact) ?heading,
          Flexible(
            child: scroll
                ? SingleChildScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    child: compact ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [?heading, keyed]) : keyed,
                  )
                : keyed,
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.md),
              child: footer,
            ),
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Align(alignment: Alignment.bottomCenter, child: sheet),
    );
  }
}

/// Centered confirm dialog (inline widget, for custom content / loading state).
class ConfirmDialog extends ConsumerWidget {
  final String title;
  final String? message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final bool loading;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final Widget? child;

  const ConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.confirmLabel = 'Confirm',
    this.cancelLabel = 'Cancel',
    this.destructive = false,
    this.loading = false,
    required this.onConfirm,
    required this.onCancel,
    this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Dialog(
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(Spacing.xxl),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.xl)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        // Scrolls when a long message at 1.6x text is taller than a small phone (or a split-screen window).
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Spacing.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppText(title, variant: TextVariant.heading),
              if (message != null)
                Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: AppText(message!, variant: TextVariant.caption, tone: TextTone.muted)),
              ?child,
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xl),
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    Expanded(child: AppButton(title: cancelLabel, variant: ButtonVariant.outline, onPressed: onCancel, disabled: loading)),
                    Expanded(child: AppButton(title: confirmLabel, variant: destructive ? ButtonVariant.destructive : ButtonVariant.primary, onPressed: onConfirm, loading: loading)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Modal flavour of [ConfirmDialog]; resolves true on confirm.
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  String cancelLabel = 'Cancel',
  bool destructive = false,
  Widget? child,
}) async {
  final c = ProviderScope.containerOf(context).read(colorsProvider);
  final r = await showDialog<bool>(
    context: context,
    barrierColor: c.overlay,
    builder: (ctx) => ConfirmDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      destructive: destructive,
      onConfirm: () => Navigator.of(ctx).pop(true),
      onCancel: () => Navigator.of(ctx).pop(false),
      child: child,
    ),
  );
  return r ?? false;
}
