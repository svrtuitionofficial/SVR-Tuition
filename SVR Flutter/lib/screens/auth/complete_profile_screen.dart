import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../components/auth/auth_bits.dart';
import '../../components/auth/student_details_fields.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Web: /auth/complete-profile — Google users with an incomplete student profile.
class CompleteProfileScreen extends HookConsumerWidget {
  const CompleteProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final auth = ref.watch(authProvider);
    final session = auth.session;
    final profile = auth.profile;
    final email = session?.user.email ?? '';
    final meta = session?.user.userMetadata ?? const <String, dynamic>{};
    final details = useState<StudentDetails>(StudentDetails(
      fullName: _first([profile?.fullName, meta['full_name'] as String?, meta['name'] as String?]),
      phone: profile?.phone ?? '',
      fatherName: profile?.fatherName ?? '',
      fatherPhone: profile?.fatherPhone ?? '',
      motherName: profile?.motherName ?? '',
      motherPhone: profile?.motherPhone ?? '',
      address: profile?.address ?? '',
      dateOfBirth: profile?.dateOfBirth ?? '',
    ));
    final loading = useState(false);
    final error = useState<String?>(null);

    Future<void> submit() async {
      if (loading.value) return;
      error.value = null;
      final invalid = validateStudentDetails(details.value);
      if (invalid != null) {
        error.value = invalid;
        return;
      }
      loading.value = true;
      final r = await ref.read(authProvider.notifier).completeProfile(details.value);
      if (!context.mounted) return;
      loading.value = false;
      if (r.error != null) error.value = r.error;
      // On success AuthProvider refreshes the profile; the router moves to the role dashboard.
    }

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AppScreen(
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
                          Avatar(name: details.value.fullName, email: email, size: 88),
                          const AppText('Your Animated Student Persona', variant: TextVariant.small, tone: TextTone.muted),
                          Center(child: Pill(label: 'Signed in with Google ($email)')),
                          const AppText('Complete Your Profile Details', variant: TextVariant.title, textAlign: TextAlign.center),
                          const AppText('Please provide your student and parent contact details to complete your enrollment with SVR Tuition.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                    if (error.value != null) AuthBanner(kind: BannerKind.error, message: error.value!),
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
                          StudentDetailsFields(value: details.value, onChange: (v) => details.value = v, disabled: loading.value, addressLabel: 'Residential Address'),
                        ],
                      ),
                    ),
                    AppButton(
                      title: loading.value ? 'Saving Details...' : 'Complete Registration',
                      fullWidth: true,
                      loading: loading.value,
                      onPressed: submit,
                      icon: const Icon(LucideIcons.userCheck, size: 18, color: Palette.white),
                    ),
                    AppButton(
                      title: 'Sign out',
                      variant: ButtonVariant.ghost,
                      fullWidth: true,
                      disabled: loading.value,
                      onPressed: () => ref.read(authProvider.notifier).signOut(),
                      icon: Icon(LucideIcons.logOut, size: 16, color: c.primary),
                    ),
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

String _first(List<String?> values) => values.firstWhere((v) => v != null && v.isNotEmpty, orElse: () => '') ?? '';
