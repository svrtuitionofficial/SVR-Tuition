import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/auth/auth_bits.dart';
import '../../components/brand/logo.dart';
import '../../hooks/use_layout.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// Copy ported from web components/landing/{LandingPageContent,BentoGrid}.tsx. PWA install button dropped (native app).
const _revealCopy = "Learning shouldn't be a chore. It should be an experience. We built SVR Tuition to automate the boring stuff, so you can focus on what matters: achieving excellence.";
const _bars = [40, 70, 55, 90, 65, 100];

class LandingScreen extends HookConsumerWidget {
  const LandingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final layout = useLayout();
    void toLogin() => context.push('/login');
    void toSignup() => context.push('/signup');
    final blue = isDark ? Palette.blue[400]! : Palette.blue[600]!;
    final indigo = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    final h1 = TextStyle(fontSize: 40, height: 44 / 40, fontWeight: FontWeight.w900, letterSpacing: -1, color: c.foreground);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AppScreen(
          keyboard: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xxl,
            children: [
              // Nav row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                spacing: Spacing.sm,
                children: [
                  const Logo(size: LogoSize.sm),
                  Flexible(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: Spacing.sm,
                      runSpacing: Spacing.xs,
                      children: [
                        AppButton(title: 'Sign In', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: toLogin),
                        AppButton(title: 'Get Started', size: ButtonSize.sm, onPressed: toSignup),
                      ],
                    ),
                  ),
                ],
              ),

