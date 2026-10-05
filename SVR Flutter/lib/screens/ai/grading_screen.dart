import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../models/models.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';
import 'ai_widgets.dart';

typedef _Exam = ({String id, String name, String? description, String batchId, String batchName, String date, int total});
typedef _Student = ({String id, String name});

class _Mark {
  final int score;
  final String? remarks, sheetUrl, sheetName;
  final Object? photos;
  const _Mark(this.score, this.remarks, this.sheetUrl, this.sheetName, this.photos);
}

class _Roster {
  final String examId;
  final List<_Student> students;
  final Map<String, _Mark> marks;
  /// studentId -> uploaded answer script (test_submissions) of the exam's linked test paper.
  final Map<String, ({String id, String name})> submissions;
  const _Roster(this.examId, this.students, this.marks, this.submissions);
}

/// T2 AI-assisted grading: photos of a student's script -> per-question suggested marks -> tutor adjusts and
/// approves -> saved through /api/tutor/marks. "Next student" keeps the exam and marking scheme for batch work.
class AiGradingScreen extends HookConsumerWidget {
  const AiGradingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final isAdmin = ref.watch(roleProvider) == UserRole.admin;

    final examId = useState<String?>(null);
    final studentId = useState<String?>(null);
    final photos = useState<List<AiPhoto>>(const []);
    final useSubmission = useState(true);
    final scheme = useTextEditingController();
    final remark = useTextEditingController();
    final result = useState<GradingResult?>(null);
    final awarded = useState<List<GradedQuestion>>(const []);
    final busy = useState<String?>(null); // 'grade' | 'save'
    final unavailable = useState(false);

    final exams = useAsyncData<List<_Exam>>(
      () async {
        var q = supabase.from('exams').select('id, name, description, batch_id, exam_date, total_marks');
        if (!isAdmin) {
          final ids = [for (final l in await tutorBatchLinkRows(uid)) '${l['batch_id']}'];
          if (ids.isEmpty) return const [];
          q = q.inFilter('batch_id', ids);
        }
        final rows = await q.lte('exam_date', addDaysIST(1)).order('exam_date', ascending: false).limit(100);
        final batchIds = {for (final r in rows) '${r['batch_id']}'}.toList();
        final batches = batchIds.isEmpty ? const <Map<String, dynamic>>[] : await supabase.from('batches').select('id, name').inFilter('id', batchIds);
        final names = {for (final b in batches) '${b['id']}': '${b['name'] ?? ''}'};
        return [
          for (final r in rows)
            (
              id: '${r['id']}',
              name: '${r['name'] ?? 'Exam'}',
              description: r['description'] as String?,
              batchId: '${r['batch_id']}',
              batchName: names['${r['batch_id']}'] ?? '',
              date: '${r['exam_date'] ?? ''}',
              total: (r['total_marks'] as num?)?.toInt() ?? 100,
            ),
        ];
      },
      keys: [uid, isAdmin],
    );
    final exam = exams.data?.where((e) => e.id == examId.value).firstOrNull;

