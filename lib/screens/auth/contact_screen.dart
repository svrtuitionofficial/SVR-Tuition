import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'privacy_screen.dart' show ButtonPair;

const supportEmail = 'svr.tuition.official@gmail.com';

Future<void> mailto([String? subject]) async {
  try {
    await launchUrl(Uri(scheme: 'mailto', path: supportEmail, query: subject == null ? null : 'subject=${Uri.encodeComponent(subject)}'));
  } catch (_) {}
}

/// Web: /contact. Registered in the auth stack and every role stack — no auth assumptions.
class ContactScreen extends HookConsumerWidget {
  const ContactScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final session = ref.watch(sessionProvider);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Contact'),
      body: AppScreen(
        keyboard: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.lg,
                children: [
                  Pill(icon: Icon(LucideIcons.circleQuestionMark, size: 14, color: c.primary), label: 'Official Support Channel'),
                  const AppText('Contact SVR Tuition', variant: TextVariant.display),
                  const AppText('Need help with admissions, tuition schedules, fee payments, attendance, or technical account access? Reach out directly to our official support team.', tone: TextTone.muted),
                  InsetBox(children: [
                    Semantics(
                      link: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => mailto(),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 44),
                          child: Row(
                            spacing: Spacing.md,
                            children: [
                              IconTile(color: c.primary, size: 40, child: Icon(LucideIcons.mail, size: 20, color: c.primary)),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    AppText('Official Support & Administration Email', variant: TextVariant.small, tone: TextTone.muted),
                                    AppText(supportEmail, variant: TextVariant.subheading, tone: TextTone.primary),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 44),
                      child: Row(
                        spacing: Spacing.md,
                        children: [
                          IconTile(color: c.primary, size: 40, child: Icon(LucideIcons.mapPin, size: 20, color: c.primary)),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText('Operational Address', variant: TextVariant.small, tone: TextTone.muted),
                                AppText('SVR Tuition Educational Centre, India', variant: TextVariant.subheading),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.only(top: Spacing.sm),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                      child: const AppText('We aim to respond to all student, parent, and tutor inquiries within 24 hours.', variant: TextVariant.small, tone: TextTone.muted),
                    ),
                  ]),
                  ButtonPair(children: [
                    AppButton(title: 'Send Email', onPressed: () => mailto(), icon: const Icon(LucideIcons.mail, size: 16, color: Palette.white)),
                    if (session == null) AppButton(title: 'Go to Sign In', variant: ButtonVariant.outline, onPressed: () => context.push('/login')),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