              // HERO
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  spacing: Spacing.lg,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(30, 58, 138, 0.25) : Palette.blue[50],
                        border: Border.all(color: isDark ? Palette.blue[800]! : Palette.blue[200]!),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Container(width: 8, height: 8, decoration: BoxDecoration(color: Palette.blue[600], shape: BoxShape.circle)),
                          // Flexible: at 320 dp with 1.6x system text the uppercase label cannot shrink and
                          // overflowed the pill by 119 px. Wrapping is preferred over clipping the wordmark.
                          Flexible(
                            child: AppText('The Next Generation of Learning'.toUpperCase(), variant: TextVariant.small, color: isDark ? Palette.blue[300] : Palette.blue[700], fontWeight: FontWeight.w600, style: const TextStyle(letterSpacing: 0.8)),
                          ),
                        ],
                      ),
                    ),
                    MediaQuery.withClampedTextScaling(
                      maxScaleFactor: kMaxFontScale,
                      child: Text.rich(
                        TextSpan(text: 'Dominate your ', style: h1, children: [TextSpan(text: 'Academic Journey', style: h1.copyWith(color: indigo))]),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const AppText('A powerful, cinematic, all-in-one suite designed for tutors, students, and parents to track progress, schedule batches, and unlock potential.', tone: TextTone.muted, textAlign: TextAlign.center, fontWeight: FontWeight.w500),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.sm),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          AppButton(title: 'Join as Student', size: ButtonSize.lg, fullWidth: true, onPressed: toSignup, rightIcon: const Icon(LucideIcons.arrowRight, size: 20, color: Palette.white)),
                          AppButton(title: 'I have an account', variant: ButtonVariant.outline, size: ButtonSize.lg, fullWidth: true, onPressed: toLogin),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Text reveal (inverted colors on the web)
              Container(
                padding: const EdgeInsets.all(Spacing.xxl),
                decoration: BoxDecoration(color: c.foreground, borderRadius: BorderRadius.circular(Radii.xxl)),
                child: AppText(_revealCopy, color: c.background, style: const TextStyle(fontSize: 24, height: 32 / 24, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
              ),

              // Bento grid
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: Spacing.sm),
                    child: Column(
                      spacing: 4,
                      children: [
                        AppText('Everything you need.', variant: TextVariant.display, textAlign: TextAlign.center),
                        AppText('Flawlessly executed without compromise.', tone: TextTone.muted, fontWeight: FontWeight.w500),
                      ],
                    ),
                  ),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.md,
                      children: [
                        IconTile(color: blue, size: 56, child: Icon(LucideIcons.chartLine, size: 28, color: blue)),
                        const AppText('Performance Analytics', variant: TextVariant.title),
                        const AppText('Visualize student progress with deep analytics, performance scoring, and actionable insights to focus on areas of improvement.', tone: TextTone.muted),
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.sm),
                          child: RepaintBoundary(
                            child: SizedBox(
                            height: 120,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              spacing: 8,
                              children: [
                                for (var i = 0; i < _bars.length; i++)
                                  Expanded(
                                    child: FractionallySizedBox(
                                      heightFactor: _bars[i] / 100,
                                      child: Opacity(
                                        opacity: 0.85,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: i.isOdd ? Palette.cyan[400] : Palette.blue[600],
                                            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.sm,
                      children: [
                        IconTile(color: indigo, child: Icon(LucideIcons.calendar, size: 24, color: indigo)),
                        const AppText('Smart Scheduling', variant: TextVariant.heading),
                        const AppText('Automate your entire class schedule effortlessly.', tone: TextTone.muted),
                      ],
                    ),
                  ),
                  // Two-up on phones; stacked on 320 dp where a 90 dp card breaks "Attendance" mid-word.
                  () {
                    final pair = [
                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: Spacing.sm,
                          children: [
                            IconTile(color: emerald, child: Icon(LucideIcons.circleCheck, size: 24, color: emerald)),
                            const AppText('Attendance', variant: TextVariant.heading),
                            const AppText('Digital roll calls & push notifications.', variant: TextVariant.caption, tone: TextTone.muted),
                          ],
                        ),
                      ),
                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: Spacing.sm,
                          children: [
                            IconTile(color: amber, child: Icon(LucideIcons.graduationCap, size: 24, color: amber)),
                            const AppText('Workspaces', variant: TextVariant.heading),
                            const AppText('Online tests and assignments.', variant: TextVariant.caption, tone: TextTone.muted),
                          ],
                        ),
                      ),
                    ];
                    return layout.isSmall
                        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: pair)
                        // IntrinsicHeight, not a bare stretch Row: inside the page's scroll view a stretching Row
                        // gets unbounded height and throws "BoxConstraints forces an infinite height" every frame.
                        : IntrinsicHeight(
                            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: [for (final p in pair) Expanded(child: p)]),
                          );
                  }(),
                ],
              ),

              // Final CTA
              AppCard(
                padding: const EdgeInsets.all(Spacing.xxl),
                borderColor: Palette.blue[500]!.withValues(alpha: 0.33),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.lg,
                  children: [
                    Icon(LucideIcons.zap, size: 56, color: Palette.blue[500]),
                    const AppText("Your grades won't raise themselves.", variant: TextVariant.display, textAlign: TextAlign.center),
                    const AppText('Join a community dedicated to educational excellence. Get access to the best tutors, smartest workflows, and instant insights.', tone: TextTone.muted, textAlign: TextAlign.center, fontWeight: FontWeight.w500),
                    AppButton(title: 'Join SVR Tuition Today', size: ButtonSize.lg, fullWidth: true, onPressed: toSignup, rightIcon: const Icon(LucideIcons.arrowRight, size: 20, color: Palette.white)),
                  ],
                ),
              ),

              // Footer
              Container(
                padding: const EdgeInsets.only(top: Spacing.xl),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
                child: Column(
                  spacing: Spacing.sm,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: Spacing.md,
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: c.foreground.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
                          child: Icon(LucideIcons.bookOpen, size: 20, color: c.foreground),
                        ),
                        const AppText('SVR Tuition', variant: TextVariant.heading),
                      ],
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: Spacing.xxl,
                      runSpacing: Spacing.xs,
                      children: [
                        TextLink(onTap: () => context.push('/privacy'), child: const Text('Privacy')),
                        TextLink(onTap: () => context.push('/terms'), child: const Text('Terms')),
                        TextLink(onTap: () => context.push('/contact'), child: const Text('Contact')),
                      ],
                    ),
                    AppText('© ${DateTime.now().year} SVR Tuition. Level up.', variant: TextVariant.small, tone: TextTone.muted),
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
