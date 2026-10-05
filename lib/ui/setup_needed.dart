import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api.dart' show ApiError;
import '../theme/theme.dart';
import 'page_state.dart';

/// True when [e] means a table, column, view or function is not in the database yet (migration not run)
/// or a backend route is not deployed yet (404 / `code: 'unavailable'`).
bool isMissingSchema(Object? e) {
  if (e == null) return false;
  if (e is ApiError) return e.status == 404 || (e.body is Map && (e.body as Map)['code'] == 'unavailable');
  final s = e.toString();
  return s.contains('42P01') || s.contains('42703') || s.contains('42883') || s.contains('PGRST202') || s.contains('PGRST204') || s.contains('PGRST205') || s.contains('does not exist') || s.contains('Could not find the');
}

/// Shown instead of an error when a v4 feature's database update or server update is not applied yet.
class SetupNeededState extends ConsumerWidget {
  /// Migration file the admin must run (e.g. `20261006_fee_automation.sql`).
  final String migration;
  final String feature;
  final VoidCallback? onRetry;
  const SetupNeededState({super.key, required this.migration, required this.feature, this.onRetry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return EmptyState(
      title: '$feature needs a one-time update',
      description: 'Ask the admin to run $migration in the Supabase SQL editor and deploy the latest server. Then tap Check again.',
      icon: Icon(LucideIcons.databaseZap, size: 26, color: c.mutedForeground),
      action: onRetry,
      actionLabel: onRetry == null ? null : 'Check again',
    );
  }
}
