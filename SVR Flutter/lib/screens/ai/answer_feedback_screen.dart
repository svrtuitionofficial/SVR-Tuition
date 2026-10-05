import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../auth/roles.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/file_validation.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../lib/upload.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';
import 'ai_widgets.dart';

const _limit = 15;
const _migration = '20261006_ai.sql';

class _Check {
  final String id, subject, chapter, question, createdAt;
  final AnswerFeedback result;
  const _Check({required this.id, required this.subject, required this.chapter, required this.question, required this.createdAt, required this.result});
  factory _Check.fromJson(Map<String, dynamic> j) => _Check(
        id: '${j['id'] ?? ''}',
        subject: '${j['subject'] ?? ''}',
        chapter: '${j['chapter'] ?? ''}',
        question: '${j['question'] ?? ''}',
        createdAt: '${j['created_at'] ?? ''}',
        result: AnswerFeedback.fromJson(Map<String, dynamic>.from(j['result'] is Map ? j['result'] as Map : const {})),
      );
  Map<String, dynamic> toJson() => {'id': id, 'subject': subject, 'chapter': chapter, 'question': question, 'created_at': createdAt, 'result': _resultJson(result)};
}

Map<String, dynamic> _resultJson(AnswerFeedback r) => {
      'estimatedMarks': r.estimatedMarks,
      'maxMarks': r.maxMarks,
      'verdict': r.verdict,
      'whatWasGood': r.whatWasGood,
      'missingSteps': r.missingSteps,
      'mistakes': r.mistakes,
      'tips': r.tips,
      'modelAnswerOutline': r.modelAnswerOutline,
      'readable': r.readable,
    };

class _Data {
  final List<({String id, String name, String subject})> batches;
  final List<_Check> history;
  final Object? historyError;
  const _Data(this.batches, this.history, this.historyError);
  Map<String, dynamic> toJson() => {
        'batches': [for (final b in batches) {'id': b.id, 'name': b.name, 'subject': b.subject}],
        'history': [for (final h in history) h.toJson()],
      };
  factory _Data.fromJson(Object? json) {
    final j = Map<String, dynamic>.from(json as Map);
    return _Data(
      [for (final b in (j['batches'] as List? ?? const [])) (id: '${(b as Map)['id']}', name: '${b['name']}', subject: '${b['subject']}')],
      [for (final h in (j['history'] as List? ?? const [])) _Check.fromJson(Map<String, dynamic>.from(h as Map))],
      null,
    );
  }
}

/// S6 AI Answer Check: the student photographs a written answer and gets an estimated mark with what to fix.
class AiAnswerFeedbackScreen extends HookConsumerWidget {
  const AiAnswerFeedbackScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';

    final subject = useTextEditingController();
    useValueListenable(subject); // subject chips show the current pick
    final chapter = useTextEditingController();
    final question = useTextEditingController();
    final maxMarks = useTextEditingController();
    final questionPhoto = useState<AiPhoto?>(null);
    final answerPhotos = useState<List<AiPhoto>>(const []);
    final busy = useState(false);
    final result = useState<({AnswerFeedback r, String question})?>(null);
    final unavailable = useState(false);
    final remaining = useState<int?>(null);

    final data = useAsyncData<_Data>(
      () async {
        final enr = await studentEnrollmentRows(uid);
        final ids = [for (final e in enr) '${e['batch_id']}'];
        final batches = ids.isEmpty ? const <Map<String, dynamic>>[] : await supabase.from('batches').select('id, name, subject').inFilter('id', ids);
        List<_Check> history = const [];
        Object? historyError;
        try {
          final rows = await supabase.from('ai_answer_feedback').select('id, subject, chapter, question, result, created_at').eq('student_id', uid).order('created_at', ascending: false).limit(30);
          history = rows.map(_Check.fromJson).toList();
        } catch (e) {
          historyError = e;
        }
        return _Data([for (final b in batches) (id: '${b['id']}', name: '${b['name'] ?? ''}', subject: '${b['subject'] ?? ''}')], history, historyError);
      },
      cacheKey: 'ai-answer-checks:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: _Data.fromJson,
    );
    final d = data.data;
    final usedToday = useMemoized(() {
      final today = getTodayIST();
      return (d?.history ?? const <_Check>[]).where((h) => h.createdAt.isNotEmpty && formatDateIST(h.createdAt) == today).length;
    }, [d]);
    final left = remaining.value ?? (_limit - usedToday).clamp(0, _limit);
    final subjects = useMemoized(() => {for (final b in d?.batches ?? const <({String id, String name, String subject})>[]) if (b.subject.trim().isNotEmpty) b.subject.trim()}.toList(), [d]);

    Future<void> addAnswer() async {
      final p = await pickAiPhoto(context);
      if (p != null) answerPhotos.value = [...answerPhotos.value, p];
    }

    Future<void> addQuestion() async {
      final p = await pickAiPhoto(context);
      if (p != null) questionPhoto.value = p;
    }

