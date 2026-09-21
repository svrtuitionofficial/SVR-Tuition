import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'auth_bits.dart';

/// Port of web DeleteAccountModal. Confirmation = the user types their own email.
Future<void> showDeleteAccountDialog(BuildContext context, WidgetRef ref, {VoidCallback? onDeleted}) =>
    showAppSheet<void>(context, title: 'Delete Account', builder: (_) => _DeleteAccountBody(onDeleted: onDeleted));

class _DeleteAccountBody extends HookConsumerWidget {
  final VoidCallback? onDeleted;
  const _DeleteAccountBody({this.onDeleted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final userEmail = ref.watch(sessionProvider)?.user.email ?? '';
    final confirmText = useState('');
    final loading = useState(false);
    final error = useState<String?>(null);
    final isConfirmed = userEmail.isNotEmpty && confirmText.value.trim().toLowerCase() == userEmail.toLowerCase();

    void close() {
      if (loading.value) return;
      Navigator.of(context).pop();
    }

    Future<void> handleDelete() async {
      if (!isConfirmed) return;
      loading.value = true;
      error.value = null;
      final r = await ref.read(authProvider.notifier).deleteAccount();
      if (!context.mounted) return;
      loading.value = false;
      if (r.error != null) {
        error.value = r.error!.isEmpty ? 'Failed to delete account. Please try again.' : r.error;
        return;
      }
      ref.read(toastProvider).success('Account deleted', r.success);
      Navigator.of(context).pop();
      onDeleted?.call();
    }

    return PopScope(
      canPop: !loading.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              border: Border.all(color: c.destructive.withValues(alpha: 0.33)),
              color: c.destructive.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Icon(LucideIcons.triangleAlert, size: 16, color: c.destructive),
                    const AppText('Warning: This action is permanent', variant: TextVariant.label, tone: TextTone.destructive),
                  ],
                ),
                Text.rich(
                  TextSpan(
                    style: textStyleFor(TextVariant.caption, c, TextTone.destructive),
                    children: [
                      const TextSpan(text: 'All your academic progress, homework submissions, marks, attendance records, and personal data linked to '),
                      TextSpan(text: userEmail, style: textStyleFor(TextVariant.label, c, TextTone.destructive)),
                      const TextSpan(text: ' will be permanently erased.'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (error.value != null) AuthBanner(kind: BannerKind.error, message: error.value!),
          AppInput(
            label: 'Type your email ($userEmail) to confirm:',
            placeholder: userEmail,
            value: confirmText.value,
            onChanged: (v) => confirmText.value = v,
            keyboardType: TextInputType.emailAddress,
            enabled: !loading.value,
          ),
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: close, disabled: loading.value)),
              Expanded(
                child: AppButton(
                  title: loading.value ? 'Deleting...' : 'Delete Permanently',
                  variant: ButtonVariant.destructive,
                  onPressed: handleDelete,
                  disabled: !isConfirmed,
                  loading: loading.value,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