    final roster = useAsyncData<_Roster?>(
      () async {
        final e = exam;
        if (e == null) return null;
        final enr = await supabase.from('enrollments').select('student_id').eq('batch_id', e.batchId).eq('is_active', true).limit(500);
        final ids = [for (final r in enr) '${r['student_id']}'];
        if (ids.isEmpty) return _Roster(e.id, const [], const {}, const {});
        final results = await Future.wait([
          supabase.from('profiles').select('id, full_name, email').inFilter('id', ids),
          supabase.from('marks').select('student_id, score, remarks, marksheet_url, marksheet_file_name, marksheet_photos').eq('exam_id', e.id),
        ]);
        final tp = linkedTestPaperId(e.description, e.name);
        final subs = <String, ({String id, String name})>{};
        if (tp != null) {
          try {
            for (final s in await supabase.from('test_submissions').select('id, student_id, file_name').eq('test_paper_id', tp).limit(500)) {
              subs['${s['student_id']}'] = (id: '${s['id']}', name: '${s['file_name'] ?? 'Answer script'}');
            }
          } catch (_) {}
        }
        final students = [
          for (final p in results[0]) (id: '${p['id']}', name: ((p['full_name'] as String?)?.trim().isNotEmpty ?? false) ? (p['full_name'] as String).trim() : '${p['email'] ?? 'Student'}'),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return _Roster(e.id, students, {
          for (final m in results[1]) '${m['student_id']}': _Mark((m['score'] as num?)?.toInt() ?? 0, m['remarks'] as String?, m['marksheet_url'] as String?, m['marksheet_file_name'] as String?, m['marksheet_photos']),
        }, subs);
      },
      keys: [examId.value, exam != null],
      enabled: exam != null,
    );
    // A roster still loaded for the previously chosen exam is never shown or graded against.
    final r = roster.data?.examId == examId.value ? roster.data : null;
    final student = r?.students.where((s) => s.id == studentId.value).firstOrNull;
    final submission = student == null ? null : r?.submissions[student.id];

    void clearStudentWork() {
      photos.value = const [];
      result.value = null;
      awarded.value = const [];
      remark.clear();
      useSubmission.value = true;
    }

    Future<void> pickScheme() async {
      final scheme0 = await showAppSheet<String>(context, title: 'Use a saved AI paper', subtitle: 'Its answer key becomes the marking scheme', scroll: false, builder: (_) => const _SavedPaperPicker());
      if (scheme0 != null) scheme.text = scheme0;
    }

    Future<void> grade() async {
      final e = exam, s = student;
      if (e == null || s == null) return;
      final withSub = submission != null && useSubmission.value;
      if (photos.value.isEmpty && !withSub) return toast.error('Add 1 to 6 photos of the answer script');
      busy.value = 'grade';
      unavailable.value = false;
      try {
        final res = await aiPost('/api/ai/grade-script', {
          'examId': e.id,
          'studentId': s.id,
          'images': [for (final p in photos.value) p.base64],
          if (withSub) 'submissionId': submission.id,
          'scheme': scheme.text.trim(),
        });
        if (!context.mounted) return;
        final g = GradingResult.fromJson(Map<String, dynamic>.from(res['result'] as Map));
        result.value = g;
        awarded.value = g.questions;
        if (remark.text.trim().isEmpty) remark.text = g.summary;
        haptics.successPattern();
      } catch (err) {
        if (!context.mounted) return;
        unavailable.value = isAiUnavailable(err);
        toast.error(aiErrorText(err));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> approve() async {
      final e = exam, s = student, rs = r;
      if (e == null || s == null || rs == null || result.value == null) return;
      final total = gradingTotal(awarded.value);
      final score = toMarkScore(total, e.total);
      final existing = rs.marks[s.id];
      if (existing != null && !await confirm(context, '${s.name} already has ${existing.score}/${e.total}. Replace it with $score/${e.total}?', title: 'Replace mark', confirmLabel: 'Replace')) return;
      busy.value = 'save';
      try {
        await api<Map<String, dynamic>>('/api/tutor/marks', body: {
          'examId': e.id,
          'marks': [
            {
              'studentId': s.id,
              'score': score,
              'remarks': remark.text.trim().isEmpty ? null : remark.text.trim(),
              // The route rewrites these columns: keep an existing marksheet.
              'marksheetUrl': existing?.sheetUrl,
              'marksheetFileName': existing?.sheetName,
              'marksheetPhotos': existing?.photos,
            },
          ],
        });
        if (!context.mounted) return;
        haptics.successPattern();
        toast.success('Saved $score/${e.total} for ${s.name}', score != total ? 'Marks are whole numbers: ${fmtMarks(total)} was rounded.' : null);
        await roster.refetch();
        if (!context.mounted) return;
        // Batch mode: jump to the next student without a mark.
        final next = roster.data?.students.where((x) => x.id != s.id && !(roster.data?.marks.containsKey(x.id) ?? false)).firstOrNull;
        clearStudentWork();
        studentId.value = next?.id;
        if (next == null) toast.info('Every student in this exam has a mark');
      } catch (err) {
        toast.error(errorMessage(err, 'Could not save the mark'));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    final g = result.value;
    final working = busy.value != null;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'AI Grading'),
      body: AppScreen(
        onRefresh: () => Future.wait([exams.refresh(), if (exam != null) roster.refresh()]),
        refreshing: exams.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            if (exams.data == null && exams.loading)
              const SkeletonCard()
            else if (exams.data == null && exams.error != null)
              ErrorState(error: exams.error, onRetry: exams.refetch)
            else if ((exams.data ?? const []).isEmpty)
              EmptyState(title: 'No exams yet', description: 'Create an exam for your batch in Marks first, then grade scripts here.', icon: Icon(LucideIcons.clipboardList, size: 26, color: c.mutedForeground))
            else
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    AppSelect<String>(
                      label: 'Exam',
                      value: examId.value,
                      placeholder: 'Choose an exam',
                      searchable: (exams.data?.length ?? 0) > 8,
                      options: [for (final e in exams.data!) SelectOption(value: e.id, label: e.name, description: '${e.batchName} · ${formatDisplayDate(e.date)} · out of ${e.total}')],
                      onChanged: working
                          ? (_) {}
                          : (v) {
                              examId.value = v;
                              studentId.value = null;
                              clearStudentWork();
                            },
                    ),
                    if (exam != null && r != null && r.students.isNotEmpty)
                      AppSelect<String>(
                        label: 'Student',
                        value: studentId.value,
                        placeholder: 'Choose a student',
                        searchable: r.students.length > 8,
                        options: [
                          for (final s in r.students)
                            SelectOption(value: s.id, label: s.name, description: [if (r.marks[s.id] != null) 'Marked ${r.marks[s.id]!.score}/${exam.total}' else 'Not marked', if (r.submissions[s.id] != null) 'script uploaded'].join(' · ')),
                        ],
                        onChanged: working
                            ? (_) {}
                            : (v) {
                                studentId.value = v;
                                clearStudentWork();
                              },
                      ),
                    if (exam != null && r != null)
                      AppText('${r.marks.length} of ${r.students.length} students marked', variant: TextVariant.small, tone: TextTone.muted),
                    if (exam != null && r == null && roster.loading) const LinearProgressIndicator(minHeight: 2),
                    if (exam != null && roster.error != null && r == null) ErrorState(error: roster.error, onRetry: roster.refetch),
                    if (exam != null && r != null && r.students.isEmpty) const AppText('No active students in this batch.', variant: TextVariant.caption, tone: TextTone.muted),
                  ],
                ),
              ),
            if (unavailable.value) AiUnavailableState(onRetry: () => unavailable.value = false),
            if (student != null && exam != null)
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    CardHeader(title: student.name, subtitle: '${exam.name} · out of ${exam.total}'),
                    if (submission != null)
                      CheckboxListTile(
                        value: useSubmission.value,
                        onChanged: working ? null : (v) => useSubmission.value = v ?? false,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: AppText('Use the uploaded script (${submission.name})', variant: TextVariant.body, maxLines: 2),
                      ),
                    const FieldLabel('Photos of the answer script (1-6 pages)'),
                    AiPhotoStrip(
                      photos: photos.value,
                      max: 6 - (submission != null && useSubmission.value ? 1 : 0),
                      addLabel: 'Add page ${photos.value.length + 1}',
                      onAdd: working
                          ? null
                          : () async {
                              final p = await pickAiPhoto(context, maxSide: 1400);
                              if (p != null) photos.value = [...photos.value, p];
                            },
                      onRemove: (i) => photos.value = [...photos.value]..removeAt(i),
                    ),
                    AppInput(label: 'Marking scheme / answer key (optional)', controller: scheme, multiline: true, minLines: 3, placeholder: 'Q1 (2m): ... Paste the key, or pick a saved AI paper.'),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AppButton(title: 'Use a saved AI paper', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: working ? null : pickScheme, icon: Icon(LucideIcons.fileStack, size: 14, color: c.foreground)),
                    ),
                    AppButton(
                      title: busy.value == 'grade' ? 'Reading the script… (up to a minute)' : (g == null ? 'Grade with AI' : 'Grade again'),
                      loading: busy.value == 'grade',
                      fullWidth: true,
                      variant: g == null ? ButtonVariant.primary : ButtonVariant.outline,
                      onPressed: working ? null : grade,
                      icon: Icon(LucideIcons.sparkles, size: 16, color: g == null ? Palette.white : c.foreground),
                    ),
                  ],
                ),
              ),
            if (g != null && exam != null && student != null)
              GradingResultCard(
                result: g,
                questions: awarded.value,
                examTotal: exam.total,
                remark: remark,
                saving: busy.value == 'save',
                onChanged: (i, v) => awarded.value = [for (var k = 0; k < awarded.value.length; k++) k == i ? awarded.value[k].withAwarded(v) : awarded.value[k]],
                onApprove: working ? null : approve,
              ),
          ],
        ),
      ),
    );
  }
}

