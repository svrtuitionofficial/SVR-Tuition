import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/auth/auth_bits.dart';
import '../../components/auth/google_button.dart';
import '../../components/auth/student_details_fields.dart';
import '../../components/brand/logo.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

// Port of web src/lib/sanitize.ts validatePasswordStrength (messages verbatim).
const _commonPasswords = ['password', '12345678', 'qwerty123', 'admin123', 'letmein', 'welcome', 'monkey123', 'dragon123'];

class _Rule {
  final String label;
  final bool Function(String p) test;
  final String error;
  const _Rule(this.label, this.test, this.error);
}

// Compiled once: the rules run twice per keystroke (strength meter + checklist).
final _upper = RegExp(r'[A-Z]');
final _lower = RegExp(r'[a-z]');
final _digit = RegExp(r'[0-9]');
final _special = RegExp(r'[^A-Za-z0-9]');

final _rules = <_Rule>[
  _Rule('8+ characters', (p) => p.length >= 8, 'Password must be at least 8 characters'),
  _Rule('Uppercase', _upper.hasMatch, 'Password must contain an uppercase letter'),
  _Rule('Lowercase', _lower.hasMatch, 'Password must contain a lowercase letter'),
  _Rule('Number', _digit.hasMatch, 'Password must contain a number'),
  _Rule('Special char', _special.hasMatch, 'Password must contain a special character'),
];

enum PasswordStrength { weak, medium, strong }

class PasswordCheck {
  final bool valid;
  final List<String> errors;
  final PasswordStrength strength;
  const PasswordCheck(this.valid, this.errors, this.strength);
}

PasswordCheck validatePasswordStrength(String p) {
  final errors = _rules.where((r) => !r.test(p)).map((r) => r.error).toList();
  if (_commonPasswords.contains(p.toLowerCase())) errors.add('Password is too common');
  final strength = errors.isEmpty
      ? (p.length >= 12 ? PasswordStrength.strong : PasswordStrength.medium)
      : errors.length <= 2
          ? PasswordStrength.medium
          : PasswordStrength.weak;
  return PasswordCheck(errors.isEmpty, errors, strength);
}

class SignupScreen extends HookConsumerWidget {
  const SignupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final details = useState<StudentDetails>(StudentDetails.empty);
    final email = useState('');
    final password = useState('');
    final loading = useState(false);
    final error = useState<String?>(null);
    final pw = useMemoized(() => validatePasswordStrength(password.value), [password.value]);

    Future<void> submit() async {
      if (loading.value) return;
      error.value = null;
      if (email.value.trim().isEmpty || password.value.isEmpty) {
        error.value = 'All fields are required.';
        return;
      }
      final invalid = validateStudentDetails(details.value);
      if (invalid != null) {
        error.value = invalid;
        return;
      }
      loading.value = true;
      final r = await ref.read(authProvider.notifier).signup(details.value, email: email.value, password: password.value);
      // Account created: let the phone's password manager offer to save the new password.
      if (r.error == null) TextInput.finishAutofillContext();
      if (!context.mounted) return;
      loading.value = false;
      if (r.error != null) {
        error.value = r.error;
        return;
      }
      context.go(Uri(path: '/login', queryParameters: {if (r.success != null) 'message': r.success!}).toString());
    }

    final strengthColor = switch (pw.strength) { PasswordStrength.strong => Palette.green[500]!, PasswordStrength.medium => Palette.amber[400]!, PasswordStrength.weak => Palette.red[500]! };
    final strengthWidth = switch (pw.strength) { PasswordStrength.strong => 1.0, PasswordStrength.medium => 0.66, PasswordStrength.weak => 0.33 };

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Create Account'),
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
                        AppText('Create your account', variant: TextVariant.title, textAlign: TextAlign.center),
                        AppText('Join SVR Tuition and start learning with confidence', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                  GoogleButton(label: 'Sign up with Google', disabled: loading.value),
                  const OrDivider(label: 'or fill details manually'),
                  if (error.value != null) AuthBanner(kind: BannerKind.error, message: error.value!),
                  // One group: name, email, phone and the new password are offered (and saved) together.
                  AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.md,
                      children: [
                        AppInput(
                          label: 'Full Name',
                          value: details.value.fullName,
                          onChanged: (v) => details.value = details.value.copyWith(fullName: v),
                          placeholder: 'John Doe',
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          textInputAction: TextInputAction.next,
                          enabled: !loading.value,
                          required: true,
                        ),
                        AppInput(
                          label: 'Email Address',
                          value: email.value,
                          onChanged: (v) => email.value = v,
                          placeholder: 'you@example.com',
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.username, AutofillHints.email],
                          textInputAction: TextInputAction.next,
                          enabled: !loading.value,
                          required: true,
                        ),
                        StudentDetailsFields(value: details.value, onChange: (v) => details.value = v, disabled: loading.value),
                        AppInput(
                          label: 'Password',
                          value: password.value,
                          onChanged: (v) => password.value = v,
                          placeholder: 'Create a strong password',
                          obscure: true,
                          autofillHints: const [AutofillHints.newPassword],
                          textInputAction: TextInputAction.done,
                          enabled: !loading.value,
                          required: true,
                        ),
                      ],
                    ),
                  ),
                  if (password.value.isNotEmpty)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.sm,
                      children: [
                        Row(
                          spacing: Spacing.sm,
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: Container(
                                  height: 6,
                                  color: c.muted,
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: strengthWidth,
                                    child: Container(decoration: BoxDecoration(color: strengthColor, borderRadius: BorderRadius.circular(3))),
                                  ),
                                ),
                              ),
                            ),
                            AppText(pw.strength.name.toUpperCase(), variant: TextVariant.small, color: strengthColor),
                          ],
                        ),
                        LayoutBuilder(
                          builder: (context, box) => Wrap(
                            children: [
                              for (final r in _rules)
                                () {
                                  final ok = r.test(password.value);
                                  return SizedBox(
                                    width: box.maxWidth < 300 ? box.maxWidth : box.maxWidth / 2,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 2),
                                      child: Row(
                                        spacing: 6,
                                        children: [
                                          ok ? Icon(LucideIcons.check, size: 14, color: c.success) : Icon(LucideIcons.x, size: 14, color: c.mutedForeground),
                                          Flexible(child: AppText(r.label, variant: TextVariant.small, tone: ok ? TextTone.success : TextTone.muted, maxLines: 1)),
                                        ],
                                      ),
                                    ),
                                  );
                                }(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  AppButton(title: loading.value ? 'Creating account...' : 'Create Account', fullWidth: true, loading: loading.value, disabled: !pw.valid, onPressed: submit),
                  const OrDivider(),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      const AppText('Already have an account?', variant: TextVariant.caption, tone: TextTone.muted),
                      TextLink(tone: TextTone.primary, onTap: () => context.push('/login'), child: const Text('Sign in')),
                    ],
                  ),
                ],
              ),
            ),
            const Column(
              spacing: 2,
              children: [
                AppText('Join 1000+ students learning with SVR Tuition', variant: TextVariant.label, textAlign: TextAlign.center),
                AppText('Structured batches, dedicated tutors, and measurable progress', variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
              ],
            ),
            const AuthFooter(links: false),
          ],
        ),
      ),
    );
  }
}
