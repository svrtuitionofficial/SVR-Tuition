import 'package:flutter/material.dart';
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

class _SheetBody extends ConsumerWidget {
  final String? title, subtitle;
  final Widget? header, footer;
  final double maxHeightFraction;
  final bool scroll;
  final Widget child;
  const _SheetBody({this.title, this.subtitle, this.header, this.footer, required this.maxHeightFraction, required this.scroll, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    // Full-width landscape sheets: keep content off the side cut-out (0 inset in portrait).
    final body = SafeArea(top: false, bottom: false, child: Padding(padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm), child: child));
    final sheet = Container(
      // Clamped: a tall keyboard on a ~360dp landscape window would make this negative (layout assertion).
      constraints: BoxConstraints(maxHeight: (MediaQuery.sizeOf(context).height * maxHeightFraction - MediaQuery.viewInsetsOf(context).bottom).clamp(0.0, double.infinity)),
      padding: EdgeInsets.only(top: Spacing.sm, bottom: MediaQuery.paddingOf(context).bottom + Spacing.md),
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
          ?header,
          if (header == null && (title != null || subtitle != null))
            Padding(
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
            ),
          Flexible(
            child: scroll
                ? SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: body)
                : body,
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
        child: Padding(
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