/// Lists the tutor's saved AI papers; pops the chosen one's answer key as scheme text.
class _SavedPaperPicker extends HookConsumerWidget {
  const _SavedPaperPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(userIdProvider) ?? '';
    final c = ref.watch(colorsProvider);
    final data = useAsyncData<List<({String title, Paper paper})>>(
      () async {
        final rows = await supabase.from('ai_generated_papers').select('title, paper').eq('created_by', uid).order('created_at', ascending: false).limit(30);
        return [for (final r in rows) (title: '${r['title'] ?? 'Paper'}', paper: Paper.fromJson(Map<String, dynamic>.from(r['paper'] as Map? ?? const {})))];
      },
      keys: [uid],
    );
    if (data.loading && data.data == null) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: LoadingState());
    if (data.error != null && data.data == null) {
      return isMissingSchema(data.error) ? SetupNeededState(migration: '20261006_ai.sql', feature: 'Saved papers', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch);
    }
    final list = data.data ?? const [];
    if (list.isEmpty) return EmptyState(title: 'No saved papers', description: 'Save a paper in the AI Paper Generator to reuse its answer key here.', icon: Icon(LucideIcons.fileStack, size: 26, color: c.mutedForeground));
    return ListView.builder(
      shrinkWrap: true,
      itemCount: list.length,
      itemBuilder: (_, i) => ListRow(
        title: list[i].title,
        subtitle: '${fmtMarks(list[i].paper.total)} marks · ${list[i].paper.questionCount} questions',
        onTap: () => Navigator.of(context).pop(paperSchemeText(list[i].paper)),
      ),
    );
  }
}
