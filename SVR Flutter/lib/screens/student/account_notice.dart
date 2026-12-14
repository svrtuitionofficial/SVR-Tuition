/// "Why is this locked?" card shown at the top of the student screens a suspension or payment lock
/// affects (Fee Status, Faculty Messages). Without it the restriction is invisible until a send fails.
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/roles.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Why the account is restricted on the Fee Status screen, or null when it is not.
/// [chatRestriction] covers the chat wording; this is the same state told in fee terms.
String? paymentRestriction(Profile? profile) {
  if (profile == null || profile.role == UserRole.admin) return null;
  if (profile.isSuspended) return 'Your account is currently suspended. Chat and downloads stay locked until it is restored.';
  if (profile.isPaymentLocked) return 'Chat and downloads are locked until your pending fees are cleared. Pay below and they unlock once the payment is verified.';
  return null;
}

/// Null when the account is unrestricted, so a screen can drop it in with `?accountNotice(reason)`.
Widget? accountNotice(String? reason) => reason == null ? null : RepaintBoundary(child: AccountNotice(reason: reason));

class AccountNotice extends ConsumerWidget {
  final String reason;
  const AccountNotice({super.key, required this.reason});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final fg = isDark ? Palette.amber[300]! : Palette.amber[800]!;
    return AppCard(
      color: isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : const Color(0xfffffbeb),
      borderColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Icon(LucideIcons.lock, size: 16, color: Palette.amber[isDark ? 400 : 600]),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                AppText('Account restricted', variant: TextVariant.label, fontWeight: FontWeight.w800, color: fg),
                AppText(reason, variant: TextVariant.caption, color: fg),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
