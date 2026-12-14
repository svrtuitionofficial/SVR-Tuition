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
  const _Check({
    required this.id,
    required this.subject,
    required this.chapter,
    required this.question,
    required this.createdAt,
    required this.result,
  });

  factory _Check.fromJson(Map<String, dynamic> j) => _Check(
        id: '${j['id'] ?? ''}',
        subject: '${j['subject'] ?? ''}',
        chapter: '${j['chapter'] ?? ''}',
        question: '${j['question'] ?? ''}',
        createdAt: '${j['created_at'] ?? ''}',
        result: AnswerFeedback.fromJson(
          Map<String, dynamic>.from(j['result'] is Map ? j['result'] as Map : const {}),
        ),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'subject': subject,
        'chapter': chapter,
        'question': question,
        'created_at': createdAt,
        'result': _resultJson(result),
      };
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
      [
        for (final b in (j['batches'] as List? ?? const []))
          (id: '${(b as Map)['id']}', name: '${b['name']}', subject: '${b['subject']}')
      ],
      [
        for (final h in (j['history'] as List? ?? const []))
          _Check.fromJson(Map<String, dynamic>.from(h as Map))
      ],
      null,
    );
  }
}

/// S6 AI Answer Check: completely redesigned production-grade mobile UI.
/// Features an executive multimodal scanner hero, clear step-based visual flow,
/// high-impact handwritten answer capture station, and polished check history cards.
class AiAnswerFeedbackScreen extends HookConsumerWidget {
  const AiAnswerFeedbackScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';

    final subject = useTextEditingController();
    final chapter = useTextEditingController();
    final question = useTextEditingController();
    final maxMarks = useTextEditingController();

