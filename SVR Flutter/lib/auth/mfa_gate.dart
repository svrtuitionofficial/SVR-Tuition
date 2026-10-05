/// Two-step verification (Supabase Auth MFA, TOTP) for admins.
///
/// HOOK POINT (lead): after an admin is signed in and before the admin shell is shown — e.g. in the admin dashboard's
/// first `useEffect`, or wherever the router lands an admin — call:
///
///   if (role == UserRole.admin && !await ensureAdminMfa(context)) return; // signed out / not verified
///
/// It (1) does nothing when the session is already AAL2, (2) asks for the 6-digit code when the account has a
/// verified authenticator (session AAL1 → AAL2), (3) when the owner turned on "Require 2FA for admins"
/// (owner_settings.require_admin_mfa) and the admin has no authenticator yet, makes them set one up first.
/// App-level gate only: database RLS does not check AAL (that would lock out admins on older app builds).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/api.dart' show errorMessage;
import '../core/supabase.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'auth_provider.dart';

/// Verified TOTP factors of the signed-in user (from the session; call `listFactors` to refresh from the server).
List<Factor> verifiedTotp(User? user) => [for (final f in user?.factors ?? const <Factor>[]) if (f.factorType == FactorType.totp && f.status == FactorStatus.verified) f];

/// Owner policy: every admin must use 2FA. False until the migration runs / on any read error.
Future<bool> adminMfaRequired() async {
  try {
    final row = await supabase.from('owner_settings').select('require_admin_mfa').eq('id', 1).maybeSingle();
    return row?['require_admin_mfa'] == true;
  } catch (_) {
    return false;
  }
}

/// See the library comment. Returns true when the admin may continue.
Future<bool> ensureAdminMfa(BuildContext context) async {
  final mfa = supabase.auth.mfa;
  final aal = mfa.getAuthenticatorAssuranceLevel();
  if (aal.currentLevel == AuthenticatorAssuranceLevels.aal2) return true;
  if (aal.nextLevel == AuthenticatorAssuranceLevels.aal2) {
    if (!context.mounted) return false;
    return await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const MfaChallengeScreen())) ?? false;
  }
  if (!await adminMfaRequired()) return true;
  if (!context.mounted) return false;
  return await Navigator.of(context).push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const MfaEnrollRequiredScreen())) ?? false;
}

