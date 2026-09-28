import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

class ForgotPasswordScreen extends HookConsumerWidget {
  const ForgotPasswordScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final email = useState('');
    final loading = useState(false);
    final error = useState<String?>(null);
    final submitted = useState(false);
    final cooldown = useState(0);

    useEffect(() {
      if (cooldown.value <= 0) return null;
      final t = Timer(const Duration(seconds: 1), () => cooldown.value -= 1);
      return t.cancel;
    }, [cooldown.value]);

    Future<void> submit() async {
      if (loading.value) return;
      final value = email.value.trim();
      if (value.isEmpty) {
        error.value = 'Please enter your email address.';
        return;
      }
      if (!_emailRe.hasMatch(value)) {
        error.value = 'Please enter a valid email address (e.g. name@example.com).';
        return;
      }
      loading.value = true;
      error.value = null;
      final r = await ref.read(authProvider.notifier).forgotPassword(value);
      if (!context.mounted) return;
      loading.value = false;
      final msg = (r.error ?? '').toLowerCase();
      if (msg.contains('rate') || msg.contains('too many')) {
        error.value = 'Too many password reset attempts. Please wait a few minutes before trying again.';
        return;
      }
      if (msg.contains('internet connection') || msg.contains('unavailable')) {
        error.value = r.error;
        return;
      }
      // Every other outcome (including user-not-found) is treated as success — anti-enumeration, as on the web.
      submitted.value = true;
      cooldown.value = 60;
    }

    void reset() {
      submitted.value = false;
      email.value = '';
      error.value = null;
      cooldown.value = 0;
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Forgot Password'),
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
                        IconTile(color: c.primary, size: 56, child: Icon(submitted.value ? LucideIcons.mail : LucideIcons.keyRound, size: 26, color: c.primary)),
                        AppText(submitted.value ? 'Check your email' : 'Forgot your password?', variant: TextVariant.title, textAlign: TextAlign.center),
                        AppText(
                          submitted.value
                              ? 'If an account exists for ${email.value.trim()}, you will receive a password reset link shortly.'
                              : 'Enter your registered email address and we will send you a secure link to reset your password.',
                          variant: TextVariant.caption,
                          tone: TextTone.muted,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  if (error.value != null) AuthBanner(kind: BannerKind.error, message: error.value!),
                  if (submitted.value) ...[
                    Container(
                      padding: const EdgeInsets.all(Spacing.md),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(52, 211, 153, 0.12) : Palette.emerald[50],
                        border: Border.all(color: c.success),
                        borderRadius: BorderRadius.circular(Radii.lg),
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          AppText('Password reset instructions dispatched', variant: TextVariant.label, tone: TextTone.success),
                          AppText('Please check your email inbox and spam/junk folder. Click the secure link in the email to set a new password. The link will expire in 1 hour.', variant: TextVariant.caption, tone: TextTone.success),
                        ],
                      ),
                    ),
                    AppButton(
                      title: cooldown.value > 0 ? 'Resend email in ${cooldown.value}s' : 'Resend reset link',
                      variant: ButtonVariant.outline,
                      fullWidth: true,
                      disabled: cooldown.value > 0,
                      loading: loading.value,
                      onPressed: submit,
                      icon: Icon(LucideIcons.refreshCw, size: 16, color: c.foreground),
                    ),
                    AppButton(title: 'Try a different email address', variant: ButtonVariant.ghost, fullWidth: true, onPressed: reset),
                  ] else ...[
                    AppInput(
                      label: 'Email address',
                      value: email.value,
                      onChanged: (v) => email.value = v,
                      placeholder: 'student@example.com',
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      textInputAction: TextInputAction.send,
                      onSubmitted: submit,
                      enabled: !loading.value,
                      left: Icon(LucideIcons.mail, size: 18, color: c.mutedForeground),
                      error: error.value,
                      required: true,
                    ),
                    AppButton(
                      title: loading.value ? 'Sending link...' : 'Send Reset Link',
                      fullWidth: true,
                      loading: loading.value,
                      disabled: email.value.trim().isEmpty,
                      onPressed: submit,
                      icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
                    ),
                  ],
                  // RN `navigate('Login')` returns to the Login already beneath; a deep-linked open has none, so go there.
                  Center(child: TextLink(tone: TextTone.primary, onTap: () => context.canPop() ? context.pop() : context.go('/login'), child: const Text('Back to Sign in'))),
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
