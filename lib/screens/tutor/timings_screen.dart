import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../components/timings/daily_timings_workspace.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../models/timings.dart';
import '../../shell/role_shell.dart';
import '../../ui/ui.dart';

/// Port of `src/screens/tutor/TimingsScreen.tsx`.
class TutorTimingsScreen extends HookConsumerWidget {
  const TutorTimingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final q = useAsyncData<List<BatchOption>>(
      () async {
        final data = await supabase.from('batch_tutors').select('batch_id, batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid);
        final out = <BatchOption>[];
        for (final l in data) {
          final raw = l['batches'];
          final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
          if (b == null || b['is_active'] != true) continue;
          out.add(BatchOption(id: (b['id'] ?? '').toString(), name: (b['name'] ?? '').toString(), subject: (b['subject'] ?? '').toString()));
        }
        return out;
      },
      cacheKey: 'tutor-timings-batches:$uid',
      keys: [uid],
      encode: (list) => [for (final b in list) {'id': b.id, 'name': b.name, 'subject': b.subject}],
      decode: (j) => [
        for (final m in (j as List).whereType<Map>()) BatchOption(id: (m['id'] ?? '').toString(), name: (m['name'] ?? '').toString(), subject: (m['subject'] ?? '').toString()),
      ],
    );
    final data = q.data;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Tuition Timings'),
      body: AppScreen(
        onRefresh: q.refresh,
        child: q.loading && data == null
            ? const SkeletonList(count: 3)
            : q.error != null && data == null
                ? ErrorState(error: q.error, onRetry: q.refetch)
                : DailyTimingsWorkspace(batches: data ?? const [], createdBy: uid, preferBatchScope: true),
      ),
    );
  }
}
