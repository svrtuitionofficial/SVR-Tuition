import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../components/work_done/work_done_entry_sheet.dart';
import '../../components/work_done/work_done_workspace.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../models/profile.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../ui/ui.dart';

class _StaffScopeData {
  final List<WorkDoneBatchOption> batches;
  final List<WorkDonePersonOption> students;
  final List<WorkDonePersonOption> tutors;
  const _StaffScopeData({required this.batches, required this.students, required this.tutors});
}

Future<_StaffScopeData> _loadStaffScope(String uid, UserRole? role) async {
  if (role == UserRole.admin) {
    final results = await Future.wait([
      supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name', ascending: true),
      supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name', ascending: true),
      supabase.from('profiles').select('id, full_name, email').inFilter('role', ['tutor', 'admin']).eq('is_active', true).order('full_name', ascending: true),
    ]);
    return _StaffScopeData(
      batches: [
        for (final b in results[0])
          WorkDoneBatchOption(id: b['id'].toString(), name: (b['name'] ?? '').toString(), subject: (b['subject'] ?? '').toString()),
      ],
      students: [
        for (final s in results[1])
          WorkDonePersonOption(
            id: s['id'].toString(),
            name: ((s['full_name'] as String?)?.isNotEmpty == true ? s['full_name'] as String : (s['email'] ?? '').toString()),
            email: s['email'] as String?,
          ),
      ],
      tutors: [
        for (final t in results[2])
          WorkDonePersonOption(
            id: t['id'].toString(),
            name: ((t['full_name'] as String?)?.isNotEmpty == true ? t['full_name'] as String : (t['email'] ?? '').toString()),
            email: t['email'] as String?,
          ),
      ],
    );
  }

  final links = await supabase.from('batch_tutors').select('batch_id, batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid);
  final batches = <WorkDoneBatchOption>[];
  for (final l in links) {
    final raw = l['batches'];
    final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
    if (b == null || b['is_active'] != true) continue;
    batches.add(WorkDoneBatchOption(id: b['id'].toString(), name: (b['name'] ?? '').toString(), subject: (b['subject'] ?? '').toString()));
  }
  final batchIds = [for (final b in batches) b.id];
  if (batchIds.isEmpty) {
    return const _StaffScopeData(batches: [], students: [], tutors: []);
  }
  final results = await Future.wait([
    supabase.from('enrollments').select('student_id, profiles:student_id(id, full_name, email, is_active)').inFilter('batch_id', batchIds).eq('is_active', true),
    supabase.from('batch_tutors').select('tutor_id, profiles:tutor_id(id, full_name, email, is_active)').inFilter('batch_id', batchIds),
  ]);
  final studentMap = <String, WorkDonePersonOption>{};
  for (final row in results[0]) {
    final raw = row['profiles'];
    final p = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
    if (p == null || p['is_active'] != true) continue;
    final id = p['id'].toString();
    studentMap[id] = WorkDonePersonOption(
      id: id,
      name: ((p['full_name'] as String?)?.isNotEmpty == true ? p['full_name'] as String : (p['email'] ?? '').toString()),
      email: p['email'] as String?,
    );
  }
  final tutorMap = <String, WorkDonePersonOption>{};
  for (final row in results[1]) {
    final raw = row['profiles'];
    final p = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
    if (p == null || p['is_active'] != true) continue;
    final id = p['id'].toString();
    tutorMap[id] = WorkDonePersonOption(
      id: id,
      name: ((p['full_name'] as String?)?.isNotEmpty == true ? p['full_name'] as String : (p['email'] ?? '').toString()),
      email: p['email'] as String?,
    );
  }
  final students = studentMap.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  final tutors = tutorMap.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  return _StaffScopeData(batches: batches, students: students, tutors: tutors);
}

class WorkDoneScreen extends HookConsumerWidget {
  final String? initialBatchId;
  final String? initialStudentId;

  const WorkDoneScreen({super.key, this.initialBatchId, this.initialStudentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final uid = profile?.id ?? '';
    final role = profile?.role;
    final q = useAsyncData<_StaffScopeData>(
      () => _loadStaffScope(uid, role),
      keys: [uid, role?.name ?? ''],
    );
    final d = q.data;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Schedule & Work Done'),
      body: AppScreen(
        onRefresh: q.refresh,
        refreshing: q.refreshing,
        child: q.loading && d == null
            ? const SkeletonList(count: 3)
            : q.error != null && d == null
                ? ErrorState(error: q.error, onRetry: q.refetch)
                : WorkDoneWorkspace(
                    currentUserId: uid,
                    batches: d?.batches ?? const [],
                    students: d?.students ?? const [],
                    tutors: d?.tutors ?? const [],
                    initialBatchId: initialBatchId,
                    initialStudentId: initialStudentId,
                  ),
      ),
    );
  }
}