    final showAllHistory = useState(false);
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
        final batches = ids.isEmpty
            ? const <Map<String, dynamic>>[]
            : await supabase.from('batches').select('id, name, subject').inFilter('id', ids);
        List<_Check> history = const [];
        Object? historyError;
        try {
          final rows = await supabase
              .from('ai_answer_feedback')
              .select('id, subject, chapter, question, result, created_at')
              .eq('student_id', uid)
              .order('created_at', ascending: false)
              .limit(30);
          history = rows.map(_Check.fromJson).toList();
        } catch (e) {
          historyError = e;
        }
        return _Data(
          [for (final b in batches) (id: '${b['id']}', name: '${b['name'] ?? ''}', subject: '${b['subject'] ?? ''}')],
          history,
          historyError,
        );
      },
      cacheKey: 'ai-answer-checks:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: _Data.fromJson,
    );

    final d = data.data;
    final usedToday = useMemoized(() {
      final today = getTodayIST();
      return (d?.history ?? const <_Check>[])
          .where((h) => h.createdAt.isNotEmpty && formatDateIST(h.createdAt) == today)
          .length;
    }, [d]);

    final left = remaining.value ?? (_limit - usedToday).clamp(0, _limit);
    final subjects = useMemoized(
      () => {
        for (final b in d?.batches ?? const <({String id, String name, String subject})>[])
          if (b.subject.trim().isNotEmpty) b.subject.trim()
      }.toList(),
      [d],
    );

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
              : _Data(
                  prev.batches,
                  [
                    _Check(
                      id: '$id',
                      subject: subject.text.trim(),
                      chapter: chapter.text.trim(),
                      question: question.text.trim(),
                      createdAt: DateTime.now().toUtc().toIso8601String(),
                      result: r,
                    ),
                    ...prev.history,
                  ],
                  prev.historyError,
                ));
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

    Future<void> askTutor(AnswerFeedback r, String q, AiPhoto? photo, {required String subj, required String chap}) =>
        showAppSheet<void>(
          context,
          title: 'Ask my tutor',
          subtitle: 'Sends a doubt with the AI feedback to your tutor',
          builder: (_) => _AskTutorSheet(
            batches: d?.batches ?? const [],
            text: r.doubtText(q),
            subject: subj,
            chapter: chap,
            photo: photo,
          ),
        );

    final shown = result.value;

    return Scaffold(
      appBar: stackAppBar(context, ref, 'AI Answer Check'),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            // 1. Executive Multimodal AI Hero Card
            Reveal(
              delay: 40,
              child: _ScannerHeroCard(
                isDark: isDark,
                left: left,
                limit: _limit,
              ),
            ),

            if (unavailable.value)
              AiUnavailableState(onRetry: () => unavailable.value = false),

            // 2. Evaluation Result View (if submitted)
            if (shown != null) ...[
              Reveal(
                delay: 100,
                child: AnswerFeedbackCard(
                  result: shown.r,
                  onAskTutor: () => askTutor(
                    shown.r,
                    shown.question,
                    answerPhotos.value.firstOrNull,
                    subj: subject.text.trim(),
                    chap: chapter.text.trim(),
                  ),
                  onAgain: reset,
                ),
              ),
            ] else ...[
              // 3. Main Form Section
              Reveal(
                delay: 100,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    // Step 1: Subject & Topic Context
                    _FormStepCard(
                      stepNumber: 1,
                      title: 'Subject & Topic',
                      subtitle: 'Tell the AI which syllabus guidelines to grade against',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          AppInput(
                            label: 'Subject',
                            controller: subject,
                            placeholder: 'e.g. Maths, Physics, Chemistry',
                            left: Icon(LucideIcons.bookOpen, size: 16, color: c.mutedForeground),
                          ),
                          if (subjects.isNotEmpty)
                            ValueListenableBuilder<TextEditingValue>(
                              valueListenable: subject,
                              builder: (context, subjectVal, _) => Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final s in subjects)
                                    AppChip(
                                      label: s,
                                      selected: subjectVal.text == s,
                                      onTap: () => subject.text = s,
                                    ),
                                ],
                              ),
                            ),
                          const SizedBox(height: 2),
                          AppInput(
                            label: 'Chapter or Topic',
                            controller: chapter,
                            placeholder: 'e.g. Quadratic Equations, Optics',
                            left: Icon(LucideIcons.bookmark, size: 16, color: c.mutedForeground),
                          ),
                        ],
                      ),
                    ),

                    // Step 2: The Question
                    _FormStepCard(
                      stepNumber: 2,
                      title: 'The Question',
                      subtitle: 'Type the question text or attach a photo from your paper',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          AppInput(
                            controller: question,
                            multiline: true,
                            minLines: 2,
                            placeholder: 'Type the full question prompt here…',
                          ),
                          const SizedBox(height: 2),
                          _QuestionPhotoUploader(
                            photo: questionPhoto.value,
                            busy: busy.value,
                            onAdd: addQuestion,
                            onRemove: () => questionPhoto.value = null,
                          ),
                        ],
                      ),
                    ),

                    // Step 3: Your Written Answer (Primary Upload Zone)
                    _FormStepCard(
                      stepNumber: 3,
                      title: 'Your Written Answer',
                      subtitle: 'Photograph your handwritten answer sheets (up to 2 pages)',
                      isRequired: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          _AnswerCaptureStation(
                            photos: answerPhotos.value,
                            busy: busy.value,
                            onAdd: addAnswer,
                            onRemove: (i) =>
                                answerPhotos.value = [...answerPhotos.value]..removeAt(i),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: c.surface,
                              borderRadius: BorderRadius.circular(Radii.md),
                            ),
                            child: Row(
                              children: [
                                Icon(LucideIcons.info, size: 14, color: c.primary),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Ensure good lighting and flat paper for highest grading precision.',
                                    style: TextStyle(fontSize: 11, color: c.mutedForeground),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Step 4: Max Marks (Optional presets)
                    _FormStepCard(
                      stepNumber: 4,
                      title: 'Maximum Marks (Optional)',
                      subtitle: 'Set total possible marks to calculate percentage accurately',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          AppInput(
                            controller: maxMarks,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                            placeholder: 'e.g. 5',
                            left: Icon(LucideIcons.award, size: 16, color: c.mutedForeground),
                          ),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: maxMarks,
                            builder: (context, maxMarksVal, _) => Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final preset in const ['1', '2', '3', '5', '10', '15'])
                                  _PresetChip(
                                    label: '$preset m',
                                    selected: maxMarksVal.text.trim() == preset,
                                    onTap: () => maxMarks.text = preset,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Submit CTA Card
                    AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          AppButton(
                            title: busy.value
                                ? 'Scanning & checking… (up to a minute)'
                                : 'Check My Answer with AI',
                            onPressed: busy.value || left == 0 ? null : check,
                            loading: busy.value,
                            fullWidth: true,
                            icon: const Icon(LucideIcons.sparkles, size: 17, color: Palette.white),
                          ),
                          const AiDisclaimer(
                            'An AI evaluation to accelerate practice, not an official school grade. Your tutor awards final exam marks.',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // 4. Past Checks History
            const Reveal(
              delay: 140,
              child: SectionHeader(
                title: 'Past checks',
                subtitle: 'History of evaluated answers and tutor follow-ups',
              ),
            ),
            if (d == null && data.loading)
              const SkeletonList(count: 3)
            else if (d == null && data.error != null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else if (d?.historyError != null && isMissingSchema(d!.historyError))
              SetupNeededState(migration: _migration, feature: 'Answer check history', onRetry: data.refetch)
            else if ((d?.history ?? const []).isEmpty)
              EmptyState(
                title: 'No checks yet',
                description: 'Your evaluated written answers will appear here with detailed step breakdowns.',
                icon: Icon(LucideIcons.history, size: 28, color: c.mutedForeground),
              )
            else if (d != null)
              Builder(builder: (context) {
                final history = d.history;
                final visible = showAllHistory.value ? history : history.take(6);
                return Reveal(
                  delay: 160,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      for (final h in visible)
                        _PastCheckCard(
                          check: h,
                          onTap: () => showAppSheet<void>(
                            context,
                            title: h.question.isNotEmpty ? 'Answer check' : (h.chapter.isNotEmpty ? h.chapter : 'Answer check'),
                            subtitle: [
                              if (h.subject.isNotEmpty) h.subject,
                              if (h.createdAt.isNotEmpty) formatDateTime(h.createdAt),
                            ].join(' · '),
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
                      if (history.length > 6)
                        Center(
                          child: TextButton.icon(
                            onPressed: () => showAllHistory.value = !showAllHistory.value,
                            icon: Icon(
                              showAllHistory.value ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                              size: 15,
                              color: c.primary,
                            ),
                            label: Text(
                              showAllHistory.value
                                  ? 'Show fewer checks'
                                  : 'View all ${history.length} past checks',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.primary,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

// =====================================================================================================================
// HERO CARD
// =====================================================================================================================

class _ScannerHeroCard extends StatelessWidget {
  final bool isDark;
  final int left;
  final int limit;
  const _ScannerHeroCard({
    required this.isDark,
    required this.left,
    required this.limit,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xff16113a), Color(0xff1e1b4b), Color(0xff0f172a)]
              : const [Color(0xff2d226a), Color(0xff3730a3), Color(0xff1e1b4b)],
        ),
        borderRadius: BorderRadius.circular(Radii.xxl),
        border: Border.all(
          color: const Color(0xff6366f1).withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33312e81),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.xxl),
        child: Stack(
          children: [
            // Ambient highlight line
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                height: 1.5,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.transparent, Color(0x80a5b4fc), Color(0x40c4b5fd), Colors.transparent],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Spacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xff6366f1), Color(0xff9333ea)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(Radii.lg),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x4d6366f1),
                              blurRadius: 14,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: const Icon(LucideIcons.scanLine, color: Colors.white, size: 26),
                      ),
                      const SizedBox(width: Spacing.md),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'AI ANSWER SCANNER',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.2,
                                color: Color(0xffa5b4fc),
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Check my answer',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: -0.4,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Photograph your written answer to get step marks, mistakes, and tutor-level fixes.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xffc7d2fe),
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Quota Bar
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0x26000000),
                      borderRadius: BorderRadius.circular(Radii.md),
                      border: Border.all(color: const Color(0x26ffffff)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: left == 0
                                ? const Color(0xfff87171)
                                : left <= 3
                                    ? const Color(0xfffbbf24)
                                    : const Color(0xff34d399),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$left of $limit checks remaining today',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xfff8fafc),
                            ),
                          ),
                        ),
                        Text(
                          left == 0 ? 'Limit reached' : 'Free tier',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: left == 0 ? const Color(0xfffca5a5) : const Color(0xffa5b4fc),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

// =====================================================================================================================
// STEP CARD CONTAINER
// =====================================================================================================================

class _FormStepCard extends ConsumerWidget {
  final int stepNumber;
  final String title;
  final String subtitle;
  final Widget child;
  final bool isRequired;
  const _FormStepCard({
    required this.stepNumber,
    required this.title,
    required this.subtitle,
    required this.child,
    this.isRequired = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$stepNumber',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: c.primary,
                    ),
                  ),
                ),
                const SizedBox(width: Spacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          AppText(title, variant: TextVariant.heading),
                          if (isRequired) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: c.destructive.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(Radii.sm),
                              ),
                              child: Text(
                                'REQUIRED',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: c.destructive,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted),
                    ],
                  ),
                ),
              ],
            ),
            child,
          ],
        ),
      ),
    );
  }
}

