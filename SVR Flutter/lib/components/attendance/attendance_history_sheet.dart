import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart' show formatDateTime, formatDisplayDateIST;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'quick_attendance.dart' show formatLateMinutes;

typedef _Row = Map<String, dynamic>;

/// One edit of a register row, from `public.attendance_changes`.
class AttendanceChange {
  final String studentId;
  final String? oldStatus, newStatus;
  final int? oldLateMinutes, newLateMinutes;
  final String? changedBy;
  final String? changedAt;
  const AttendanceChange({required this.studentId, this.oldStatus, this.newStatus, this.oldLateMinutes, this.newLateMinutes, this.changedBy, this.changedAt});

  factory AttendanceChange.fromJson(Map<String, dynamic> j) => AttendanceChange(
        studentId: (j['student_id'] ?? '').toString(),
        oldStatus: j['old_status'] as String?,
        newStatus: j['new_status'] as String?,
        oldLateMinutes: (j['old_late_minutes'] as num?)?.toInt(),
        newLateMinutes: (j['new_late_minutes'] as num?)?.toInt(),
        changedBy: j['changed_by'] as String?,
        changedAt: (j['changed_at'] ?? j['created_at']) as String?,
      );
}

/// "Late · 30 min", "Present", "—" (no row before the first save).
String describeMark(String? status, int? lateMinutes) {
  if (status == null || status.isEmpty) return '—';
  final label = status[0].toUpperCase() + status.substring(1);
  return status == 'late' && lateMinutes != null ? '$label · ${formatLateMinutes(lateMinutes)}' : label;
}

bool _missing(Object e) {
  if (e is! PostgrestException) return false;
  final m = e.message;
  return const {'42P01', 'PGRST205', '42703', 'PGRST204'}.contains(e.code) || m.contains('Could not find') || m.contains('does not exist');
}

/// Edits for one batch + date, newest first. `available: false` when the audit table is not deployed yet.
Future<({bool available, List<AttendanceChange> changes, Map<String, String> names})> loadAttendanceChanges(String batchId, String date, Map<String, String> knownNames) async {
  List<_Row> rows;
  try {
    rows = await supabase.from('attendance_changes').select().eq('batch_id', batchId).eq('date', date).order('changed_at', ascending: false).limit(200);
  } catch (e) {
    if (!_missing(e)) rethrow;
    try {
      // Table present but no `changed_at` column: newest-first by insert time instead.
      rows = await supabase.from('attendance_changes').select().eq('batch_id', batchId).eq('date', date).order('created_at', ascending: false).limit(200);
    } catch (e2) {
      if (_missing(e2)) return (available: false, changes: const <AttendanceChange>[], names: const <String, String>{});
      rethrow;
    }
  }
  final changes = rows.map(AttendanceChange.fromJson).toList();
  final names = {...knownNames};
  final unknown = {for (final c in changes) ...[c.studentId, ?c.changedBy]}.where((id) => id.isNotEmpty && !names.containsKey(id)).toList();
  if (unknown.isNotEmpty) {
    try {
      final profs = await supabase.from('profiles').select('id, full_name, email').inFilter('id', unknown.take(200).toList());
      for (final p in profs) {
        final n = (p['full_name'] as String?) ?? '';
        names[(p['id'] ?? '').toString()] = n.isNotEmpty ? n : (p['email'] ?? '').toString();
      }
    } catch (_) {
      // Names are decoration; the edit list still reads without them.
    }
  }
  return (available: true, changes: changes, names: names);
}

/// "Change history" for the open register (batch + date).
Future<void> showAttendanceHistorySheet(BuildContext context, {required String batchId, required String date, required String batchName, Map<String, String> names = const {}}) =>
    showAppSheet<void>(
      context,
      title: 'Change history',
      subtitle: '$batchName · ${formatDisplayDateIST(date, 'd MMM y')}',
      scroll: false,
      builder: (_) => AttendanceHistorySheet(batchId: batchId, date: date, names: names),
    );

class AttendanceHistorySheet extends HookConsumerWidget {
  final String batchId;
  final String date;
  final Map<String, String> names;
  const AttendanceHistorySheet({super.key, required this.batchId, required this.date, this.names = const {}});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    // On demand only; no offline cache (the list is short and only meaningful fresh).
    final q = useAsyncData(() => loadAttendanceChanges(batchId, date, names), keys: [batchId, date], refetchOnFocus: false);
    final d = q.data;
    if (q.loading && d == null) return const Padding(padding: EdgeInsets.symmetric(vertical: Spacing.xl), child: LoadingState());
    if (q.error != null && d == null) return ErrorState(error: q.error, onRetry: q.refetch);
    if (d == null || !d.available) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Spacing.xl),
        child: AppText('Change history is not available yet.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
      );
    }
    if (d.changes.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Spacing.xl),
        child: AppText('No edits recorded for this register yet.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            addAutomaticKeepAlives: false,
            itemCount: d.changes.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
            itemBuilder: (_, i) => AttendanceChangeRow(change: d.changes[i], studentName: d.names[d.changes[i].studentId] ?? 'Student', byName: d.names[d.changes[i].changedBy]),
          ),
        ),
      ],
    );
  }
}

/// One edit line (public so it can be pumped in layout tests).
class AttendanceChangeRow extends ConsumerWidget {
  final AttendanceChange change;
  final String studentName;
  final String? byName;
  const AttendanceChangeRow({super.key, required this.change, required this.studentName, this.byName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final x = change;
    final when = (x.changedAt ?? '').isNotEmpty ? formatDateTime(x.changedAt) : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.rotateCcwClock, size: 16, color: c.mutedForeground)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(studentName, variant: TextVariant.label, maxLines: 1),
                AppText('${describeMark(x.oldStatus, x.oldLateMinutes)} → ${describeMark(x.newStatus, x.newLateMinutes)}', variant: TextVariant.small),
                AppText([if ((byName ?? '').isNotEmpty) 'by $byName', if (when.isNotEmpty) when].join(' · '), variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
