import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Reached after the recovery deep link has put a session in place.
class ResetPasswordScreen extends HookConsumerWidget {
  const ResetPasswordScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final password = useState('');
    final confirm = useState('');
    final loading = useState(false);
    final error = useState<String?>(null);
    final success = useState(false);

    void toLogin() => context.go('/login?message=password_updated');

    useEffect(() {
      if (!success.value) return null;
      final t = Timer(const Duration(milliseconds: 2500), () {
        if (context.mounted) toLogin();
      });
      return t.cancel;
    }, [success.value]);

    Future<void> submit() async {
      if (loading.value) return;
      error.value = null;
      if (password.value.length < 8) {
        error.value = 'Password must be at least 8 characters long.';
        return;
      }
      if (password.value != confirm.value) {
        error.value = 'Passwords do not match. Please re-enter.';
        return;
      }
      loading.value = true;
      final r = await ref.read(authProvider.notifier).updatePassword(password.value);
      // Saved: let the phone's password manager replace the old password with this one.
      if (r.error == null) TextInput.finishAutofillContext();
      if (!context.mounted) return;
      loading.value = false;
      if (r.error != null) {
        error.value = r.error!.isNotEmpty ? r.error : 'Failed to update password. Your reset session may have expired. Please request a new link.';
        return;
      }
      success.value = true;
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Reset Password'),
      body: AppScreen(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: Spacing.sm),
                    child: Column(
                      spacing: Spacing.sm,
                      children: [
                        IconTile(
                          color: success.value ? c.success : c.primary,
                          size: 56,
                          child: success.value ? Icon(LucideIcons.shieldCheck, size: 26, color: c.success) : Icon(LucideIcons.lock, size: 26, color: c.primary),
                        ),
                        AppText(success.value ? 'Password Updated!' : 'Set New Password', variant: TextVariant.title, textAlign: TextAlign.center),
                        AppText(
                          success.value ? 'Your password has been reset successfully. Redirecting you to login...' : 'Please enter and confirm your new secure account password.',
                          variant: TextVariant.caption,
                          tone: TextTone.muted,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  if (error.value != null) AuthBanner(kind: BannerKind.error, message: error.value!),
                  if (success.value) ...[
                    Container(
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(52, 211, 153, 0.12) : Palette.emerald[50],
                        border: Border.all(color: c.success),
                        borderRadius: BorderRadius.circular(Radii.lg),
                      ),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Icon(LucideIcons.circleCheck, size: 18, color: c.success),
                          const Expanded(child: AppText('Your account security credentials are updated.', variant: TextVariant.caption, tone: TextTone.success)),
                        ],
                      ),
                    ),
                    AppButton(title: 'Sign in with new password', fullWidth: true, onPressed: toLogin),
                  ] else ...[
                    AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          AppInput(
                            label: 'New Password',
                            value: password.value,
                            onChanged: (v) => password.value = v,
                            obscure: true,
                            autofillHints: const [AutofillHints.newPassword],
                            textInputAction: TextInputAction.next,
                            hint: 'Minimum 8 characters',
                            enabled: !loading.value,
                            required: true,
                          ),
                          AppInput(
                            label: 'Confirm New Password',
                            value: confirm.value,
                            onChanged: (v) => confirm.value = v,
                            obscure: true,
                            autofillHints: const [AutofillHints.newPassword],
                            textInputAction: TextInputAction.go,
                            onSubmitted: submit,
                            enabled: !loading.value,
                            required: true,
                          ),
                        ],
                      ),
                    ),
                    AppButton(
                      title: loading.value ? 'Updating Password...' : 'Save New Password',
                      fullWidth: true,
                      loading: loading.value,
                      disabled: password.value.isEmpty || confirm.value.isEmpty,
                      onPressed: submit,
                    ),
                  ],
                  Center(child: TextLink(tone: TextTone.primary, onTap: () => context.go('/login'), child: const Text('Back to Sign in'))),
                ],
              ),
            ),
            const AuthFooter(links: false),
          ],
        ),
      ),
    );
  }
}
