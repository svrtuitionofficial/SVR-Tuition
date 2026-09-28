import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/upload.dart';
import '../../models/models.dart' hide FileEntityType, allowedExtensions, fileSizeLimits, maxFilesPerEntity;
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum _TestType { hometest, tuition }

enum _Target { student, batch }

class _BatchLite {
  final String id;
  final String name;
  final String subject;
  const _BatchLite({required this.id, required this.name, required this.subject});
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject};
  factory _BatchLite.fromJson(Map<String, dynamic> j) => _BatchLite(id: (j['id'] as String?) ?? '', name: (j['name'] as String?) ?? '', subject: (j['subject'] as String?) ?? '');
}

class _Data {
  final List<Profile> students;
  final List<_BatchLite> batches;
  const _Data({required this.students, required this.batches});
  Map<String, dynamic> toJson() => {'students': [for (final s in students) s.toJson()], 'batches': [for (final b in batches) b.toJson()]};
  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
        students: [for (final s in (j['students'] as List? ?? const [])) Profile.fromJson(Map<String, dynamic>.from(s as Map))],
        batches: [for (final b in (j['batches'] as List? ?? const [])) _BatchLite.fromJson(Map<String, dynamic>.from(b as Map))],
      );
}

const _steps = ['Choose Target', 'Upload File', 'Review & Send'];

class _DashedBorderPainter extends CustomPainter {
  final Color color;
  final double radius;
  const _DashedBorderPainter(this.color, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(1));
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 6), paint);
        d += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color || old.radius != radius;
}

class TutorTestPaperUploadScreen extends HookConsumerWidget {
  const TutorTestPaperUploadScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final step = useState(1);
    final searchQuery = useState('');
    final target = useState(_Target.student);
    final selectedStudent = useState('');
    final selectedBatch = useState('');
    final title = useState('');
    final description = useState('');
    final testDate = useState(getTodayIST());
    final testType = useState(_TestType.hometest);
    final file = useState<PickedFile?>(null);
    final uploading = useState(false);

