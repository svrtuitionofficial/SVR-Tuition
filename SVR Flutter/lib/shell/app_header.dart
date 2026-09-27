import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../models/profile.dart';
import '../lib/images.dart';
import '../theme/theme.dart';
import '../ui/motion.dart';
import '../ui/text.dart';
import 'menu_sheet.dart';
import 'notification_bell.dart';

/// Mobile header ported from AppShell: menu button, "SVR Tuition" wordmark (or screen title),
/// theme toggle, notification bell. Used as the custom header for tab screens.
class AppHeader extends ConsumerWidget implements PreferredSizeWidget {
  final UserRole role;
  final String? title;
  const AppHeader({super.key, required this.role, this.title});

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);

    void toggleTheme() {
      haptics.lightClick();
      ref.read(themeProvider.notifier).setPreference(isDark ? ThemePreference.light : ThemePreference.dark);
    }

    return Container(
      decoration: BoxDecoration(
        color: c.card,
        border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context))),
        boxShadow: ref.watch(perfProvider.select((p) => p.shadows)) ? const [BoxShadow(color: Color(0x0d0f172a), blurRadius: 6, offset: Offset(0, 2))] : null,
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 56,
          child: Stack(
            children: [
              // Absolutely centred title / brand; touches pass through to the buttons. Inset past the wider
              // (right) button group on both sides so the title ellipsizes, or the brand drops its wordmark,
              // before it can overlap the icons on 320 dp phones.
              Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg + 40 + Spacing.sm + 40),
                    child: Center(
                      child: title != null ? AppText(title!, variant: TextVariant.subheading, maxLines: 1) : _Brand(isDark: isDark, c: c),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                child: Row(
                  children: [
                    _IconBtn(label: 'Open menu', onTap: () => showMenuSheet(context, ref, role), icon: Icon(LucideIcons.menu, size: 18, color: c.foreground)),
                    const Spacer(),
                    _IconBtn(
                      label: isDark ? 'Switch to light theme' : 'Switch to dark theme',
                      onTap: toggleTheme,
                      icon: Icon(isDark ? LucideIcons.sun : LucideIcons.moon, size: 18, color: c.foreground),
                    ),
                    const SizedBox(width: Spacing.sm),
                    const NotificationBell(),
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

class _Brand extends StatelessWidget {
  final bool isDark;
  final ThemeColors c;
  const _Brand({required this.isDark, required this.c});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Semantics(
              label: 'SVR logo',
              image: true,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : const Color.fromRGBO(0, 0, 0, 0.08)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset('assets/svr-logo.jpeg', fit: BoxFit.contain, cacheWidth: cacheWidthFor(context, 26)),
              ),
            ),
            // 320 dp phones: logo only — the wordmark would collide with the header buttons.
            if (box.maxWidth >= 140)
              Flexible(
                child: Text.rich(
                  TextSpan(
                    style: textStyleFor(TextVariant.subheading, c),
                    children: [
                      const TextSpan(text: 'SVR ', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.3)),
                      TextSpan(text: 'Tuition', style: TextStyle(color: isDark ? Palette.indigo[400] : Palette.indigo[600], fontWeight: FontWeight.w600)),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      );
}

class _IconBtn extends ConsumerWidget {
  final String label;
  final VoidCallback onTap;
  final Widget icon;
  const _IconBtn({required this.label, required this.onTap, required this.icon});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Tap(
      semanticsLabel: label,
      scale: 0.92,
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle, border: Border.all(color: c.border)),
        child: Center(child: icon),
      ),
    );
  }
}
