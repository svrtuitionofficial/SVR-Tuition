import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/auth_bits.dart';
import '../../components/auth/google_button.dart';
import '../../components/brand/logo.dart';
import '../../lib/saved_accounts.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// Web: src/app/login/page.tsx error-code banner mapping.
String _errorMessage(String code) => switch (code) {
      'account_disabled' => 'Your account is disabled. Please contact support.',
      'profile_unavailable' => 'Unable to load your profile right now. Please try again in a moment.',
      'configuration' => 'Authentication is not configured correctly. Please contact support.',
      _ => 'Unable to sign in right now. Please try again.', // session_expired, authentication_failed, ...
    };

// `message` codes pushed by other screens (web never rendered them; surfaced here).
String _infoMessage(String m) {
  if (m == 'password_updated') return 'Your password has been updated. Please sign in with your new password.';
  if (m == 'account_deleted') return 'Your account and personal records have been permanently deleted.';
  return m;
}

class LoginScreen extends HookConsumerWidget {
  /// Web-style `?redirect=` (kept for parity; the router decides the post-login destination).
  final String? redirect;
  final String? error;
  final String? message;
  const LoginScreen({super.key, this.redirect, this.error, this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final emailCtl = useTextEditingController();
    final email = useState('');
    final password = useState('');
    final loading = useState(false);
    final err = useState<String?>(null);
    final info = useState<String?>(null);
    final savedAccounts = useState<List<SavedAccountHint>>(const []);

    useEffect(() {
      var alive = true;
      loadSavedAccounts().then((list) {
        if (alive) savedAccounts.value = list;
      });
      return () => alive = false;
    }, const []);

    useEffect(() {
      if (error != null) err.value = _errorMessage(error!);
      if (message != null) info.value = _infoMessage(message!);
      return null;
    }, [error, message]);

    Future<void> submit() async {
      loading.value = true;
      err.value = null;
      info.value = null;
      final r = await ref.read(authProvider.notifier).login(email.value, password.value);
      if (r.error == null) {
        await rememberSavedAccount(email.value);
      }
      if (!context.mounted) return;
      if (r.error != null) err.value = r.error;
      loading.value = false;
      // On success AuthProvider updates the session and the router redirects to the role stack.
    }

    void pickSaved(SavedAccountHint hint) {
      email.value = hint.email;
      emailCtl.text = hint.email;
      err.value = null;
    }

    Future<void> removeSaved(SavedAccountHint hint) async {
      savedAccounts.value = await forgetSavedAccount(hint.email);
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Sign In'),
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
                  const Padding(
                    padding: EdgeInsets.only(bottom: Spacing.sm),
                    child: Column(
                      spacing: Spacing.sm,
                      children: [
                        Logo(size: LogoSize.lg, showText: false),
                        AppText('Welcome back!', variant: TextVariant.title, textAlign: TextAlign.center),
                        AppText('Sign in to continue your learning journey', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                  if (err.value != null) AuthBanner(kind: BannerKind.error, message: err.value!),
                  if (info.value != null) AuthBanner(kind: BannerKind.success, message: info.value!),
                  if (savedAccounts.value.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.xs,
                      children: [
                        const AppText('Recent accounts on this device', variant: TextVariant.small, tone: TextTone.muted),
                        Wrap(
                          spacing: Spacing.xs,
                          runSpacing: Spacing.xs,
                          children: [
                            for (final hint in savedAccounts.value)
                              InputChip(
                                label: Text(hint.email, overflow: TextOverflow.ellipsis),
                                onPressed: loading.value ? null : () => pickSaved(hint),
                                onDeleted: loading.value ? null : () => removeSaved(hint),
                                deleteButtonTooltipMessage: 'Remove saved email',
                              ),
                          ],
                        ),
                      ],
                    ),
                  AppInput(
                    label: 'Email address',
                    controller: emailCtl,
                    onChanged: (v) => email.value = v,
                    placeholder: 'you@example.com',
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    textInputAction: TextInputAction.next,
                    enabled: !loading.value,
                    required: true,
                  ),
                  AppInput(
                    label: 'Password',
                    value: password.value,
                    onChanged: (v) => password.value = v,
                    placeholder: '••••••••',
                    obscure: true,
                    autofillHints: const [AutofillHints.password],
                    textInputAction: TextInputAction.go,
                    onSubmitted: submit,
                    enabled: !loading.value,
                    required: true,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextLink(tone: TextTone.primary, onTap: () => context.push('/forgot-password'), child: const Text('Forgot password?')),
                  ),
                  AppButton(
                    title: loading.value ? 'Signing in...' : 'Sign in',
                    fullWidth: true,
                    loading: loading.value,
                    onPressed: submit,
                    rightIcon: const Icon(LucideIcons.arrowRight, size: 18, color: Palette.white),
                  ),
                  const OrDivider(),
                  GoogleButton(label: 'Sign in with Google', disabled: loading.value),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      const AppText('New to SVR Tuition?', variant: TextVariant.caption, tone: TextTone.muted),
                      TextLink(tone: TextTone.primary, onTap: () => context.push('/signup'), child: const Text('Create an account')),
                    ],
                  ),
                ],
              ),
            ),
            const AuthFooter(),
          ],
        ),
      ),
    );
  }
}
