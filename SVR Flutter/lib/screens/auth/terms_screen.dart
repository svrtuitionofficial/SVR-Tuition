import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../components/auth/auth_bits.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'contact_screen.dart';
import 'privacy_screen.dart';

const _lastUpdated = 'August 10, 2026';

/// Web: /terms (static). Registered in the auth stack and every role stack.
class TermsScreen extends HookConsumerWidget {
  const TermsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final blue = isDark ? Palette.blue[400]! : Palette.blue[600]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    Widget caption(String s) => AppText(s, variant: TextVariant.caption, tone: TextTone.muted);
    Widget role(String label, String rest) => Text.rich(TextSpan(children: [
          TextSpan(text: label, style: textStyleFor(TextVariant.label, c)),
          TextSpan(text: ' $rest', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
        ]));

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Terms of Service'),
      body: AppScreen(
        keyboard: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Pill(icon: Icon(LucideIcons.fileText, size: 14, color: c.primary), label: 'User Agreement'),
                  const AppText('Terms of Service', variant: TextVariant.display),
                  const AppText("These Terms of Service govern your access to and use of SVR Tuition's web platform, Progressive Web Application (PWA), and mobile services.", tone: TextTone.muted),
                  const AppDivider(margin: EdgeInsets.zero),
                  Meta(icon: Icon(LucideIcons.calendar, size: 14, color: c.mutedForeground), text: 'Last Updated: $_lastUpdated'),
                  Meta(icon: Icon(LucideIcons.building2, size: 14, color: c.mutedForeground), text: 'SVR Tuition Educational Services'),
                  Meta(icon: Icon(LucideIcons.circleCheck, size: 14, color: emerald), text: 'Applies to Students, Tutors & Parents'),
                ],
              ),
            ),
            Summary(icon: Icon(LucideIcons.userCheck, size: 20, color: blue), color: blue, title: 'Academic Integrity', body: 'Users agree to maintain educational honesty in homework submissions, quiz completions, and test papers.'),
            Summary(icon: Icon(LucideIcons.creditCard, size: 20, color: emerald), color: emerald, title: 'Transparent Billing', body: 'Clear fee structures with instant electronic receipt generation and traceable UPI transaction logs.'),
            Summary(icon: Icon(LucideIcons.shield, size: 20, color: amber), color: amber, title: 'Account Security', body: 'Users are responsible for safeguarding login credentials and reporting unauthorized account activity.'),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.xxl,
                children: [
                  NumberedSection(n: 1, title: 'Acceptance of Terms', children: [
                    caption('By accessing, browsing, registering for, or using the SVR Tuition portal, you acknowledge that you have read, understood, and agree to be bound by these Terms of Service and our Privacy Policy. If you do not agree to these terms, please discontinue using the platform.'),
                  ]),
                  NumberedSection(n: 2, title: 'User Roles & Responsibilities', children: [
                    role('Students:', 'Must submit original work, attend scheduled batches punctually, and treat tutors and fellow students with respect in chat channels.'),
                    role('Tutors:', 'Responsible for accurate attendance marking, timely grading, maintaining student confidentiality, and professional academic guidance.'),
                    role('Parents & Guardians:', 'Authorized to monitor child progress, view fee schedules, and communicate with administration regarding student welfare.'),
                  ]),
                  NumberedSection(n: 3, title: 'Fee Payments & Electronic Receipts', children: [
                    caption('Tuition fees are billed periodically per assigned batch/course. Payments made via UPI or authorized gateways generate official electronic receipts with unique receipt identifiers for audit and record verification. Disputes regarding fee calculations should be raised with administration within 14 business days.'),
                  ]),
                  NumberedSection(n: 4, title: 'Prohibited Activities', children: [
                    InsetBox(borderColor: c.destructive.withValues(alpha: 0.33), color: c.destructive.withValues(alpha: 0.05), children: [
                      Row(spacing: 6, children: [Icon(LucideIcons.triangleAlert, size: 16, color: c.destructive), const AppText('The following actions are strictly prohibited:', variant: TextVariant.label)]),
                      const Bullet(child: 'Sharing account credentials or attempting unauthorized access to other accounts or batches.'),
                      const Bullet(child: 'Uploading malicious files, spam, or abusive messages via the chat system.'),
                      const Bullet(child: 'Scraping, copying, or distributing proprietary tuition question papers and study materials.'),
                      const Bullet(child: 'Attempting to bypass platform security measures or row-level access controls.'),
                    ]),
                  ]),
                  NumberedSection(n: 5, title: 'Limitation of Liability & Termination', children: [
                    caption('SVR Tuition strives for 99.9% platform availability but is not liable for intermittent internet disruptions or third-party service outages. We reserve the right to suspend or terminate accounts that violate our code of conduct or terms of service.'),
                  ]),
                  const AppDivider(margin: EdgeInsets.zero),
                  NumberedSection(n: Icon(LucideIcons.mail, size: 20, color: c.primary), title: 'Contact & Inquiries', children: [
                    caption('For questions regarding these Terms of Service or administrative policies, contact us:'),
                    ButtonPair(children: [
                      AppButton(title: 'Contact Administration', size: ButtonSize.sm, onPressed: () => mailto(), icon: const Icon(LucideIcons.mail, size: 14, color: Palette.white)),
                      AppButton(title: 'Privacy Policy', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => pushPublic(context, 'privacy'), icon: Icon(LucideIcons.shield, size: 14, color: c.mutedForeground)),
                    ]),
                  ]),
                ],
              ),
            ),
            AppText('© ${DateTime.now().year} SVR Tuition. All rights reserved.', variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