    Future<void> check() async {
      if (answerPhotos.value.isEmpty) {
        toast.error('Add a photo of your written answer');
        return;
      }
      if (question.text.trim().length < 5 && questionPhoto.value == null) {
        toast.error('Type the question or add a photo of it');
        return;
      }
      final mm = double.tryParse(maxMarks.text.trim());
      if (maxMarks.text.trim().isNotEmpty && (mm == null || mm <= 0 || mm > 100)) {
        toast.error('Max marks must be between 0.5 and 100');
        return;
      }
      FocusScope.of(context).unfocus();
      busy.value = true;
      unavailable.value = false;
      try {
        final res = await aiPost('/api/ai/answer-feedback', {
          'subject': subject.text.trim(),
          'chapter': chapter.text.trim(),
          'question': question.text.trim(),
          'questionImage': questionPhoto.value?.base64,
          'answerImages': [for (final p in answerPhotos.value) p.base64],
          'maxMarks': ?mm,
        });
        if (!context.mounted) return;
        final r = AnswerFeedback.fromJson(Map<String, dynamic>.from(res['result'] as Map));
        result.value = (r: r, question: question.text.trim());
        remaining.value = (res['remaining'] as num?)?.toInt();
        haptics.successPattern();
        final id = res['id'];
        if (id != null) {
          data.setData((prev) => prev == null
              ? prev
              : _Data(prev.batches, [
                  _Check(id: '$id', subject: subject.text.trim(), chapter: chapter.text.trim(), question: question.text.trim(), createdAt: DateTime.now().toUtc().toIso8601String(), result: r),
                  ...prev.history,
                ], prev.historyError));
        }
      } catch (e) {
        if (!context.mounted) return;
        if (isAiUnavailable(e)) unavailable.value = true;
        if (e is ApiError && e.status == 429) remaining.value = 0;
        toast.error(aiErrorText(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    void reset() {
      result.value = null;
      question.clear();
      maxMarks.clear();
      questionPhoto.value = null;
      answerPhotos.value = const [];
    }

    Future<void> askTutor(AnswerFeedback r, String q, AiPhoto? photo, {required String subj, required String chap}) => showAppSheet<void>(
          context,
          title: 'Ask my tutor',
          subtitle: 'Sends a doubt with the AI feedback to your tutor',
          builder: (_) => _AskTutorSheet(batches: d?.batches ?? const [], text: r.doubtText(q), subject: subj, chapter: chap, photo: photo),
        );

    final shown = result.value;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'AI Answer Check'),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppCard(
              child: Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                    child: Icon(LucideIcons.scanText, color: c.primary, size: 22),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppText('Check my answer', variant: TextVariant.heading),
                        AppText('Photograph your written answer to get an estimated mark and what to fix.', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Align(alignment: Alignment.centerLeft, child: AppBadge(label: '$left of $_limit checks left today', tone: left == 0 ? BadgeTone.destructive : left <= 3 ? BadgeTone.warning : BadgeTone.info)),
            if (unavailable.value) AiUnavailableState(onRetry: () => unavailable.value = false),
            if (shown != null) ...[
              AnswerFeedbackCard(
                result: shown.r,
                onAskTutor: () => askTutor(shown.r, shown.question, answerPhotos.value.firstOrNull, subj: subject.text.trim(), chap: chapter.text.trim()),
                onAgain: reset,
              ),
            ] else
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    AppInput(label: 'Subject', controller: subject, placeholder: 'e.g. Maths'),
                    if (subjects.isNotEmpty)
                      Wrap(spacing: 6, runSpacing: 6, children: [for (final s in subjects) AppChip(label: s, selected: subject.text == s, onTap: () => subject.text = s)]),
                    AppInput(label: 'Chapter', controller: chapter, placeholder: 'e.g. Quadratic Equations'),
                    AppInput(label: 'Question', controller: question, multiline: true, minLines: 2, placeholder: 'Type the question, or add a photo of it below'),
                    const FieldLabel('Question photo (optional)'),
                    AiPhotoStrip(
                      photos: [?questionPhoto.value],
                      max: 1,
                      addLabel: 'Add question',
                      onAdd: busy.value ? null : addQuestion,
                      onRemove: (_) => questionPhoto.value = null,
                    ),
                    const FieldLabel('Your written answer', required: true),
                    AiPhotoStrip(
                      photos: answerPhotos.value,
                      max: 2,
                      addLabel: answerPhotos.value.isEmpty ? 'Add answer' : 'Add page 2',
                      onAdd: busy.value ? null : addAnswer,
                      onRemove: (i) => answerPhotos.value = [...answerPhotos.value]..removeAt(i),
                    ),
                    AppInput(
                      label: 'Max marks (optional)',
                      controller: maxMarks,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                      placeholder: 'e.g. 3',
                    ),
                    AppButton(
                      title: busy.value ? 'Checking… (up to a minute)' : 'Check my answer',
                      onPressed: busy.value || left == 0 ? null : check,
                      loading: busy.value,
                      fullWidth: true,
                      icon: const Icon(LucideIcons.sparkles, size: 16, color: Palette.white),
                    ),
                    const AiDisclaimer('An AI estimate to help you practise, not your official mark. Your tutor decides the real marks.'),
                  ],
                ),
              ),
            const SectionHeader(title: 'Past checks'),
            if (d == null && data.loading)
              const SkeletonList(count: 3)
            else if (d == null && data.error != null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else if (d?.historyError != null && isMissingSchema(d!.historyError))
              SetupNeededState(migration: _migration, feature: 'Answer check history', onRetry: data.refetch)
            else if ((d?.history ?? const []).isEmpty)
              EmptyState(title: 'No checks yet', description: 'Your checked answers appear here.', icon: Icon(LucideIcons.history, size: 26, color: c.mutedForeground))
            else
              AppCard(
                padded: false,
                child: Column(
                  children: [
                    for (final h in d!.history)
                      ListRow(
                        key: ValueKey(h.id),
                        title: h.question.isNotEmpty ? h.question : (h.chapter.isNotEmpty ? h.chapter : 'Answer check'),
                        subtitle: [if (h.subject.isNotEmpty) h.subject, if (h.createdAt.isNotEmpty) formatRelativeTime(h.createdAt)].join(' · '),
                        right: AppBadge(label: '${fmtMarks(h.result.estimatedMarks)}/${fmtMarks(h.result.maxMarks)}', tone: aiScoreTone(h.result.percent)),
                        onTap: () => showAppSheet<void>(
                          context,
                          title: h.question.isNotEmpty ? 'Answer check' : (h.chapter.isNotEmpty ? h.chapter : 'Answer check'),
                          subtitle: [if (h.subject.isNotEmpty) h.subject, if (h.createdAt.isNotEmpty) formatDateTime(h.createdAt)].join(' · '),
                          builder: (ctx) => AnswerFeedbackCard(
                            result: h.result,
                            question: h.question,
                            onAskTutor: () {
                              Navigator.of(ctx).pop();
                              askTutor(h.result, h.question, null, subj: h.subject, chap: h.chapter);
                            },
                          ),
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

/// Opens a Doubt Desk doubt prefilled with the question and the AI feedback (and the answer photo when there is one).
class _AskTutorSheet extends HookConsumerWidget {
  final List<({String id, String name, String subject})> batches;
  final String text, subject, chapter;
  final AiPhoto? photo;
  const _AskTutorSheet({required this.batches, required this.text, required this.subject, required this.chapter, required this.photo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider);
    final batchId = useState(batches.where((b) => b.subject.toLowerCase() == subject.toLowerCase()).firstOrNull?.id ?? batches.firstOrNull?.id ?? '');
    final body = useTextEditingController(text: text);
    final attach = useState(photo != null);
    final saving = useState(false);

    Future<void> send() async {
      if (batchId.value.isEmpty) {
        toast.error('You are not enrolled in any batch yet');
        return;
      }
      if (body.text.trim().length < 5) {
        toast.error('Describe your doubt in a few words');
        return;
      }
      final restricted = chatRestriction(profile);
      if (restricted != null) {
        toast.error(restricted);
        return;
      }
      final uid = profile?.id ?? '';
      saving.value = true;
      try {
        final p = attach.value ? photo : null;
        final upload = p == null
            ? null
            : await uploadFile(PickedFile(uri: p.path, name: p.name.toLowerCase().endsWith('.jpg') || p.name.toLowerCase().endsWith('.jpeg') ? p.name : '${p.name}.jpg', size: p.bytes.length, mimeType: 'image/jpeg'), UploadEntityType.chatAttachment, subPath: 'doubts/$uid');
        final created = await supabase.from('doubts').insert({
          'student_id': uid,
          'batch_id': batchId.value,
          'subject': subject.isEmpty ? (batches.where((b) => b.id == batchId.value).firstOrNull?.subject) : subject,
          'chapter': chapter.isEmpty ? null : chapter,
          'question': body.text.trim(),
          'attachment_url': upload?.url,
          'attachment_name': upload?.fileName,
        }).select('id').single();
        toast.success('Doubt sent to your tutor');
        if (!context.mounted) return;
        final router = GoRouter.of(context);
        Navigator.of(context).pop();
        unawaited(router.push('/student/doubts/${created['id']}'));
      } on UploadCancelledError {
        return;
      } catch (e) {
        toast.error(errorMessage(e, 'Could not send the doubt'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (batches.length > 1)
            AppSelect<String>(
              label: 'Batch',
              value: batchId.value,
              options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')],
              onChanged: (v) => batchId.value = v,
            ),
          AppInput(label: 'Your doubt', controller: body, multiline: true, minLines: 4),
          if (photo != null)
            CheckboxListTile(
              value: attach.value,
              onChanged: saving.value ? null : (v) => attach.value = v ?? false,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const AppText('Attach my answer photo', variant: TextVariant.body),
            ),
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value)),
              Expanded(child: AppButton(title: saving.value ? 'Sending…' : 'Send to tutor', onPressed: saving.value ? null : send, loading: saving.value)),
            ],
          ),
        ],
      ),
    );
  }
}
