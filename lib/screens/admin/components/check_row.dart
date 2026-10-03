import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Native replacement for the web `<input type="checkbox">` list rows.
class CheckRow extends HookConsumerWidget {
  final bool checked;
  final VoidCallback onToggle;
  final String title;
  final String? subtitle;
  final bool disabled;
  final Widget? right;
  final bool compact;
  /// Optional status chip under the subtitle (e.g. a deactivated student still on a roster).
  final Widget? badge;

  const CheckRow({super.key, required this.checked, required this.onToggle, required this.title, this.subtitle, this.disabled = false, this.right, this.compact = false, this.badge});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final pressed = useState(false);
    final bg = pressed.value ? c.muted : checked && !compact ? c.secondary : Colors.transparent;
    // These rows come in hundreds (batch roster, available students, linking repair lists) and each owns a
    // press state: keep a tap from repainting the whole card it sits in.
    return RepaintBoundary(
      child: Semantics(
      checked: checked,
      enabled: !disabled,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: disabled ? null : (_) => pressed.value = true,
        onTapUp: disabled ? null : (_) => pressed.value = false,
        onTapCancel: disabled ? null : () => pressed.value = false,
        onTap: disabled ? null : onToggle,
        child: _Dim(
          dim: disabled,
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 40 : kTouchTarget),
            padding: EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: compact ? 4 : Spacing.xs),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(Radii.md),
              border: compact ? null : Border.all(color: c.cardBorder),
            ),
            child: Row(
              spacing: Spacing.md,
              children: [
                CheckMark(checked: checked),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(title, variant: TextVariant.label, maxLines: 2),
                      if (subtitle != null && subtitle!.isNotEmpty) AppText(subtitle!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                      if (badge != null) Padding(padding: const EdgeInsets.only(top: 2), child: badge),
                    ],
                  ),
                ),
                ?right,
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Only disabled rows pay for an opacity layer; enabled rows (the common case) skip it entirely.
class _Dim extends StatelessWidget {
  final bool dim;
  final Widget child;
  const _Dim({required this.dim, required this.child});

  @override
  Widget build(BuildContext context) => dim ? Opacity(opacity: 0.6, child: child) : child;
}

/// The 22 dp checkbox square of [CheckRow], reused by selection-mode rows (admin people lists).
class CheckMark extends ConsumerWidget {
  final bool checked;
  const CheckMark({super.key, required this.checked});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: checked ? c.primary : c.inputBorder, width: 2),
        color: checked ? c.primary : Colors.transparent,
      ),
      child: checked ? const Icon(LucideIcons.check, size: 14, color: Palette.white, weight: 700) : null,
    );
  }
}
