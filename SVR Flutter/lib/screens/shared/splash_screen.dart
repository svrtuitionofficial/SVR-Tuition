import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../lib/images.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// AppOpeningSplash equivalent shown while the persisted session is restored.
class SplashScreen extends ConsumerWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return Scaffold(
      backgroundColor: c.background,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              // 1024 px source: decode at display size so the first frame on a 2 GB phone is not a 4 MB bitmap.
              child: Image.asset('assets/icon.png', width: 112, height: 112, cacheWidth: cacheWidthFor(context, 112), fit: BoxFit.contain),
            ),
            const Padding(padding: EdgeInsets.only(top: Spacing.lg), child: AppText('SVR Tuition', variant: TextVariant.title)),
            const AppText('EXCELLENCE IN EDUCATION', variant: TextVariant.small, tone: TextTone.muted, style: TextStyle(letterSpacing: 2)),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xxl),
              child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Palette.indigo[isDark ? 400 : 600])),
            ),
          ],
        ),
      ),
    );
  }
}