// =====================================================================================================================
// QUESTION PHOTO UPLOADER
// =====================================================================================================================

class _QuestionPhotoUploader extends ConsumerWidget {
  final AiPhoto? photo;
  final bool busy;
  final VoidCallback onAdd;
  final VoidCallback onRemove;
  const _QuestionPhotoUploader({
    required this.photo,
    required this.busy,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    if (photo != null) {
      return Container(
        padding: const EdgeInsets.all(Spacing.sm),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(Radii.sm),
              child: Image.memory(
                photo!.bytes,
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                cacheWidth: 100,
              ),
            ),
            const SizedBox(width: Spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppText('Question photo attached', variant: TextVariant.label),
                  AppText('${(photo!.bytes.length / 1024).round()} KB · Ready', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            IconButton(
              icon: Icon(LucideIcons.x, size: 18, color: c.destructive),
              onPressed: busy ? null : onRemove,
              tooltip: 'Remove photo',
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: busy ? null : onAdd,
      borderRadius: BorderRadius.circular(Radii.md),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 10),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.inputBorder),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.camera, size: 16, color: c.primary),
            const SizedBox(width: 8),
            Text(
              'Add photo of the question (optional)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: c.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// =====================================================================================================================
// ANSWER CAPTURE STATION (HERO INPUT)
// =====================================================================================================================

class _AnswerCaptureStation extends ConsumerWidget {
  final List<AiPhoto> photos;
  final bool busy;
  final VoidCallback onAdd;
  final ValueChanged<int> onRemove;
  const _AnswerCaptureStation({
    required this.photos,
    required this.busy,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    if (photos.isEmpty) {
      return InkWell(
        onTap: busy ? null : onAdd,
        borderRadius: BorderRadius.circular(Radii.lg),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: Spacing.xxl, horizontal: Spacing.lg),
          decoration: BoxDecoration(
            color: c.primary.withValues(alpha: 0.03),
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(
              color: c.primary.withValues(alpha: 0.3),
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: c.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(LucideIcons.camera, size: 26, color: c.primary),
              ),
              const SizedBox(height: Spacing.md),
              const Text(
                'Photograph your written answer',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tap to open camera or choose from gallery (up to 2 pages)',
                style: TextStyle(fontSize: 12, color: c.mutedForeground),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        Row(
          children: [
            for (var i = 0; i < photos.length; i++) ...[
              Expanded(
                child: _AnswerPhotoCard(
                  photo: photos[i],
                  pageNumber: i + 1,
                  onRemove: busy ? null : () => onRemove(i),
                ),
              ),
              if (i == 0 && photos.length > 1) const SizedBox(width: Spacing.sm),
            ],
            if (photos.length == 1) ...[
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: _AddSecondPageTile(
                  busy: busy,
                  onAdd: onAdd,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _AnswerPhotoCard extends StatelessWidget {
  final AiPhoto photo;
  final int pageNumber;
  final VoidCallback? onRemove;
  const _AnswerPhotoCard({
    required this.photo,
    required this.pageNumber,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.md),
        border: Border.all(color: const Color(0xff6366f1).withValues(alpha: 0.3)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              photo.bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: 300,
            ),
            // Gradient scrim
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 48,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xcc000000)],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xcc000000),
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Text(
                  'Page $pageNumber',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            if (onRemove != null)
              Positioned(
                top: 6,
                right: 6,
                child: InkWell(
                  onTap: onRemove,
                  customBorder: const CircleBorder(),
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(LucideIcons.x, size: 14, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AddSecondPageTile extends ConsumerWidget {
  final bool busy;
  final VoidCallback onAdd;
  const _AddSecondPageTile({required this.busy, required this.onAdd});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return InkWell(
      onTap: busy ? null : onAdd,
      borderRadius: BorderRadius.circular(Radii.md),
      child: Container(
        height: 140,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.inputBorder),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.plusCircle, size: 24, color: c.primary),
            const SizedBox(height: 6),
            Text(
              'Add Page 2',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: c.primary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '(Optional)',
              style: TextStyle(fontSize: 10.5, color: c.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}

class _PresetChip extends ConsumerWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _PresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.full),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? c.primary : c.surface,
          borderRadius: BorderRadius.circular(Radii.full),
          border: Border.all(color: selected ? c.primary : c.border),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? c.primaryForeground : c.foreground,
          ),
        ),
      ),
    );
  }
}

// =====================================================================================================================
// PAST CHECK CARD
// =====================================================================================================================

class _PastCheckCard extends ConsumerWidget {
  final _Check check;
  final VoidCallback onTap;
  const _PastCheckCard({required this.check, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final r = check.result;
    final tone = aiScoreTone(r.percent);
    final toneColor = switch (tone) {
      BadgeTone.success => Palette.emerald[600]!,
      BadgeTone.warning => Palette.amber[600]!,
      _ => Palette.rose[600]!
    };

    return RepaintBoundary(
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(Spacing.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Score Pill
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: toneColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    fmtMarks(r.estimatedMarks),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: toneColor,
                    ),
                  ),
                  Text(
                    '/ ${fmtMarks(r.maxMarks)}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: toneColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  AppText(
                    check.question.isNotEmpty
                        ? check.question
                        : (check.chapter.isNotEmpty ? check.chapter : 'Answer check'),
                    variant: TextVariant.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Wrap(
                    spacing: 6,
                    children: [
                      if (check.subject.isNotEmpty)
                        Text(
                          check.subject,
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.primary),
                        ),
                      if (check.subject.isNotEmpty && check.createdAt.isNotEmpty)
                        Text('·', style: TextStyle(fontSize: 11, color: c.mutedForeground)),
                      if (check.createdAt.isNotEmpty)
                        Text(
                          formatRelativeTime(check.createdAt),
                          style: TextStyle(fontSize: 11, color: c.mutedForeground),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: Spacing.xs),
            Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
          ],
        ),
      ),
    );
  }
}

// =====================================================================================================================
// ASK TUTOR SHEET
// =====================================================================================================================

class _AskTutorSheet extends HookConsumerWidget {
  final List<({String id, String name, String subject})> batches;
  final String text, subject, chapter;
  final AiPhoto? photo;
  const _AskTutorSheet({
    required this.batches,
    required this.text,
    required this.subject,
    required this.chapter,
    required this.photo,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider);
    final batchId = useState(
      batches.where((b) => b.subject.toLowerCase() == subject.toLowerCase()).firstOrNull?.id ??
          batches.firstOrNull?.id ??
          '',
    );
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
            : await uploadFile(
                PickedFile(
                  uri: p.path,
                  name: p.name.toLowerCase().endsWith('.jpg') || p.name.toLowerCase().endsWith('.jpeg')
                      ? p.name
                      : '${p.name}.jpg',
                  size: p.bytes.length,
                  mimeType: 'image/jpeg',
                ),
                UploadEntityType.doubtAttachment,
                subPath: 'doubts/$uid',
              );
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
              Expanded(
                child: AppButton(
                  title: 'Cancel',
                  variant: ButtonVariant.outline,
                  onPressed: () => Navigator.of(context).pop(),
                  disabled: saving.value,
                ),
              ),
              Expanded(
                child: AppButton(
                  title: saving.value ? 'Sending…' : 'Send to tutor',
                  onPressed: saving.value ? null : send,
                  loading: saving.value,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
