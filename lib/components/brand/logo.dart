import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../lib/images.dart';
import '../../theme/theme.dart';

enum LogoSize { sm, md, lg }

// Ported from web components/ui/logo.tsx (sizes sm/md/lg).
const _sizes = {
  LogoSize.sm: (icon: 32.0, text: 18.0, sub: 10.0),
  LogoSize.md: (icon: 48.0, text: 20.0, sub: 12.0),
  LogoSize.lg: (icon: 96.0, text: 34.0, sub: 16.0),
};

class Logo extends ConsumerWidget {
  final LogoSize size;
  final bool showText;
  final bool vertical;
  const Logo({super.key, this.size = LogoSize.md, this.showText = true, this.vertical = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final s = _sizes[size]!;
    final image = Semantics(
      label: 'SVR Tuition logo',
      image: true,
      child: Container(
        width: s.icon,
        height: s.icon,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : const Color.fromRGBO(255, 255, 255, 0.3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.asset('assets/svr-logo.jpeg', fit: BoxFit.cover, cacheWidth: cacheWidthFor(context, s.icon)),
      ),
    );
    final text = showText
        ? Column(
            crossAxisAlignment: vertical ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Flexible(child: Text('SVR', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: s.text, fontWeight: FontWeight.w900, letterSpacing: -0.5, color: c.foreground))),
                  Flexible(child: Text('Tuition', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: s.text, fontWeight: FontWeight.w500, color: isDark ? Palette.blue[400] : Palette.blue[600]))),
                ],
              ),
              if (size != LogoSize.sm)
                Transform.translate(
                  offset: const Offset(0, -2),
                  child: Text(
                    'EXCELLENCE IN EDUCATION',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: s.sub, fontWeight: FontWeight.w500, letterSpacing: s.sub * 0.2, color: c.mutedForeground),
                  ),
                ),
            ],
          )
        : null;
    if (vertical) {
      return Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [image, ?text]);
    }
    // Flexible: at 320 dp with 1.6x system text the wordmark would otherwise overflow the row.
    return Row(mainAxisSize: MainAxisSize.min, spacing: 12, children: [image, if (text != null) Flexible(child: text)]);
  }
}