/// Full-screen code prompt (cannot be dismissed except by signing out). Pops true once verified.
class MfaChallengeScreen extends HookConsumerWidget {
  const MfaChallengeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: const Text('Two-step verification'), automaticallyImplyLeading: false),
        body: AppScreen(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.lg,
            children: [
              Icon(LucideIcons.shieldCheck, size: 48, color: c.primary),
              const AppText('Enter the 6-digit code from your authenticator app to open the admin app.', textAlign: TextAlign.center),
              MfaCodeForm(onVerified: () => Navigator.of(context).pop(true)),
              AppButton(
                title: 'Sign out',
                variant: ButtonVariant.ghost,
                onPressed: () async {
                  await ref.read(authProvider.notifier).signOut();
                  if (context.mounted) Navigator.of(context).pop(false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Code entry against the first verified TOTP factor (also used to step up before removing a factor).
class MfaCodeForm extends HookConsumerWidget {
  final VoidCallback onVerified;
  const MfaCodeForm({super.key, required this.onVerified});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final code = useTextEditingController();
    final busy = useState(false);
    final error = useState<String?>(null);

    Future<void> verify() async {
      final v = code.text.replaceAll(RegExp(r'\s'), '');
      if (!RegExp(r'^\d{6}$').hasMatch(v)) {
        error.value = 'Enter the 6 digits shown in the app';
        return;
      }
      busy.value = true;
      error.value = null;
      try {
        var factors = verifiedTotp(supabase.auth.currentUser);
        if (factors.isEmpty) factors = (await supabase.auth.mfa.listFactors()).totp;
        if (factors.isEmpty) throw StateError('No authenticator is set up on this account.');
        await supabase.auth.mfa.challengeAndVerify(factorId: factors.first.id, code: v);
        if (context.mounted) onVerified();
      } catch (e) {
        error.value = e is AuthException && (e.code == 'mfa_verification_failed' || e.message.toLowerCase().contains('invalid')) ? 'That code is wrong or expired. Try the current one.' : errorMessage(e);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          label: 'Authenticator code',
          controller: code,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          autofillHints: const [AutofillHints.oneTimeCode],
          error: error.value,
          onSubmitted: verify,
        ),
        AppButton(title: 'Verify', fullWidth: true, loading: busy.value, onPressed: verify),
      ],
    );
  }
}

/// Shown when the owner requires 2FA and this admin has none yet.
class MfaEnrollRequiredScreen extends HookConsumerWidget {
  const MfaEnrollRequiredScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        appBar: AppBar(title: const Text('Set up two-step verification'), automaticallyImplyLeading: false),
        body: AppScreen(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.lg,
            children: [
              const AppText('The owner requires every admin to use an authenticator app (Google Authenticator, Microsoft Authenticator, Authy…).'),
              TotpEnrollForm(onDone: () => Navigator.of(context).pop(true)),
              AppButton(
                title: 'Sign out',
                variant: ButtonVariant.ghost,
                onPressed: () async {
                  await ref.read(authProvider.notifier).signOut();
                  if (context.mounted) Navigator.of(context).pop(false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Enrolment: creates a TOTP factor, shows its QR + secret, verifies the first code. Leftover unverified factors from
/// an abandoned attempt are removed first (Supabase refuses a second factor with the same name).
class TotpEnrollForm extends HookConsumerWidget {
  final VoidCallback onDone;
  const TotpEnrollForm({super.key, required this.onDone});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final enrolment = useState<AuthMFAEnrollResponse?>(null);
    final error = useState<Object?>(null);
    final code = useTextEditingController();
    final busy = useState(false);
    final codeError = useState<String?>(null);

    Future<void> start() async {
      error.value = null;
      enrolment.value = null;
      try {
        final mfa = supabase.auth.mfa;
        for (final f in (await mfa.listFactors()).all) {
          if (f.status != FactorStatus.verified) await mfa.unenroll(f.id);
        }
        final res = await mfa.enroll(factorType: FactorType.totp, issuer: 'SVR Tuition', friendlyName: 'Authenticator ${DateTime.now().millisecondsSinceEpoch ~/ 1000}');
        if (context.mounted) enrolment.value = res;
      } catch (e) {
        if (context.mounted) error.value = e;
      }
    }

    useEffect(() {
      start();
      return null;
    }, const []);

    Future<void> verify() async {
      final e = enrolment.value;
      final v = code.text.replaceAll(RegExp(r'\s'), '');
      if (e == null) return;
      if (!RegExp(r'^\d{6}$').hasMatch(v)) {
        codeError.value = 'Enter the 6 digits shown in the app';
        return;
      }
      busy.value = true;
      codeError.value = null;
      try {
        await supabase.auth.mfa.challengeAndVerify(factorId: e.id, code: v);
        toast.success('Two-step verification is on', 'You will be asked for a code when you sign in.');
        if (context.mounted) onDone();
      } catch (err) {
        codeError.value = err is AuthException ? 'That code did not match. Check the phone\'s time and try the current code.' : errorMessage(err);
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    if (error.value != null) return ErrorState(error: error.value, onRetry: start, title: 'Could not start the setup');
    final e = enrolment.value;
    if (e == null) return const SizedBox(height: 220, child: LoadingState(label: 'Preparing your code…'));
    final totp = e.totp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        const AppText('1. In your authenticator app, add an account and scan this code.', variant: TextVariant.label),
        if (totp != null)
          Center(
            child: Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(Radii.lg)),
              child: QrImageView(data: totp.uri, size: 200, backgroundColor: Colors.white, semanticsLabel: 'Authenticator setup QR code'),
            ),
          ),
        if (totp != null) ...[
          const AppText('Can\'t scan? Enter this key instead:', variant: TextVariant.caption, tone: TextTone.muted),
          Row(spacing: Spacing.sm, children: [
            Expanded(child: SelectableText(totp.secret, style: TextStyle(fontFamily: 'monospace', fontSize: 15, letterSpacing: 1.2, color: c.foreground))),
            AppIconButton(
              icon: const Icon(LucideIcons.copy, size: 18),
              accessibilityLabel: 'Copy key',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: totp.secret));
                toast.info('Key copied');
              },
            ),
          ]),
        ],
        const AppText('2. Enter the 6-digit code the app shows.', variant: TextVariant.label),
        AppInput(
          controller: code,
          placeholder: '123456',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          autofillHints: const [AutofillHints.oneTimeCode],
          error: codeError.value,
          onSubmitted: verify,
        ),
        AppButton(title: 'Turn on two-step verification', fullWidth: true, loading: busy.value, onPressed: verify),
        const AppText('Turning it on signs you out on your other devices.', variant: TextVariant.caption, tone: TextTone.muted),
      ],
    );
  }
}
