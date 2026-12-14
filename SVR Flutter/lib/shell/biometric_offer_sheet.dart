import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/biometrics.dart';
import '../theme/theme.dart';
import '../ui/button.dart';
import '../ui/text.dart';

/// Shows the premium redesigned Biometric Unlock bottom sheet.
/// Resolves with `true` if enabled, `false` or `null` if dismissed/declined.
Future<bool?> showBiometricOfferSheet(
  BuildContext context, {
  required BiometricInfo info,
  required Future<bool> Function() onEnable,
  required VoidCallback onDecline,
}) {
  final container = ProviderScope.containerOf(context);
  final c = container.read(colorsProvider);

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    isDismissible: true,
    enableDrag: true,
    backgroundColor: Colors.transparent,
    barrierColor: c.overlay,
    // Tablet & large screen optimization (flutter-build-responsive-layout)
    constraints: const BoxConstraints(maxWidth: 460),
    builder: (sheetCtx) => _BiometricOfferSheetBody(
      info: info,
      onEnable: onEnable,
      onDecline: onDecline,
    ),
  );
}

class _BiometricOfferSheetBody extends HookConsumerWidget {
  final BiometricInfo info;
  final Future<bool> Function() onEnable;
  final VoidCallback onDecline;

  const _BiometricOfferSheetBody({
    required this.info,
    required this.onEnable,
    required this.onDecline,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final insets = MediaQuery.paddingOf(context);
    final isFace = info.label.toLowerCase().contains('face');
    final biometricIcon = isFace ? LucideIcons.scanFace : LucideIcons.fingerprint;

    final authing = useState(false);

    Future<void> handleEnable() async {
      if (authing.value) return;
      authing.value = true;
      try {
        final success = await onEnable();
        if (success && context.mounted) {
          Navigator.of(context).pop(true);
        }
      } finally {
        if (context.mounted) authing.value = false;
      }
    }

    void handleDecline() {
      if (authing.value) return;
      onDecline();
      Navigator.of(context).pop(false);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 460),
            padding: EdgeInsets.only(
              left: Spacing.xl,
              right: Spacing.xl,
              top: Spacing.sm + 4,
              bottom: insets.bottom + Spacing.lg,
            ),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              border: Border.all(color: c.cardBorder.withValues(alpha: 0.8), width: 1),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x3D000000),
                  blurRadius: 30,
                  offset: Offset(0, -6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Top Header: Drag Handle & Close Button
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 40,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: c.border.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: AppIconButton(
                        label: 'Close',
                        size: 36,
                        icon: Icon(LucideIcons.x, size: 18, color: c.mutedForeground),
                        onPressed: handleDecline,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Spacing.sm),

                // Ambient Glowing Biometric Security Icon Badge
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: isDark
                          ? [
                              (Palette.indigo[950] ?? const Color(0xFF1E1B4B)).withValues(alpha: 0.9),
                              const Color(0xFF1E1B4B),
                            ]
                          : [
                              Palette.indigo[50] ?? const Color(0xFFEEF2FF),
                              Palette.indigo[100] ?? const Color(0xFFE0E7FF),
                            ],
                    ),
                    border: Border.all(
                      color: isDark
                          ? (Palette.indigo[500] ?? const Color(0xFF6366F1)).withValues(alpha: 0.35)
                          : (Palette.indigo[200] ?? const Color(0xFFC7D2FE)),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? (Palette.indigo[500] ?? const Color(0xFF6366F1)).withValues(alpha: 0.22)
                            : (Palette.indigo[400] ?? const Color(0xFF818CF8)).withValues(alpha: 0.18),
                        blurRadius: 20,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Icon(
                      biometricIcon,
                      size: 34,
                      color: isDark ? Palette.indigo[300] : Palette.indigo[600],
                    ),
                  ),
                ),
                const SizedBox(height: Spacing.lg),

                // Typography: Title
                AppText(
                  'Unlock with ${info.label}',
                  variant: TextVariant.title,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: Spacing.xs + 2),

                // Typography: Description
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.sm),
                  child: AppText(
                    'Sign in instantly and skip entering your password each time. Your biometric data stays securely encrypted on your device.',
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: Spacing.md),

                // Trust Badge Pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF0F172A) : Palette.slate[100],
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(
                      color: isDark ? const Color(0xFF1E293B) : (Palette.slate[200] ?? const Color(0xFFE2E8F0)),
                      width: 1,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.shieldCheck, size: 14, color: Palette.emerald[400]),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'Encrypted on this device',
                          style: TextStyle(
                            fontSize: FontSizes.xs,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Palette.slate[300] : Palette.slate[700],
                            decoration: TextDecoration.none,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Spacing.xl),

                // Primary & Secondary Actions
                AppButton(
                  title: authing.value ? 'Authenticating…' : 'Enable ${info.label}',
                  loading: authing.value,
                  size: ButtonSize.lg,
                  fullWidth: true,
                  borderRadius: BorderRadius.circular(Radii.xl),
                  icon: Icon(
                    biometricIcon,
                    size: 18,
                    color: Palette.white,
                  ),
                  onPressed: handleEnable,
                ),
                const SizedBox(height: Spacing.xs),
                AppButton(
                  title: 'Not now',
                  variant: ButtonVariant.ghost,
                  size: ButtonSize.md,
                  fullWidth: true,
                  disabled: authing.value,
                  onPressed: handleDecline,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