    final data = useAsyncData<_Data>(
      () async {
        final links = await supabase.from('batch_tutors').select('batch_id, batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid);
        final batches = <_BatchLite>[
          for (final l in links)
            if (l['batches'] is Map && ((l['batches'] as Map)['is_active'] as bool? ?? false)) _BatchLite.fromJson(Map<String, dynamic>.from(l['batches'] as Map)),
        ];
        // "One Student" targets this tutor's own students, not every student in the school.
        var students = <Map<String, dynamic>>[];
        try {
          final batchIds = links.map((l) => (l['batch_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
          if (batchIds.isNotEmpty) {
            final enrolled = await supabase.from('enrollments').select('student_id').inFilter('batch_id', batchIds).eq('is_active', true);
            final ids = enrolled.map((e) => (e['student_id'] ?? '').toString()).where((id) => id.isNotEmpty).toSet().toList();
            if (ids.isNotEmpty) students = await supabase.from('profiles').select('id, full_name, email, role').inFilter('id', ids).eq('role', 'student').order('full_name', ascending: true);
          }
        } catch (e) {
          toast.error('Failed to load students');
          rethrow;
        }
        return _Data(students: students.map(Profile.fromJson).toList(), batches: batches);
      },
      cacheKey: 'tutor-upload-targets:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final students = data.data?.students;

    final filtered = useMemoized(() {
      final q = searchQuery.value.toLowerCase();
      return (students ?? const <Profile>[]).where((s) => (s.fullName?.toLowerCase().contains(q) ?? false) || s.email.toLowerCase().contains(q)).toList();
    }, [students, searchQuery.value]);
    // Every student in the school is a candidate here; page the picker instead of mounting hundreds of rows.
    final studentRows = useWindowed(filtered);
    final student = students?.where((s) => s.id == selectedStudent.value).firstOrNull;
    final batch = data.data?.batches.where((b) => b.id == selectedBatch.value).firstOrNull;

    Future<void> handlePick() async {
      final picked = await pickDocument(allowedExtensions[FileEntityType.testPaper]!);
      if (picked == null) return;
      // Same rule as the Test Papers list screen; the picker's filter is advisory on some platforms.
      final v = validateFile(picked, FileEntityType.testPaper);
      if (!v.valid) {
        toast.error(v.error ?? 'This file cannot be uploaded');
        return;
      }
      file.value = picked;
      if (title.value.isEmpty) title.value = picked.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    }

    Future<void> handleSend() async {
      final targetId = target.value == _Target.batch ? selectedBatch.value : selectedStudent.value;
      if (targetId.isEmpty || title.value.isEmpty) {
        toast.error('Please complete all steps');
        return;
      }
      uploading.value = true;
      try {
        String? fileUrl;
        final f = file.value;
        if (f != null) {
          fileUrl = (await uploadFile(f, UploadEntityType.testPaper, subPath: target.value == _Target.batch ? 'batch' : 'individual', batchId: target.value == _Target.batch ? selectedBatch.value : null)).url;
        }
        await supabase.from('test_papers').insert({
          'student_id': target.value == _Target.batch ? null : selectedStudent.value,
          'batch_id': target.value == _Target.batch ? selectedBatch.value : null,
          'title': title.value,
          'description': description.value.isEmpty ? null : description.value,
          'file_url': fileUrl,
          'test_type': testType.value.name,
          'test_date': testDate.value,
          'uploaded_by': uid,
        }).select().single();
        // Backend route inserts in-app notifications AND sends push to every recipient.
        var notified = true;
        try {
          await api<Object?>('/api/notifications/send', body: {'title': 'New Test Assigned', 'message': 'Tutor has assigned a new test: ${title.value}', 'recipients': '${target.value.name}:$targetId', 'type': 'test', 'link': '/student/test-papers'});
        } catch (_) {
          notified = false;
        }
        if (!notified) {
          toast.info('Test assigned, but the notification could not be sent.');
        } else {
          toast.success(target.value == _Target.batch ? 'Test assigned to the whole batch!' : 'Test assigned and notification sent!');
        }
        if (context.mounted) context.go('/tutor/test-papers');
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to send test paper'));
      } finally {
        uploading.value = false;
      }
    }

    final cyan = isDark ? Palette.cyan[300]! : Palette.cyan[700]!;

    Widget pickRow({required Widget leading, required String title, required String subtitle, required bool selected, required VoidCallback onTap}) => RepaintBoundary(
          child: Tap(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: selected ? (isDark ? const Color.fromRGBO(6, 182, 212, 0.15) : Palette.cyan[50]) : c.surface,
              borderRadius: BorderRadius.circular(Radii.lg),
              border: Border.all(color: selected ? Palette.cyan[600]! : Colors.transparent, width: 2),
            ),
            child: Row(
              spacing: Spacing.md,
              children: [
                leading,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText(title, variant: TextVariant.label),
                      AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
                if (selected) Icon(LucideIcons.circleCheck, size: 20, color: Palette.cyan[600]),
              ],
            ),
          ),
          ),
        );

    final d = data.data;

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Assign New Test'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.xl),
              decoration: BoxDecoration(
                color: isDark ? c.card : Palette.cyan[50],
                border: Border.all(color: isDark ? c.cardBorder : Palette.cyan[100]!),
                borderRadius: BorderRadius.circular(Radii.xxl),
              ),
              child: const Column(
                spacing: Spacing.xs,
                children: [
                  AppText('Assign New Test', variant: TextVariant.title, textAlign: TextAlign.center),
                  AppText('Send a question paper to one student or a whole batch.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              spacing: Spacing.sm,
              children: [
                for (var i = 0; i < _steps.length; i++)
                  Expanded(
                    child: Builder(builder: (_) {
                      final n = i + 1;
                      final active = step.value >= n;
                      return Column(
                        spacing: 4,
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: active ? Palette.cyan[600]! : c.border, width: 2),
                              color: active ? (isDark ? const Color.fromRGBO(6, 182, 212, 0.2) : Palette.cyan[50]) : Colors.transparent,
                            ),
                            child: Center(child: AppText('$n', variant: TextVariant.small, color: active ? cyan : c.mutedForeground)),
                          ),
                          AppText(_steps[i], variant: TextVariant.small, color: active ? cyan : c.mutedForeground, textAlign: TextAlign.center),
                        ],
                      );
                    }),
                  ),
              ],
            ),
            if (data.loading && d == null)
              const SkeletonList(count: 4)
            else if (data.error != null && d == null)
              ErrorState(error: data.error, onRetry: data.refetch),
            if (d != null && step.value == 1)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Step 1: Choose Target'),
                    Segmented<_Target>(
                      value: target.value,
                      onChanged: (v) => target.value = v,
                      options: [const SegmentOption(value: _Target.student, label: 'One Student'), SegmentOption(value: _Target.batch, label: 'Whole Batch', count: d.batches.length)],
                    ),
                    if (target.value == _Target.batch)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Spacing.sm,
                          children: [
                            if (d.batches.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: Spacing.lg),
                                child: AppText('No active batches assigned to you.', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                              )
                            else
                              for (final b in d.batches)
                                pickRow(
                                  leading: Icon(LucideIcons.users, size: 22, color: Palette.cyan[600]),
                                  title: b.name,
                                  subtitle: b.subject,
                                  selected: selectedBatch.value == b.id,
                                  onTap: () {
                                    selectedBatch.value = b.id;
                                    step.value = 2;
                                  },
                                ),
                          ],
                        ),
                      ),
                    if (target.value == _Target.student)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: AppInput(
                          placeholder: 'Search by name or email...',
                          value: searchQuery.value,
                          onChanged: (v) => searchQuery.value = v,
                          left: Icon(LucideIcons.userPlus, size: 18, color: c.mutedForeground),
                        ),
                      ),
                    if (target.value == _Target.student)
                      Padding(
                        padding: const EdgeInsets.only(top: Spacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Spacing.sm,
                          children: [
                            if (filtered.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
                                child: AppText('No students found matching "${searchQuery.value}"', variant: TextVariant.caption, tone: TextTone.muted, textAlign: TextAlign.center),
                              )
                            else ...[
                              for (final s in studentRows.visible)
                                pickRow(
                                  leading: Avatar(name: s.fullName, email: s.email, size: 40),
                                  title: s.fullName ?? '',
                                  subtitle: s.email,
                                  selected: selectedStudent.value == s.id,
                                  onTap: () {
                                    selectedStudent.value = s.id;
                                    step.value = 2;
                                  },
                                ),
                              ShowMore(remaining: studentRows.remaining, pageSize: studentRows.pageSize, onTap: studentRows.showMore),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (step.value == 2)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    const CardHeader(title: 'Step 2: Upload Question Paper'),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 6,
                      children: [
                        const AppText('Select File (PDF) - Optional', variant: TextVariant.label),
                        Tap(
                          onTap: handlePick,
                          child: RepaintBoundary(
                            child: CustomPaint(
                            painter: _DashedBorderPainter(c.border, Radii.lg),
                            child: Container(
                              padding: const EdgeInsets.all(Spacing.xl),
                              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.lg)),
                              child: Column(
                                spacing: 6,
                                children: [
                                  if (file.value != null) Icon(LucideIcons.fileText, size: 28, color: Palette.cyan[600]) else Icon(LucideIcons.fileUp, size: 28, color: c.mutedForeground),
                                  AppText(file.value?.name ?? 'Click to upload', variant: TextVariant.label, textAlign: TextAlign.center),
                                  AppText(getFileLimitDescription(FileEntityType.testPaper), variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
                                ],
                              ),
                            ),
                          ),
                          ),
                        ),
                      ],
                    ),
                    AppInput(label: 'Test Title', placeholder: 'e.g. Mathematics Chapter 1 Test', value: title.value, onChanged: (v) => title.value = v, required: true),
                    AppInput(label: 'Description', placeholder: 'Optional instructions', value: description.value, onChanged: (v) => description.value = v, multiline: true),
                    // Past dates are allowed: marks entry only loads papers dated today or earlier.
                    DateField(label: 'Test Date', value: testDate.value, onChanged: (v) => testDate.value = v),
                    AppSelect<_TestType>(
                      label: 'Test Type',
                      value: testType.value,
                      options: const [
                        SelectOption(value: _TestType.hometest, label: 'Home Test (student submits answer)'),
                        SelectOption(value: _TestType.tuition, label: 'Tuition Test (in-class, no submit)'),
                      ],
                      onChanged: (v) => testType.value = v,
                    ),
                    AppButton(title: 'Next Step', onPressed: () => step.value = 3, disabled: title.value.isEmpty, color: Palette.cyan[600]),
                    AppButton(title: 'Back to Target Selection', variant: ButtonVariant.ghost, onPressed: () => step.value = 1),
                  ],
                ),
              ),
            if (step.value == 3)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const CardHeader(title: 'Step 3: Review & Send'),
                    KeyValue(label: target.value == _Target.batch ? 'Batch' : 'Student', value: target.value == _Target.batch ? '${batch?.name ?? '—'} (all students)' : student?.fullName ?? student?.email ?? '—'),
                    KeyValue(label: 'Test Title', value: title.value),
                    KeyValue(label: 'File', value: file.value?.name ?? 'No file attached', valueTone: file.value != null ? TextTone.defaultTone : TextTone.muted),
                    KeyValue(label: 'Date', value: testDate.value),
                    KeyValue(label: 'Type', value: testType.value == _TestType.tuition ? 'Tuition Test' : 'Home Test'),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Expanded(child: AppButton(title: 'Back', variant: ButtonVariant.outline, onPressed: () => step.value = 2)),
                          Expanded(
                            child: AppButton(
                              title: uploading.value ? 'Sending...' : 'Send Now',
                              onPressed: handleSend,
                              loading: uploading.value,
                              icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
                              color: Palette.cyan[600],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: AppText(
                        '${target.value == _Target.batch ? 'Every student in the batch' : 'The student'} will receive an immediate notification about this test.',
                        variant: TextVariant.small,
                        tone: TextTone.muted,
                        textAlign: TextAlign.center,
                      ),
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
