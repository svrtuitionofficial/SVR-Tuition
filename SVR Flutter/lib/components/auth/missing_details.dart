import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/retry.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../lib/haptics.dart';
import '../../lib/profile_completion.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Profile page section for a student whose details are incomplete: one input per missing detail. Whatever
/// is filled is saved; the rest can wait. Renders nothing once the profile is complete.
class MissingDetailsCard extends HookConsumerWidget {
  const MissingDetailsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final missing = missingProfileFields(profile);
    final typed = useState<Map<ProfileField, String>>(const {});
    final errors = useState<Map<ProfileField, String>>(const {});
    final saving = useState(false);
    if (profile == null || missing.isEmpty) return const SizedBox.shrink();

    void set(ProfileField f, String v) => typed.value = {...typed.value, f: v};

    Future<void> save() async {
      if (saving.value) return;
      final toast = ref.read(toastProvider);
      final now = {for (final f in missing) f: typed.value[f] ?? ''};
      final bad = {
        for (final e in now.entries) e.key: ?validateProfileField(e.key, e.value),
      };
      errors.value = bad;
      if (bad.isNotEmpty) {
        haptics.errorPattern();
        return;
      }
      final updates = profileFieldUpdates(now);
      if (updates.isEmpty) {
        toast.info('Fill at least one detail to save');
        return;
      }
      saving.value = true;
      try {
        await supabase.from('profiles').update({...updates, 'updated_at': DateTime.now().toUtc().toIso8601String()}).eq('id', profile.id);
        await ref.read(authProvider.notifier).refreshProfile();
        typed.value = const {};
        haptics.successPattern();
        final left = missing.length - updates.length;
        toast.success(left <= 0 ? 'Profile complete. Thank you!' : 'Saved. $left more to fill when you can.');
      } catch (e) {
        toast.error('Could not save', isNetworkError(e) ? 'You are offline. Connect to the internet and try again.' : errorMessage(e, 'Please try again.'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget field(ProfileField f) {
      final value = typed.value[f] ?? '';
      final error = errors.value[f];
      if (f == ProfileField.dateOfBirth) {
        return DateField(label: f.label, value: value, onChanged: (v) => set(f, v), maximumDate: DateTime.now(), error: error, disabled: saving.value);
      }
      return AppInput(
        label: f.label,
        value: value,
        onChanged: (v) => set(f, v),
        error: error,
        enabled: !saving.value,
        placeholder: f.isPhone ? '9876543210' : null,
        keyboardType: f.isPhone ? TextInputType.phone : null,
        multiline: f == ProfileField.address,
        minLines: f == ProfileField.address ? 3 : null,
        textCapitalization: f.isPhone ? TextCapitalization.none : (f == ProfileField.address ? TextCapitalization.sentences : TextCapitalization.words),
        textInputAction: f == ProfileField.address ? TextInputAction.newline : TextInputAction.next,
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          CardHeader(
            title: 'Complete your profile',
            subtitle: '${missing.length} detail${missing.length == 1 ? '' : 's'} missing. The centre uses these to reach your family.',
            right: Icon(LucideIcons.userPen, size: 18, color: Palette.amber[600]),
          ),
          for (final f in missing) KeyedSubtree(key: ValueKey(f), child: field(f)),
          AppButton(title: 'Save details', onPressed: save, loading: saving.value, fullWidth: true),
        ],
      ),
    );
  }
}

const _lastShownKey = '${StorageKeys.cachePrefix}profile-reminder-at';

/// Dashboard nudge for a student with missing details. Shown on some visits only, at most once a day;
/// "Later" hides it until the next time it comes up.
class ProfileReminderCard extends HookConsumerWidget {
  final VoidCallback onFill;

  /// Test hooks: a fixed dice roll and clock.
  final double? roll;
  final DateTime? now;
  const ProfileReminderCard({super.key, required this.onFill, this.roll, this.now});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final missing = missingProfileFields(ref.watch(profileProvider));
    final hidden = useState(false);
    // Decided once per dashboard mount, so the card does not flicker in and out with rebuilds.
    final show = useMemoized(() {
      final at = now ?? DateTime.now();
      DateTime? last;
      try {
        final raw = Storage.getJSONSync<Object?>(_lastShownKey, null);
        if (raw is String) last = DateTime.tryParse(raw);
      } catch (_) {}
      final yes = shouldRemindProfile(now: at, lastShown: last, roll: roll ?? Random().nextDouble());
      if (yes) Storage.setJSON(_lastShownKey, at.toIso8601String()).catchError((Object _) {});
      return yes;
    }, const []);
    if (missing.isEmpty || !show || hidden.value) return const SizedBox.shrink();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.md,
            children: [
              Icon(LucideIcons.userPen, size: 20, color: Palette.amber[600]),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppText('Complete your profile', variant: TextVariant.label),
                    AppText(missingSummary(missing), variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            children: [
              AppButton(title: 'Later', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => hidden.value = true),
              AppButton(title: 'Fill now', size: ButtonSize.sm, onPressed: onFill, icon: Icon(LucideIcons.arrowRight, size: 14, color: c.primaryForeground)),
            ],
          ),
        ],
      ),
    );
  }
}
