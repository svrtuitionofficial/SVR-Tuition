import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../components/timings/daily_timings_workspace.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../models/timings.dart';
import '../../shell/role_shell.dart';
import '../../ui/ui.dart';

/// Port of `screens/admin/TimingsScreen.tsx`.
class AdminTimingsScreen extends HookConsumerWidget {
  const AdminTimingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(profileProvider)?.id ?? '';
    final data = useAsyncData<List<BatchOption>>(
      () async {
        final rows = await supabase.from('batches').select('id, name, subject, capacity, is_active').eq('is_active', true).order('name', ascending: true);
        return rows.map((b) => BatchOption(id: b['id'] as String, name: (b['name'] as String?) ?? '', subject: (b['subject'] as String?) ?? '')).toList();
      },
      cacheKey: 'admin-timings-batches',
      decode: (j) => (j as List).map((e) => BatchOption(id: e['id'] as String, name: (e['name'] as String?) ?? '', subject: (e['subject'] as String?) ?? '')).toList(),
      encode: (v) => v.map((b) => {'id': b.id, 'name': b.name, 'subject': b.subject}).toList(),
    );
    final d = data.data;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Tuition Timings'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: data.loading && d == null
            ? const SkeletonList(count: 3)
            : data.error != null && d == null
                ? ErrorState(error: data.error, onRetry: data.refetch)
                : DailyTimingsWorkspace(batches: d ?? const [], createdBy: uid),
      ),
    );
  }
}
