import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../components/auth/delete_account_dialog.dart';
import '../../core/retry.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../lib/avatar_gender.dart';
import '../../lib/biometrics.dart';
import '../../lib/file_validation.dart';
import '../../lib/upload.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart';
import '../../components/auth/missing_details.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Ported from UserProfileDialog: photo upload, name, phone, theme.
class ProfileScreen extends HookConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final profile = ref.watch(profileProvider);
    final role = ref.watch(roleProvider);
    final preference = ref.watch(themeProvider.select((t) => t.preference));
    final toast = ref.read(toastProvider);
    final auth = ref.read(authProvider.notifier);
    final fullName = useState(profile?.fullName ?? '');
    final phone = useState(profile?.phone ?? '');
    final avatarUrl = useState<String?>(profile?.avatarUrl);
    final gender = useState<CharacterGender>(resolveAvatarGender(profile?.fullName, profile?.email));
    final uploading = useState(false);
    final saving = useState(false);
    final bio = useState(const BiometricInfo(available: false, label: 'Biometrics'));
    final bioEnabled = useState(false);
    final bioBusy = useState(false);
    // Tutor chat privacy (WhatsApp-style): optimistic toggle, revert on failure.
    final privacy = useState((readReceipts: profile?.showReadReceipts ?? true, onlineStatus: profile?.showOnlineStatus ?? true));
    final privacyBusy = useState(false);

    Future<void> refreshProfile() async {
      try {
        await auth.refreshProfile();
      } catch (_) {}
    }

    Future<void> savePrivacy(String key, bool value) async {
      final prev = privacy.value;
      privacy.value = key == 'show_read_receipts' ? (readReceipts: value, onlineStatus: prev.onlineStatus) : (readReceipts: prev.readReceipts, onlineStatus: value);
      privacyBusy.value = true;
      try {
        await supabase.from('profiles').update({key: value, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', profile!.id);
      } catch (e) {
        if (!context.mounted) return;
        privacyBusy.value = false;
        privacy.value = prev;
        toast.error('Could not save privacy setting', errorMessage(e));
        return;
      }
      if (!context.mounted) return;
      privacyBusy.value = false;
      refreshProfile();
    }

    useEffect(() {
      final id = profile?.id;
      if (id == null) return null;
      Storage.getJSON<String?>(userGenderKey(id), null).then((stored) {
        if (!context.mounted) return;
        if (stored == 'male') gender.value = CharacterGender.male;
        if (stored == 'female') gender.value = CharacterGender.female;
      });
      return null;
    }, [profile?.id]);

    useEffect(() {
      Future.wait<Object>([getBiometricInfo(), isBiometricLockEnabled()]).then((r) {
        if (!context.mounted) return;
        bio.value = r[0] as BiometricInfo;
        bioEnabled.value = r[1] as bool;
      });
      return null;
    }, const []);

    Future<void> toggleBiometric(bool next) async {
      if (bioBusy.value) return;
      bioBusy.value = true;
      try {
        if (next) {
          final r = await authenticateBiometric('Enable ${bio.value.label} unlock');
          if (!r.success) {
            if (r.error != null && !const ['user_cancel', 'system_cancel', 'app_cancel'].contains(r.error)) toast.error('Could not verify ${bio.value.label}');
            return;
          }
        }
        await setBiometricLockEnabled(next);
        await markBiometricPromptShown();
        if (!context.mounted) return;
        bioEnabled.value = next;
        toast.success(next ? '${bio.value.label} unlock enabled' : '${bio.value.label} unlock disabled');
      } finally {
        if (context.mounted) bioBusy.value = false;
      }
    }

    Future<void> upload() async {
      final file = await pickImage(ImageSourceKind.library);
      if (file == null) return;
      final ext = getFileExtension(file.name);
      if (!(file.mimeType?.startsWith('image/') ?? false) || !const ['jpg', 'jpeg', 'png', 'webp'].contains(ext)) {
        toast.error('Please select an image file (JPG, PNG, or WebP)');
        return;
      }
      if ((file.size ?? 0) > 5 * 1024 * 1024) {
        toast.error('Image size must be less than 5MB');
        return;
      }
      uploading.value = true;
      try {
        final userFolder = profile?.id != null ? 'user_${profile!.id}' : 'avatar';
        final result = await uploadFile(file, UploadEntityType.avatar, subPath: userFolder, options: const UploadFileOptions(silent: true));
        if (!context.mounted) return;
        avatarUrl.value = result.url;

        // Auto-save the avatar URL to the profile immediately
        if (profile?.id != null) {
          await supabase.from('profiles').update({'avatar_url': result.url, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', profile!.id);
          await refreshProfile();
          toast.success('Profile photo updated successfully!');
        } else {
          toast.success('Photo uploaded! Tap "Save Changes" to apply.');
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to upload photo'));
      } finally {
        if (context.mounted) uploading.value = false;
      }
    }

    Future<void> removePhoto() async {
      final prev = avatarUrl.value;
      avatarUrl.value = null;
      if (profile?.id != null) {
        try {
          await supabase.from('profiles').update({'avatar_url': null, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', profile!.id);
          await refreshProfile();
        } catch (e) {
          // Not saved (offline): put the photo back instead of claiming it is gone.
          if (context.mounted) avatarUrl.value = prev;
          toast.error(errorMessage(e, 'Could not remove the photo'));
          return;
        }
      }
      toast.info('Reverted to default profile avatar');
    }

    Future<void> setGender(CharacterGender nextG) async {
      gender.value = nextG;
      if (profile?.id != null) {
        await Storage.setJSON(userGenderKey(profile!.id), nextG.name);
        try {
          await supabase.auth.updateUser(UserAttributes(data: {'gender': nextG.name}));
        } catch (_) {}
      }
      toast.info('Default profile set to ${nextG == CharacterGender.female ? 'Girl' : 'Boy'}');
    }

    void goBack() {
      if (context.canPop()) context.pop();
    }

    Future<void> save() async {
      if (profile == null) return;
      if (fullName.value.trim().isEmpty) {
        toast.error('Full name is required');
        return;
      }
      saving.value = true;
      try {
        await supabase.from('profiles').update({
          'full_name': fullName.value.trim(),
          'phone': phone.value.trim().isEmpty ? null : phone.value.trim(),
          'avatar_url': avatarUrl.value,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', profile.id);
        await refreshProfile();
        if (!context.mounted) return;
        toast.success('Profile updated successfully!');
        goBack();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to update profile'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget chip(Color bg, Widget child) => Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md)),
          child: child,
        );

    Widget switchRow({required Widget icon, required String title, required String subtitle, required bool value, required ValueChanged<bool>? onChanged, required String label}) => Row(
          spacing: Spacing.md,
          children: [
            chip(c.muted, icon),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(title, variant: TextVariant.label),
                  AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            Semantics(
              label: label,
              child: Switch.adaptive(value: value, onChanged: onChanged, activeTrackColor: c.primary),
            ),
          ],
        );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Profile'),
      body: AppScreen(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: Spacing.md,
                    children: [
                      chip(Palette.indigo[600]!, const Icon(LucideIcons.user, size: 20, color: Palette.white)),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText('Profile & Avatar', variant: TextVariant.heading),
                            AppText('Upload your photo or use your default profile avatar', variant: TextVariant.caption, tone: TextTone.muted),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // The camera badge looks 32 dp and sits 4 dp outside the avatar; its tap area is the full 48 dp.
                  // A Stack only hit-tests inside its own box, so the box is the avatar + 12 dp all round, and
                  // those 12 dp come back out of the paddings above and below (nothing moves on screen).
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.lg - 12),
                    child: Column(
                      children: [
                        SizedBox(
                          width: 120,
                          height: 120,
                          child: Stack(
                            children: [
                              Positioned(
                                left: 12,
                                top: 12,
                                child: Avatar(name: fullName.value.isNotEmpty ? fullName.value : profile?.email, email: profile?.email, url: avatarUrl.value, gender: gender.value.name, size: 96),
                              ),
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Semantics(
                                  button: true,
                                  enabled: !uploading.value,
                                  label: 'Change photo',
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: uploading.value ? null : upload,
                                    child: Padding(
                                      padding: const EdgeInsets.all((kTouchTarget - 32) / 2),
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle, border: Border.all(color: c.card, width: 2)),
                                        child: const Icon(LucideIcons.camera, size: 16, color: Palette.white),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.md - 12),
                          child: AppText(avatarUrl.value != null ? 'Custom Profile Photo Active' : 'Default Photo Active (${gender.value == CharacterGender.female ? 'Girl' : 'Boy'})', variant: TextVariant.label),
                        ),
                        AppText(
                          avatarUrl.value != null ? 'Your uploaded photo is visible across your classes and chat' : 'Default profile image based on gender. Upload a photo to customize anytime.',
                          variant: TextVariant.small,
                          tone: TextTone.muted,
                          textAlign: TextAlign.center,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.md),
                          child: Wrap(
                            spacing: Spacing.sm,
                            runSpacing: Spacing.sm,
                            alignment: WrapAlignment.center,
                            children: [
                              AppButton(title: uploading.value ? 'Uploading…' : avatarUrl.value != null ? 'Change Photo' : 'Upload Photo', size: ButtonSize.sm, variant: ButtonVariant.outline, loading: uploading.value, onPressed: upload),
                              if (avatarUrl.value != null) AppButton(title: 'Remove Photo (Use Default)', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: removePhoto),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: Spacing.lg),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 6,
                            children: [
                              const AppText('Default Avatar Gender', variant: TextVariant.label, tone: TextTone.muted),
                              Segmented<CharacterGender>(
                                value: gender.value,
                                options: const [SegmentOption(value: CharacterGender.male, label: 'Boy Avatar'), SegmentOption(value: CharacterGender.female, label: 'Girl Avatar')],
                                onChanged: setGender,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const MissingDetailsCard(),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppInput(
                    label: 'Full Name',
                    placeholder: 'Your full name',
                    value: fullName.value,
                    onChanged: (v) => fullName.value = v,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    textInputAction: TextInputAction.next,
                  ),
                  AppInput(
                    label: 'Phone Number (Optional)',
                    placeholder: 'e.g. +91 9876543210',
                    value: phone.value,
                    onChanged: (v) => phone.value = v,
                    keyboardType: TextInputType.phone,
                    autofillHints: const [AutofillHints.telephoneNumber],
                    textInputAction: TextInputAction.done,
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 6,
                    children: [
                      const AppText('Theme Appearance', variant: TextVariant.label),
                      Segmented<ThemePreference>(
                        value: preference,
                        options: const [
                          SegmentOption(value: ThemePreference.light, label: 'Light'),
                          SegmentOption(value: ThemePreference.dark, label: 'Dark'),
                          SegmentOption(value: ThemePreference.system, label: 'System'),
                        ],
                        onChanged: (v) => ref.read(themeProvider.notifier).setPreference(v),
                      ),
                    ],
                  ),
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: goBack)),
                      Expanded(child: AppButton(title: saving.value ? 'Saving...' : 'Save Changes', loading: saving.value, disabled: uploading.value, onPressed: save)),
                    ],
                  ),
                ],
              ),
            ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  const AppText('Security', variant: TextVariant.subheading),
                  switchRow(
                    icon: Icon(LucideIcons.fingerprintPattern, size: 20, color: c.primary),
                    title: 'Unlock with ${bio.value.label}',
                    subtitle: bio.value.available ? 'Ask for biometrics when the app reopens after a while. Your sign-in stays on this device.' : 'No biometrics enrolled on this device.',
                    value: bioEnabled.value,
                    onChanged: !bio.value.available || bioBusy.value ? null : toggleBiometric,
                    label: 'Unlock with ${bio.value.label}',
                  ),
                ],
              ),
            ),
            if (role == UserRole.tutor)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    const AppText('Privacy', variant: TextVariant.subheading),
                    switchRow(
                      icon: Icon(LucideIcons.checkCheck, size: 20, color: c.primary),
                      title: 'Read receipts',
                      subtitle: "Students see blue ticks when you read their messages. If you turn this off, you won't see theirs either.",
                      value: privacy.value.readReceipts,
                      onChanged: privacyBusy.value ? null : (v) => savePrivacy('show_read_receipts', v),
                      label: 'Read receipts',
                    ),
                    switchRow(
                      icon: Icon(LucideIcons.wifi, size: 20, color: c.primary),
                      title: 'Online status',
                      subtitle: "Show students when you are online. If you turn this off, you won't see who is online either.",
                      value: privacy.value.onlineStatus,
                      onChanged: privacyBusy.value ? null : (v) => savePrivacy('show_online_status', v),
                      label: 'Online status',
                    ),
                  ],
                ),
              ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  const AppText('Account', variant: TextVariant.subheading),
                  AppText('${profile?.email} · ${role?.name}', variant: TextVariant.caption, tone: TextTone.muted),
                  AppButton(title: 'Sign Out', variant: ButtonVariant.secondary, onPressed: auth.signOut, icon: Icon(LucideIcons.logOut, size: 16, color: c.secondaryForeground)),
                  if (role != UserRole.admin)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(title: 'Delete account', variant: ButtonVariant.ghost, onPressed: () => showDeleteAccountDialog(context, ref), icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
