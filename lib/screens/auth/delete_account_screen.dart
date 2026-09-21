import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../components/auth/delete_account_dialog.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'contact_screen.dart';

/// Web: /delete-account (public page; the destructive action requires a session).
class DeleteAccountScreen extends HookConsumerWidget {
  const DeleteAccountScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final auth = ref.watch(authProvider);
    final session = auth.session;
    final deletedEmail = useState<String?>(null);
    final email = session?.user.email ?? '';
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;

    Widget check() => Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.circleCheck, size: 14, color: emerald));
    Widget labelled(String label, String rest) => Text.rich(
          TextSpan(children: [
            TextSpan(text: label, style: textStyleFor(TextVariant.label, c, TextTone.muted)),
            TextSpan(text: ' $rest', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
          ]),
        );
    Widget titleRow(Widget icon, String title) => Row(spacing: 6, children: [icon, AppText(title, variant: TextVariant.label)]);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Delete Account'),
      body: AppScreen(
        keyboard: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            AppCard(
              borderColor: c.destructive.withValues(alpha: 0.33),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Pill(icon: Icon(LucideIcons.userX, size: 14, color: c.destructive), label: 'Google Play Account Deletion Portal', color: c.destructive),
                  const AppText('Request Account & Data Deletion', variant: TextVariant.display),
                  const AppText('In accordance with Google Play Store policies and global data privacy standards (DPDPA 2023 & GDPR), you can request permanent deletion of your SVR Tuition account and all associated personal records.', tone: TextTone.muted),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  titleRow(Icon(LucideIcons.trash2, size: 16, color: c.destructive), 'What will be permanently deleted:'),
                  Bullet(icon: check(), child: 'Profile info (name, email, phone numbers, standard, DOB, address).'),
                  Bullet(icon: check(), child: 'Uploaded homework answers, test paper submissions, and avatars.'),
                  Bullet(icon: check(), child: 'In-app chat messages, announcements, and push notification tokens.'),
                  Bullet(icon: check(), child: 'Authentication login credentials and OAuth linkage.'),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  titleRow(Icon(LucideIcons.triangleAlert, size: 16, color: amber), 'What is retained & Timeline:'),
                  Bullet(icon: Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.clock, size: 14, color: amber)), child: labelled('Timeline:', 'Account access and personal records are permanently erased upon confirmation.')),
                  Bullet(icon: Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.fileText, size: 14, color: amber)), child: labelled('Legal Compliance:', 'Payment receipts and tax records may be retained for statutory audit compliance.')),
                  Bullet(icon: Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.shieldAlert, size: 14, color: c.destructive)), child: labelled('Irreversible:', 'Once deleted, your account and academic progress cannot be restored.')),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  if (auth.initializing)
                    const LoadingState(label: 'Verifying authentication status...')
                  else if (deletedEmail.value != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
                      child: Column(
                        spacing: Spacing.md,
                        children: [
                          IconTile(color: emerald, size: 56, round: true, child: Icon(LucideIcons.circleCheck, size: 30, color: emerald)),
                          const AppText('Account Deleted Successfully', variant: TextVariant.title, textAlign: TextAlign.center),
                          Text.rich(
                            TextSpan(children: [
                              TextSpan(text: 'Your account and all associated personal data for ', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
                              TextSpan(text: deletedEmail.value, style: textStyleFor(TextVariant.label, c)),
                              TextSpan(text: ' have been permanently deleted from our records.', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
                            ]),
                            textAlign: TextAlign.center,
                          ),
                          AppButton(title: 'Return to Home', variant: ButtonVariant.outline, onPressed: () => context.go('/')),
                        ],
                      ),
                    )
                  else if (session == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          Center(child: IconTile(color: amber, size: 48, round: true, child: Icon(LucideIcons.shieldAlert, size: 24, color: amber))),
                          const AppText('Identity Verification Required', variant: TextVariant.heading, textAlign: TextAlign.center),
                          const AppText('To protect our students, parents, and tutors from unauthorized account deletion, you must be signed in to verify ownership before submitting a deletion request.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                          AppButton(title: 'Sign In to Continue', fullWidth: true, onPressed: () => context.push('/login?redirect=${Uri.encodeComponent('/delete-account')}'), icon: const Icon(LucideIcons.logIn, size: 16, color: Palette.white)),
                          AppButton(title: 'Contact Privacy Team', variant: ButtonVariant.outline, fullWidth: true, onPressed: () => mailto()),
                        ],
                      ),
                    )
                  else ...[
                    Row(spacing: 6, children: [Icon(LucideIcons.trash2, size: 20, color: c.destructive), const AppText('Confirm Account Deletion', variant: TextVariant.heading)]),
                    Text.rich(TextSpan(children: [
                      TextSpan(text: 'You are currently signed in as ', style: textStyleFor(TextVariant.small, c, TextTone.muted)),
                      TextSpan(text: email, style: textStyleFor(TextVariant.small, c)),
                      TextSpan(text: '. Deleting your account will immediately revoke access and erase your student/parent/tutor profile.', style: textStyleFor(TextVariant.small, c, TextTone.muted)),
                    ])),
                    AppInput(label: 'Authenticated Account Email', value: email, enabled: false, keyboardType: TextInputType.emailAddress),
                    AppButton(
                      title: 'Permanently Delete My Account',
                      variant: ButtonVariant.destructive,
                      fullWidth: true,
                      onPressed: () => showDeleteAccountDialog(context, ref, onDeleted: () => deletedEmail.value = email),
                    ),
                  ],
                ],
              ),
            ),
            Column(
              spacing: Spacing.sm,
              children: [
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Icon(LucideIcons.circleQuestionMark, size: 14, color: c.mutedForeground),
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: 'Questions regarding data privacy? Contact our Data Protection Officer at ', style: textStyleFor(TextVariant.small, c, TextTone.muted)),
                        linkSpan(supportEmail, () => mailto(), c, variant: TextVariant.small),
                      ]),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
                AppText('© ${DateTime.now().year} SVR Tuition. All rights reserved.', variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
