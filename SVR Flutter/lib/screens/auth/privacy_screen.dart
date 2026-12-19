import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../core/env.dart';
import '../../hooks/use_layout.dart';
import '../../lib/files.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'contact_screen.dart';

const _lastUpdated = 'December 12, 2026';

/// Web: /privacy (static). Registered in the auth stack and every role stack.
class PrivacyScreen extends HookConsumerWidget {
  const PrivacyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final blue = isDark ? Palette.blue[400]! : Palette.blue[600]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    // DeleteAccount only exists in the auth stack; from a role stack fall back to the web portal.
    void openDeletePortal() {
      if (ref.read(sessionProvider) == null) {
        context.push('/delete-account');
      } else {
        openExternal('${Env.apiUrl}/delete-account', context: context);
      }
    }

    Widget caption(String s) => AppText(s, variant: TextVariant.caption, tone: TextTone.muted);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Privacy Policy'),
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
                  Pill(icon: Icon(LucideIcons.shieldCheck, size: 14, color: c.primary), label: 'Privacy information'),
                  const AppText('Privacy Policy', variant: TextVariant.display),
                  const AppText('SVR Tuition ("we", "our", or "us") is committed to protecting the privacy, confidentiality, and security of students, parents, tutors, and administrators utilizing our educational platform.', tone: TextTone.muted),
                  const AppDivider(margin: EdgeInsets.zero),
                  Meta(icon: Icon(LucideIcons.calendar, size: 14, color: c.mutedForeground), text: 'Last Updated: $_lastUpdated'),
                  Meta(icon: Icon(LucideIcons.building2, size: 14, color: c.mutedForeground), text: 'Entity: SVR Tuition'),
                  Meta(icon: Icon(LucideIcons.circleCheck, size: 14, color: emerald), text: 'For students, guardians and staff'),
                ],
              ),
            ),
            Summary(icon: Icon(LucideIcons.lock, size: 20, color: blue), color: blue, title: 'Data protection', body: 'The Android app uses HTTPS and keeps local copies of records for offline access.'),
            Summary(icon: Icon(LucideIcons.userCheck, size: 20, color: emerald), color: emerald, title: 'Zero Data Selling', body: 'We never sell student, tutor, or parent personal information or engage in targeted behavioral advertising.'),
            Summary(icon: Icon(LucideIcons.trash2, size: 20, color: amber), color: amber, title: 'Complete Data Control', body: 'Users can request account deletion, data correction, or export of their educational records at any time.'),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.xxl,
                children: [
                  NumberedSection(n: 1, title: 'Introduction & Scope', children: [
                    caption('This Privacy Policy applies to the SVR Tuition web platform, Progressive Web Application (PWA), and native Flutter Android app. It describes our policies on the collection, storage, use, processing, and disclosure of your personal data when accessing our educational management services.'),
                  ]),
                  NumberedSection(n: 2, title: 'Data Controller Information', children: [
                    caption('The data controller responsible for the processing of your personal data is:'),
                    InsetBox(gap: 4, children: [
                      const AppText('SVR Tuition Administration', variant: TextVariant.label),
                      Text.rich(TextSpan(children: [TextSpan(text: 'Email: ', style: textStyleFor(TextVariant.caption, c, TextTone.muted)), linkSpan(supportEmail, () => mailto(), c)])),
                      caption('Operational Address: SVR Tuition Educational Centre, India'),
                      Text.rich(TextSpan(children: [TextSpan(text: 'Grievance & Data Inquiries: ', style: textStyleFor(TextVariant.caption, c, TextTone.muted)), linkSpan(supportEmail, () => mailto(), c)])),
                    ]),
                  ]),
                  NumberedSection(n: 3, title: 'Information We Collect', children: [
                    caption('We collect information solely to provide academic tracking, tuition administration, and communication. Categories of data collected include:'),
                    SubCard(icon: Icon(LucideIcons.users, size: 16, color: c.primary), title: 'A. Account & Profile Information', body: 'Full name, email address, phone number, account role (Student, Parent, Tutor, Admin), assigned tuition batch, academic grade/standard, and optional profile pictures.'),
                    SubCard(icon: Icon(LucideIcons.fileText, size: 16, color: c.primary), title: 'B. Academic & Performance Records', body: 'Daily attendance logs, homework assignment submissions, scanned test paper answer files, voice notes sent in Chat or Doubt Desk, marks and grading assessments, tutor evaluations, and academic feedback.'),
                    SubCard(icon: Icon(LucideIcons.database, size: 16, color: c.primary), title: 'C. Financial & Fee Management Records', body: 'Tuition fee payment statuses, UPI transaction reference IDs, payment month/year, generated electronic receipts, and transaction timestamps. We do not collect or store raw debit/credit card numbers or banking passwords.'),
                    SubCard(icon: Icon(LucideIcons.bell, size: 16, color: c.primary), title: 'D. Technical, Device & Push Notification Data', body: 'Device and OS details, notification tokens, diagnostic reports and offline activity.'),
                  ]),
                  const NumberedSection(n: 4, title: 'How We Use Your Information', children: [
                    Bullet(child: 'To manage student enrollment, batch scheduling, and classroom operations.'),
                    Bullet(child: 'To record attendance, publish tests, evaluate homework, and compute performance analytics.'),
                    Bullet(child: 'To allow tutors to provide feedback and facilitate academic messaging between tutors and students.'),
                    Bullet(child: "To provide parents with direct visibility into their child's academic progress and fee payment records."),
                    Bullet(child: 'To deliver real-time push notifications regarding assignments, test announcements, and payment reminders.'),
                    Bullet(child: 'To enable offline access through device storage and background synchronization.'),
                  ]),
                  NumberedSection(n: 5, title: 'Children & Student Data Protection', children: [
                    InsetBox(borderColor: c.primary.withValues(alpha: 0.33), color: c.primary.withValues(alpha: 0.05), children: [
                      const AppText('Commitment to Young Learners & Google Play Families Policy:', variant: TextVariant.label),
                      caption('SVR Tuition is designed for educational coaching. When student accounts belong to minors (under 18), they are enrolled with parent or institutional guardian consent.'),
                      caption('We do not serve third-party ads, behavioral tracking pixels, or commercial promotions to students. Student data is restricted to authorized faculty and linked guardians.'),
                    ]),
                  ]),
                  NumberedSection(n: 6, title: 'Third-Party Sub-Processors', children: [
                    caption('Services used depend on which features you use.'),
                    const SubCard(title: 'Supabase Inc.', body: 'PostgreSQL database, Row-Level Security, and cloud storage.'),
                    const SubCard(title: 'Vercel Inc.', body: 'Application hosting, CDN edge delivery, and TLS encryption.'),
                    const SubCard(title: 'Firebase and Expo', body: 'Device tokens and notification delivery.'),
                    const SubCard(title: 'Google Drive and Sheets', body: 'Uploaded files and record exports where enabled.'),
                    const SubCard(title: 'AI assistance', body: 'Questions, prompts and submitted answer images may be sent through our server to Google Gemini for feedback or grading.'),
                    const SubCard(title: 'Diagnostics', body: 'Error reports go to our system health service and, when enabled, Sentry with an account identifier.'),
                    const SubCard(title: 'Google Identity Services', body: 'Secure OAuth 2.0 single sign-on authentication.'),
                    const SubCard(title: 'Web Push (VAPID)', body: 'Push notification delivery to supported browsers and mobile devices.'),
                  ]),
                  NumberedSection(n: 7, title: 'Data Retention & Account Deletion Policy', children: [
                    caption("We retain educational records for the duration of a student's enrollment and for up to 3 years following course completion for academic transcript and tax/receipt auditing compliance."),
                    InsetBox(children: [
                      Row(spacing: 6, children: [Icon(LucideIcons.trash2, size: 16, color: c.destructive), const AppText('How to Request Account & Data Deletion:', variant: TextVariant.label)]),
                      const AppText('Users may request complete deletion of their account and associated personal data at any time either via our dedicated online portal or by emailing our privacy team.', variant: TextVariant.small, tone: TextTone.muted),
                      _OutlineButton(title: 'Account Deletion Request Portal', onPressed: openDeletePortal, icon: Icon(LucideIcons.trash2, size: 14, color: c.destructive), borderColor: c.destructive.withValues(alpha: 0.4)),
                      _OutlineButton(title: supportEmail, onPressed: () => mailto('Account and Data Deletion Request'), icon: Icon(LucideIcons.mail, size: 14, color: c.mutedForeground)),
                      const AppText('Payment and tax records may be retained for statutory obligations. Contact us for deletion status.', variant: TextVariant.small, tone: TextTone.muted),
                    ]),
                  ]),
                  NumberedSection(n: 8, title: 'User Rights (DPDPA 2023 & GDPR)', children: [
                    caption('Under applicable data protection laws, you possess the right to:'),
                    for (final r in const ['Access your personal and academic records', 'Request rectification of incorrect details', 'Request permanent data erasure', 'Withdraw push notification consent anytime'])
                      Container(
                        padding: const EdgeInsets.all(Spacing.sm),
                        decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.md)),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            Icon(LucideIcons.circleCheck, size: 14, color: c.primary),
                            Expanded(child: AppText(r, variant: TextVariant.small, tone: TextTone.muted)),
                          ],
                        ),
                      ),
                  ]),
                  const AppDivider(margin: EdgeInsets.zero),
                  NumberedSection(n: Icon(LucideIcons.mail, size: 20, color: c.primary), title: 'Contact Us', children: [
                    caption('If you have any questions, concerns, or requests regarding this Privacy Policy or our data handling practices, please reach out to us:'),
                    ButtonPair(children: [
                      AppButton(title: 'Contact Privacy Team', size: ButtonSize.sm, onPressed: () => mailto(), icon: const Icon(LucideIcons.mail, size: 14, color: Palette.white)),
                      AppButton(title: 'Terms of Service', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: () => pushPublic(context, 'terms'), icon: Icon(LucideIcons.fileText, size: 14, color: c.mutedForeground)),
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

/// Outline button with a custom border colour (RN `style={{ borderColor }}` on an outline Button).
class _OutlineButton extends ConsumerWidget {
  final String title;
  final VoidCallback onPressed;
  final Widget icon;
  final Color? borderColor;
  const _OutlineButton({required this.title, required this.onPressed, required this.icon, this.borderColor});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final button = AppButton(title: title, variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: onPressed, icon: icon, fullWidth: true);
    if (borderColor == null) return button;
    return Container(
      decoration: BoxDecoration(border: Border.all(color: borderColor!), borderRadius: BorderRadius.circular(Radii.lg)),
      child: button,
    );
  }
}

/// Two buttons side by side; stacked on 320 dp phones / large text where the labels would clip.
class ButtonPair extends StatelessWidget {
  final List<Widget> children;
  const ButtonPair({super.key, required this.children});

  @override
  Widget build(BuildContext context) => layoutOf(context).isSmall || MediaQuery.textScalerOf(context).scale(1) >= 1.3
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: children)
      : Row(spacing: Spacing.md, children: [for (final b in children) Expanded(child: b)]);
}

class Meta extends StatelessWidget {
  final Widget icon;
  final String text;
  const Meta({super.key, required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(spacing: 6, children: [icon, Expanded(child: AppText(text, variant: TextVariant.small, tone: TextTone.muted))]);
}

class Summary extends StatelessWidget {
  final Widget icon;
  final Color color;
  final String title;
  final String body;
  const Summary({super.key, required this.icon, required this.color, required this.title, required this.body});

  @override
  Widget build(BuildContext context) => AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.sm,
          children: [
            IconTile(color: color, size: 36, child: icon),
            AppText(title, variant: TextVariant.label),
            AppText(body, variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
      );
}

class SubCard extends ConsumerWidget {
  final Widget? icon;
  final String title;
  final String body;
  const SubCard({super.key, this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Row(spacing: 6, children: [?icon, Expanded(child: AppText(title, variant: TextVariant.label))]),
          AppText(body, variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}
