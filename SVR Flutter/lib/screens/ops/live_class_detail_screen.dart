import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatDateIST, formatDisplayDate;
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../lib/files.dart' show openExternal, openFile;
import '../../lib/upload.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ops_logic.dart';

typedef LiveStudent = ({String id, String name});
typedef _Detail = ({Map<String, dynamic> cls, String batchName, List<LiveStudent> students, Map<String, DateTime> joins, List<Map<String, dynamic>> snapshots});

/// Tutor view of one live class: who joined (and when), end the class, turn joins into the attendance register
/// (reviewed first, saved through the normal attendance route) and whiteboard photos shared to batch materials.
class LiveClassDetailScreen extends HookConsumerWidget {
  final String classId;
  const LiveClassDetailScreen({super.key, required this.classId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final ending = useState(false);
    final uploading = useState(false);
    final q = useAsyncData<_Detail>(() async {
      final cls = await supabase.from('live_classes').select().eq('id', classId).single();
      final batchId = '${cls['batch_id']}';
      final batch = await supabase.from('batches').select('name').eq('id', batchId).maybeSingle();
      final enr = await supabase.from('enrollments').select('student_id, profiles:student_id(full_name)').eq('batch_id', batchId).eq('is_active', true).limit(1000);
      final students = <LiveStudent>[for (final e in enr) (id: '${e['student_id']}', name: '${(e['profiles'] is Map ? (e['profiles'] as Map)['full_name'] : null) ?? 'Student'}')]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      final joins = await supabase.from('live_class_attendance').select('student_id, joined_at').eq('live_class_id', classId).limit(3000);
      List<Map<String, dynamic>> snaps = const [];
      try {
        snaps = await supabase.from('batch_materials').select('id, title, file_url, file_name, created_at').eq('live_class_id', classId).order('created_at').limit(50);
      } catch (_) {
        // batch_materials.live_class_id is added by the same migration; without it the list is just empty.
      }
      return (cls: cls, batchName: '${batch?['name'] ?? 'Batch'}', students: students, joins: firstJoins(joins), snapshots: snaps);
    }, keys: [classId]);

    final d = q.data;

    Future<void> endClass() async {
      if (!await confirm(context, 'End this class for everyone? Students can no longer join from the app.', title: 'End class', confirmLabel: 'End class')) return;
      ending.value = true;
      try {
        await supabase.from('live_classes').update({'status': 'ended', 'ended_at': DateTime.now().toUtc().toIso8601String()}).eq('id', classId);
        toast.success('Class ended', 'Review the attendance below.');
        await q.refetch();
      } catch (e) {
        toast.error('Could not end the class', errorMessage(e));
      } finally {
        if (context.mounted) ending.value = false;
      }
    }

    Future<void> markAttendance(_Detail d) async {
      final date = formatDateIST(d.cls['started_at'] ?? d.cls['scheduled_at'] ?? d.cls['created_at']);
      final saved = await showAppSheet<bool>(
        context,
        title: 'Attendance from joins',
        subtitle: '${d.batchName} · ${formatDisplayDate(date)}',
        scroll: false,
        builder: (_) => AttendanceReviewSheet(batchId: '${d.cls['batch_id']}', classId: classId, date: date, students: d.students, joins: d.joins),
      );
      if (saved == true) await q.refetch();
    }

    Future<void> addSnapshot(_Detail d) async {
      final f = await pickAttachment(context, allowDocuments: false);
      if (f == null) return;
      final batchId = '${d.cls['batch_id']}';
      uploading.value = true;
      try {
        final up = await uploadFile(f, UploadEntityType.material, subPath: batchId, batchId: batchId);
        final n = d.snapshots.length + 1;
        final day = formatDisplayDate(formatDateIST(d.cls['started_at'] ?? d.cls['created_at']));
        await supabase.from('batch_materials').insert({
          'batch_id': batchId,
          'uploaded_by': uid,
          'title': 'Whiteboard $n · ${d.cls['topic'] ?? 'Live class'}',
          'description': 'Live class on $day',
          'file_url': up.url,
          'file_name': up.fileName.isNotEmpty ? up.fileName : f.name,
          'live_class_id': classId,
        });
        // The upload is saved; a failed notification must not undo it.
        api<Object?>(
          '/api/notifications/send',
          body: {
            'title': 'Whiteboard notes added',
            'message': '${d.cls['topic'] ?? 'Live class'} (${d.batchName})',
            'recipients': 'batch:$batchId',
            'type': 'announcement',
            'link': '/student/materials',
          },
        ).catchError((_) => null);
        toast.success('Photo shared', 'Saved in ${d.batchName} materials');
        await q.refetch();
      } catch (e) {
        if (e is UploadCancelledError) return;
        toast.error('Upload failed', errorMessage(e));
      } finally {
        if (context.mounted) uploading.value = false;
      }
    }

    Widget content() {
      if (d == null) {
        if (q.error != null) return isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Live classes', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch);
        return const SkeletonList(count: 4);
      }
      final status = '${d.cls['status']}';
      final live = status == 'live' || status == 'active';
      final url = d.cls['meeting_url'] as String?;
      final joinedCount = d.students.where((s) => d.joins.containsKey(s.id)).length;
      final marked = d.cls['attendance_marked_at'] != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [
                    Expanded(child: AppText('${d.cls['topic'] ?? 'Live class'}', variant: TextVariant.heading)),
                    AppBadge(
                      label: live
                          ? 'Live'
                          : status == 'scheduled'
                          ? 'Scheduled'
                          : status == 'cancelled'
                          ? 'Cancelled'
                          : 'Ended',
                      tone: live ? BadgeTone.destructive : BadgeTone.neutral,
                    ),
                  ],
                ),
                AppText('${d.batchName} · ${meetingProvider(url)}', variant: TextVariant.caption, tone: TextTone.muted),
                if (DateTime.tryParse('${d.cls['started_at'] ?? d.cls['scheduled_at']}') case final at?) AppText(formatIstShort(at), variant: TextVariant.small, tone: TextTone.muted),
                Wrap(
                  spacing: Spacing.sm,
                  runSpacing: Spacing.sm,
                  children: [
                    if (url != null && live)
                      AppButton(
                        title: 'Open meeting',
                        size: ButtonSize.sm,
                        icon: const Icon(LucideIcons.video, size: 16, color: Palette.white),
                        onPressed: () async {
                          if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) await openExternal(url, context: context);
                        },
                      ),
                    if (live) AppButton(title: 'End class', size: ButtonSize.sm, variant: ButtonVariant.destructive, loading: ending.value, onPressed: endClass),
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
                CardHeader(title: 'Who joined', subtitle: '$joinedCount of ${d.students.length} students'),
                if (status != 'scheduled' && status != 'cancelled' && d.students.isNotEmpty)
                  AppButton(
                    title: marked ? 'Update attendance from joins' : 'Mark attendance from joins',
                    variant: marked ? ButtonVariant.outline : ButtonVariant.primary,
                    icon: Icon(LucideIcons.clipboardCheck, size: 16, color: marked ? c.foreground : Palette.white),
                    onPressed: () => markAttendance(d),
                    fullWidth: true,
                  ),
                if (marked) const AppText('Attendance was saved from this class.', variant: TextVariant.small, tone: TextTone.success),
                if (d.students.isEmpty) const AppText('No students are enrolled in this batch.', tone: TextTone.muted),
                for (final s in d.students)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(d.joins.containsKey(s.id) ? LucideIcons.circleCheck : LucideIcons.circle, size: 18, color: d.joins.containsKey(s.id) ? c.success : c.mutedForeground),
                        Expanded(child: AppText(s.name, maxLines: 1)),
                        AppText(d.joins[s.id] != null ? 'joined ${formatIstShort(d.joins[s.id]!).split(', ').last}' : 'not joined', variant: TextVariant.small, tone: TextTone.muted),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                const CardHeader(title: 'Whiteboard photos', subtitle: 'Shared with the batch in Class Materials'),
                for (final m in d.snapshots)
                  ListRow(
                    title: '${m['title']}',
                    left: Icon(LucideIcons.image, size: 18, color: c.primary),
                    onTap: () async {
                      try {
                        await openFile(await resolveStoredFileUrl('${m['file_url']}'));
                      } catch (e) {
                        toast.error('Could not open', errorMessage(e));
                      }
                    },
                  ),
                AppButton(
                  title: 'Add photo',
                  variant: ButtonVariant.outline,
                  loading: uploading.value,
                  icon: const Icon(LucideIcons.camera, size: 16),
                  onPressed: () => addSnapshot(d),
                  fullWidth: true,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Live class'),
      body: AppScreen(onRefresh: q.refresh, child: content()),
    );
  }
}

class AttendanceReviewSheet extends HookConsumerWidget {
  final String batchId, classId, date;
  final List<LiveStudent> students;
  final Map<String, DateTime> joins;
  const AttendanceReviewSheet({super.key, required this.batchId, required this.classId, required this.date, required this.students, required this.joins});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final marks = useState(attendanceFromJoins(students.map((s) => s.id), joins.keys.toSet()));
    final saving = useState(false);
    final present = marks.value.values.where((v) => v == 'present').length;

    Future<void> save() async {
      saving.value = true;
      try {
        await api<Object?>(
          '/api/tutor/attendance/save-sheet',
          body: {
            'batchId': batchId,
            'date': date,
            'entries': [
              for (final e in marks.value.entries) {'studentId': e.key, 'status': e.value},
            ],
          },
          timeout: const Duration(seconds: 75),
        );
        await supabase.from('live_classes').update({'attendance_marked_at': DateTime.now().toUtc().toIso8601String()}).eq('id', classId);
        toast.success('Attendance saved', '$present present, ${marks.value.length - present} absent');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error('Could not save attendance', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        const AppText('Joined the class = present. Tap a name to change it before saving.', variant: TextVariant.caption, tone: TextTone.muted),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
            child: ListView.builder(
              shrinkWrap: true,
              addAutomaticKeepAlives: false,
              scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
              itemCount: students.length,
              itemBuilder: (_, i) {
                final s = students[i];
                final on = marks.value[s.id] == 'present';
                return InkWell(
                  onTap: () => marks.value = {...marks.value, s.id: on ? 'absent' : 'present'},
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppText(s.name, maxLines: 1)),
                        AppBadge(
                          label: on ? 'Present' : 'Absent',
                          tone: on ? BadgeTone.success : BadgeTone.destructive,
                          icon: Icon(on ? LucideIcons.check : LucideIcons.x, size: 12, color: on ? c.success : c.destructive),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        AppButton(title: 'Save attendance ($present present)', loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}
