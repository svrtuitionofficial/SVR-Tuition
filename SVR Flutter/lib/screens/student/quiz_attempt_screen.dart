import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../models/json_helpers.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../shared/doubts_screen.dart' show AskDoubtButton;

/// One MCQ of a student quiz attempt.
class QuizQuestion {
  final String prompt;
  final List<String> options;
  final int? points;
  final int? correctIndex;
  final String? explanation;
  const QuizQuestion({required this.prompt, required this.options, this.points, this.correctIndex, this.explanation});

  factory QuizQuestion.fromJson(Map<String, dynamic> j) => QuizQuestion(
        prompt: (j['prompt'] ?? '').toString(),
        options: asStringList(j['options']) ?? const [],
        points: asInt(j['points']),
        correctIndex: asInt(j['correctIndex']),
        explanation: j['explanation'] as String?,
      );
}

/// `student_quiz_open` / `student_quiz_submit` payload.
class _OpenQuiz {
  final String id;
  final String title;
  final String? description;
  final int durationMinutes;
  final int maxScore;
  final String startedAt;
  final String? submittedAt;
  final double? score;
  final List<int?>? answers;
  final String serverNow;
  final List<QuizQuestion> questions;
  final bool timedOut;
  const _OpenQuiz({required this.id, required this.title, this.description, required this.durationMinutes, required this.maxScore, required this.startedAt, this.submittedAt, this.score, this.answers, required this.serverNow, required this.questions, this.timedOut = false});

  factory _OpenQuiz.fromJson(Map<String, dynamic> j) => _OpenQuiz(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        description: j['description'] as String?,
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        maxScore: asInt(j['max_score']) ?? 0,
        startedAt: (j['started_at'] ?? '').toString(),
        submittedAt: j['submitted_at'] as String?,
        score: asDouble(j['score']),
        answers: j['answers'] is List ? (j['answers'] as List).map(asInt).toList() : null,
        serverNow: (j['server_now'] ?? '').toString(),
        questions: (asList(j['questions']) ?? const []).whereType<Map>().map((m) => QuizQuestion.fromJson(Map<String, dynamic>.from(m))).toList(),
        timedOut: (j['timed_out'] as bool?) ?? false,
      );
}

const _letters = 'ABCDEF';
String _draftKey(String id) => 'svr-quiz-attempt:$id';
String _mmss(int ms) {
  final s = ms <= 0 ? 0 : (ms / 1000).ceil();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String _num(double v) => v == v.roundToDouble() ? v.round().toString() : v.toString();
String _pts(int? points) => '${points ?? 1} pt${(points ?? 1) == 1 ? '' : 's'}';
int _epoch(String iso) => DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? DateTime.now().millisecondsSinceEpoch;

class StudentQuizAttemptScreen extends HookConsumerWidget {
  final String id;
  const StudentQuizAttemptScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final quiz = useState<_OpenQuiz?>(null);
    final error = useState<Object?>(null);
    // Plain notifiers, not useState: choosing an option, flagging or moving to another question repaints the
    // widgets that show that one value (the option list, one navigator chip, the counter) — never this
    // screen with its navigator of up to a hundred chips.
    final answers = useValueNotifier<List<int?>>(const []);
    final flagged = useValueNotifier<List<int>>(const []);
    final index = useValueNotifier(0);
    // A plain notifier, not useState: the 1 Hz tick must repaint only the timer text, not the whole screen.
    final remaining = useValueNotifier<int?>(null);
    final submitting = useState(false);
    final skew = useRef(0); // server clock minus device clock, so a wrong phone clock can't extend the timer
    final submittingRef = useRef(false);
    final autoFired = useRef(false);
    final submitRef = useRef<Future<void> Function(bool)?>(null);
    // Review list can be 100 questions long; page it inside the scroll column (hook must run before early returns).
    final reviewWindow = useWindowed(quiz.value?.questions ?? const <QuizQuestion>[]);

    final load = useCallback(() async {
      error.value = null;
      Map<String, dynamic> raw;
      try {
        final data = await supabase.rpc('student_quiz_open', params: {'p_quiz_id': id});
        raw = Map<String, dynamic>.from(data as Map);
      } catch (e) {
        if (!context.mounted) return;
        error.value = e;
        return;
      }
      if (!context.mounted) return;
      final q = _OpenQuiz.fromJson(raw);
      skew.value = _epoch(q.serverNow) - DateTime.now().millisecondsSinceEpoch;
      if (q.submittedAt != null) {
        answers.value = q.answers ?? const [];
        quiz.value = q;
        return;
      }
      final draft = await Storage.getJSON<Map<String, dynamic>?>(_draftKey(id), null);
      if (!context.mounted) return;
      final n = q.questions.length;
      final draftAnswers = draft?['answers'] is List ? (draft!['answers'] as List).map(asInt).toList() : null;
      // This phone's draft first; without one (another phone, cleared storage) the answers the server
      // autosaved for this attempt; else a blank sheet.
      final saved = q.answers;
      answers.value = draftAnswers != null && draftAnswers.length == n
          ? draftAnswers
          : saved != null && saved.length == n
              ? saved
              : List<int?>.filled(n, null);
      flagged.value = draft?['flagged'] is List ? (draft!['flagged'] as List).map(asInt).whereType<int>().toList() : const [];
      // Back on the question the student was reading when the app was left or killed.
      index.value = n == 0 ? 0 : (asInt(draft?['index']) ?? 0).clamp(0, n - 1);
      quiz.value = q;
    }, [id]);
    useEffect(() {
      load();
      return null;
    }, [load]);

    final attempting = quiz.value != null && quiz.value!.submittedAt == null;

    // Autosave, debounced. Answers survive app kills (draft on this phone, 400 ms after the last tap); the
    // server copy (1.5 s) lets the "time ended" auto-submit grade what was picked so far, and the server-side
    // started_at keeps the clock honest. Leaving the screen or the app writes whatever is still pending at once.
    useEffect(() {
      if (!attempting) return null;
      Timer? local, remote;
      bool live() => quiz.value?.submittedAt == null;
      void writeDraft() {
        if (live()) Storage.setJSON(_draftKey(id), {'answers': answers.value, 'flagged': flagged.value, 'index': index.value});
      }

      void sendAnswers() {
        if (live()) supabase.rpc('student_quiz_save', params: {'p_quiz_id': id, 'p_answers': answers.value}).then((_) {}, onError: (_) {});
      }

      void onEdit() {
        local?.cancel();
        local = Timer(const Duration(milliseconds: 400), writeDraft);
      }

      void onAnswer() {
        onEdit();
        remote?.cancel();
        remote = Timer(const Duration(milliseconds: 1500), sendAnswers);
      }

      void flush() {
        if (local?.isActive ?? false) {
          local!.cancel();
          writeDraft();
        }
        if (remote?.isActive ?? false) {
          remote!.cancel();
          sendAnswers();
        }
      }

      answers.addListener(onAnswer);
      flagged.addListener(onEdit);
      index.addListener(onEdit);
      final lifecycle = AppLifecycleListener(
        onStateChange: (s) {
          if (s == AppLifecycleState.hidden || s == AppLifecycleState.paused) flush();
        },
      );
      return () {
        answers.removeListener(onAnswer);
        flagged.removeListener(onEdit);
        index.removeListener(onEdit);
        lifecycle.dispose();
        flush();
      };
    }, [attempting, id]);

    useEffect(() {
      final q = quiz.value;
      if (!attempting || q == null) return null;
      final deadline = _epoch(q.startedAt) + q.durationMinutes * 60000;
      void tick() {
        final left = deadline - (DateTime.now().millisecondsSinceEpoch + skew.value);
        remaining.value = left;
        // Auto-submit fires from the tick itself (no rebuild needed to notice the deadline).
        if (left <= 0 && !autoFired.value) {
          autoFired.value = true;
          submitRef.value?.call(true);
        }
      }

      tick();
      final timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
      return timer.cancel;
    }, [attempting, quiz.value]);

    final submit = useCallback((bool auto) async {
      final q = quiz.value;
      if (q == null || submittingRef.value) return;
      submittingRef.value = true;
      submitting.value = true;
      try {
        final data = await supabase.rpc('student_quiz_submit', params: {'p_quiz_id': q.id, 'p_answers': answers.value});
        final next = _OpenQuiz.fromJson(Map<String, dynamic>.from(data as Map));
        // The screen may have been popped mid-submit (back is allowed while submitting); the server
        // already graded, so still clear the local draft but don't touch disposed hook state.
        if (context.mounted) {
          answers.value = next.answers ?? answers.value;
          quiz.value = next;
        }
        await Storage.remove(_draftKey(q.id));
        haptics.successPattern();
        if (auto) toast.info("Time's up! Your answers were submitted.");
      } catch (e) {
        submittingRef.value = false;
        final msg = errorMessage(e, '');
        toast.error(msg.isNotEmpty ? msg : 'Could not submit. Check your connection and tap Submit again.');
      } finally {
        if (context.mounted) submitting.value = false;
      }
    }, [quiz.value]);
    submitRef.value = submit;

    Future<bool> confirmLeave() async {
      if (!attempting || submittingRef.value) return true;
      return confirm(context, 'The timer keeps running and your answers stay saved on this phone.', title: 'Leave quiz?', confirmLabel: 'Leave', destructive: true);
    }

    // Opened straight from a cold-start deep link there is nothing to pop: go to the quizzes tab instead
    // of leaving the student stranded on this screen.
    Future<void> leave() async {
      if (await confirmLeave() && context.mounted) {
        if (context.canPop()) {
          context.pop();
        } else {
          // Quizzes is a stacked screen, not a tab: going to it directly would leave it without tabs or back.
          context.go('/student');
        }
      }
    }

    void choose(int qi, int oi) {
      haptics.selection();
      answers.value = [for (var i = 0; i < answers.value.length; i++) i == qi ? oi : answers.value[i]];
    }

    void toggleFlag(int qi) => flagged.value = flagged.value.contains(qi) ? flagged.value.where((x) => x != qi).toList() : [...flagged.value, qi];

    void clear(int qi) => answers.value = [for (var i = 0; i < answers.value.length; i++) i == qi ? null : answers.value[i]];

    Future<void> onSubmit() async {
      final unanswered = answers.value.where((a) => a == null).length;
      final ok = await confirm(
        context,
        unanswered > 0 ? '$unanswered question${unanswered == 1 ? '' : 's'} unanswered. Submit anyway?' : 'You cannot change answers after submitting.',
        title: 'Submit quiz?',
        confirmLabel: 'Submit',
      );
      if (ok) submit(false);
    }

    final appBar = AppBar(
      title: Text(quiz.value?.title ?? 'Quiz', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground)),
      backgroundColor: c.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: c.foreground,
      // Route through `leave` so the same confirm runs and a deep-linked screen still has somewhere to go.
      leading: BackButton(color: c.foreground, onPressed: leave),
    );

    Widget shell(Widget body) => PopScope(
          canPop: !attempting || submittingRef.value,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            final ok = await confirmLeave();
            if (ok && context.mounted) Navigator.of(context).pop();
          },
          child: Scaffold(appBar: appBar, body: body),
        );

    Widget column(List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.md, children: children);

    if (error.value != null) return shell(AppScreen(child: ErrorState(error: error.value, onRetry: load, title: 'Could not open this quiz')));
    final q = quiz.value;
    if (q == null) return shell(const AppScreen(child: LoadingState(label: 'Opening quiz…')));

    Widget timerBar({required bool alert, required Widget icon, required Widget child, Widget? trailing}) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: alert ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : Palette.rose[50]) : c.card,
            border: Border.all(color: alert ? Palette.rose[400]! : c.cardBorder),
            borderRadius: BorderRadius.circular(Radii.lg),
          ),
          child: Row(spacing: Spacing.sm, children: [icon, Expanded(child: child), ?trailing]),
        );

    // ---------------- Result ----------------
    if (q.submittedAt != null) {
      final pct = q.maxScore > 0 ? (((q.score ?? 0) / q.maxScore) * 100).round() : 0;
      final tone = pct >= 75
          ? Palette.emerald[600]!
          : pct >= 40
              ? Palette.amber[600]!
              : Palette.rose[600]!;
      var correct = 0;
      for (var i = 0; i < q.questions.length; i++) {
        if (i < answers.value.length && answers.value[i] != null && answers.value[i] == q.questions[i].correctIndex) correct++;
      }
      return shell(
        AppScreen(
          child: column([
            if (q.timedOut)
              timerBar(
                alert: true,
                icon: Icon(LucideIcons.timerOff, size: 18, color: Palette.rose[600]),
                child: AppText('Time ended — the answers you had picked were submitted automatically.', variant: TextVariant.caption, color: Palette.rose[600], fontWeight: FontWeight.w600),
              ),
            AppCard(
              child: Column(
                spacing: 6,
                children: [
                  Icon(LucideIcons.trophy, size: 36, color: tone),
                  AppText(q.title, variant: TextVariant.heading, textAlign: TextAlign.center),
                  AppText('${_num(q.score ?? 0)}/${q.maxScore}', variant: TextVariant.display, color: tone),
                  AppText('$correct of ${q.questions.length} correct · $pct% Score', variant: TextVariant.caption, tone: TextTone.muted, fontWeight: FontWeight.w600),
                ],
              ),
            ),
            if (correct < q.questions.length)
              AppButton(
                title: 'Review in mistake notebook',
                variant: ButtonVariant.outline,
                onPressed: () => context.push('/student/mistakes'),
                icon: Icon(LucideIcons.notebookPen, size: 16, color: c.foreground),
              ),
            for (var qi = 0; qi < reviewWindow.visible.length; qi++)
              () {
                final question = q.questions[qi];
                final chosen = qi < answers.value.length ? answers.value[qi] : null;
                final right = chosen != null && chosen == question.correctIndex;
                return AppCard(
                  key: ValueKey('q$qi'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        spacing: Spacing.sm,
                        children: [
                          AppText('Q${qi + 1} · ${_pts(question.points)}', variant: TextVariant.label, tone: TextTone.muted),
                          right ? Icon(LucideIcons.circleCheck, size: 18, color: Palette.emerald[600]) : Icon(LucideIcons.circleX, size: 18, color: Palette.rose[600]),
                        ],
                      ),
                      AppText(question.prompt, variant: TextVariant.subheading),
                      for (var oi = 0; oi < question.options.length; oi++)
                        () {
                          final isCorrect = oi == question.correctIndex;
                          final isWrongPick = oi == chosen && !isCorrect;
                          final bg = isCorrect
                              ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50]!)
                              : isWrongPick
                                  ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : Palette.rose[50]!)
                                  : Colors.transparent;
                          final border = isCorrect
                              ? Palette.emerald[500]!
                              : isWrongPick
                                  ? Palette.rose[500]!
                                  : c.border;
                          return QuizOptionTile(
                            border: border,
                            bg: bg,
                            children: [
                              SizedBox(width: 20, child: AppText('${_letters[oi]}.', variant: TextVariant.label)),
                              Expanded(child: AppText(question.options[oi])),
                              if (oi == chosen) const AppText('Your answer', variant: TextVariant.small, tone: TextTone.muted),
                            ],
                          );
                        }(),
                      if (chosen == null) AppText('Not answered', variant: TextVariant.small, color: Palette.amber[600]),
                      if (question.explanation != null && question.explanation!.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(Spacing.sm),
                          decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
                          child: AppText(question.explanation!, variant: TextVariant.small, tone: TextTone.muted),
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: AskDoubtButton(question: 'Q${qi + 1}: ${question.prompt}', reference: "Quiz '${q.title}', question ${qi + 1}"),
                      ),
                    ],
                  ),
                );
              }(),
            ShowMore(remaining: reviewWindow.remaining, pageSize: reviewWindow.pageSize, onTap: reviewWindow.showMore),
            AppButton(title: 'Back to quizzes', variant: ButtonVariant.outline, onPressed: leave),
          ]),
        ),
      );
    }

    // ---------------- Attempt ----------------
    if (q.questions.isEmpty) {
      return shell(
        AppScreen(
          child: column([
            const EmptyState(title: 'This quiz has no questions yet', description: 'Your tutor is still building it. Check back later.'),
            AppButton(title: 'Back to quizzes', variant: ButtonVariant.outline, onPressed: leave),
          ]),
        ),
      );
    }
    return shell(
      AppScreen(
        child: column([
          // Only this bar rebuilds each second; the answered count is passed through as `child` and follows
          // the answers on its own.
          ValueListenableBuilder<int?>(
            valueListenable: remaining,
            child: QuizAnsweredCount(answers: answers, total: q.questions.length),
            builder: (_, r, trailing) {
              final low = r != null && r < 60000;
              return timerBar(
                alert: low,
                icon: Icon(LucideIcons.timer, size: 18, color: low ? Palette.rose[600] : c.foreground),
                child: AppText(r == null ? '--:--' : _mmss(r), variant: TextVariant.heading, color: low ? Palette.rose[600] : c.foreground, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
                trailing: trailing,
              );
            },
          ),
          QuizNavigator(total: q.questions.length, index: index, answers: answers, flagged: flagged),
          QuizCurrentQuestion(questions: q.questions, index: index, answers: answers, flagged: flagged, onChoose: choose, onToggleFlag: toggleFlag, onClear: clear),
          QuizAttemptActions(index: index, total: q.questions.length, submitting: submitting.value, onSubmit: onSubmit),
        ]),
      ),
    );
  }
}

/// "12/40 answered" in the timer bar: the only thing on the bar that follows the answers.
class QuizAnsweredCount extends HookWidget {
  final ValueListenable<List<int?>> answers;
  final int total;
  const QuizAnsweredCount({super.key, required this.answers, required this.total});

  @override
  Widget build(BuildContext context) {
    final n = useListenableSelector(answers, () => answers.value.where((a) => a != null).length);
    return AppText('$n/$total answered', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1);
  }
}

/// The question grid. Each chip listens for its own three facts (current, answered, flagged), so answering
/// a question or moving on repaints one or two chips out of a hundred — not the grid, not the screen.
class QuizNavigator extends ConsumerWidget {
  final int total;
  final ValueNotifier<int> index;
  final ValueListenable<List<int?>> answers;
  final ValueListenable<List<int>> flagged;
  const QuizNavigator({super.key, required this.total, required this.index, required this.answers, required this.flagged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return RepaintBoundary(
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [for (var i = 0; i < total; i++) _NavChip(i: i, index: index, answers: answers, flagged: flagged, c: c, isDark: isDark)],
      ),
    );
  }
}

class _NavChip extends HookWidget {
  final int i;
  final ValueNotifier<int> index;
  final ValueListenable<List<int?>> answers;
  final ValueListenable<List<int>> flagged;
  final ThemeColors c;
  final bool isDark;
  const _NavChip({required this.i, required this.index, required this.answers, required this.flagged, required this.c, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final isCurrent = useListenableSelector(index, () => index.value == i);
    final answered = useListenableSelector(answers, () => i < answers.value.length && answers.value[i] != null);
    final flag = useListenableSelector(flagged, () => flagged.value.contains(i));
    return Semantics(
      button: true,
      selected: isCurrent,
      label: 'Question ${i + 1}${answered ? ', answered' : ''}${flag ? ', flagged' : ''}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.sm),
          onTap: () => index.value = i,
          child: Ink(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: answered ? (isDark ? const Color.fromRGBO(139, 92, 246, 0.25) : Palette.violet[100]) : c.surface,
              border: Border.all(
                color: isCurrent
                    ? Palette.violet[600]!
                    : flag
                        ? Palette.amber[500]!
                        : c.border,
                width: isCurrent ? 2 : 1,
              ),
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            // The label above already says "Question 12, answered"; the bare number would be read again.
            child: ExcludeSemantics(child: Center(child: AppText('${i + 1}', variant: TextVariant.small, fontWeight: FontWeight.w700, maxLines: 1))),
          ),
        ),
      ),
    );
  }
}

/// The question on screen: follows the current index, and of the answers and flags only its own.
class QuizCurrentQuestion extends HookWidget {
  final List<QuizQuestion> questions;
  final ValueListenable<int> index;
  final ValueListenable<List<int?>> answers;
  final ValueListenable<List<int>> flagged;
  final void Function(int question, int option) onChoose;
  final void Function(int question) onToggleFlag, onClear;
  const QuizCurrentQuestion({super.key, required this.questions, required this.index, required this.answers, required this.flagged, required this.onChoose, required this.onToggleFlag, required this.onClear});

  @override
  Widget build(BuildContext context) {
    final i = useValueListenable(index);
    final selected = useListenableSelector(answers, () => i < answers.value.length ? answers.value[i] : null);
    final isFlagged = useListenableSelector(flagged, () => flagged.value.contains(i));
    // Keyed by question: the next one fades in (scaled by the device budget, instant with reduced motion).
    return Reveal(
      key: ValueKey(i),
      from: 6,
      scaleFrom: 1,
      duration: 180,
      child: QuizQuestionCard(
        question: questions[i],
        index: i,
        total: questions.length,
        selected: selected,
        flagged: isFlagged,
        onChoose: (oi) => onChoose(i, oi),
        onToggleFlag: () => onToggleFlag(i),
        onClear: () => onClear(i),
      ),
    );
  }
}

/// Prev / Next (Submit on the last question) and "Submit now".
class QuizAttemptActions extends HookConsumerWidget {
  final ValueNotifier<int> index;
  final int total;
  final bool submitting;
  final VoidCallback onSubmit;
  const QuizAttemptActions({super.key, required this.index, required this.total, required this.submitting, required this.onSubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final i = useValueListenable(index);
    final last = i == total - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppButton(
                title: 'Prev',
                variant: ButtonVariant.outline,
                onPressed: () => index.value = i - 1 < 0 ? 0 : i - 1,
                disabled: i == 0,
                icon: Icon(LucideIcons.chevronLeft, size: 16, color: c.foreground),
              ),
            ),
            Expanded(
              child: last
                  ? AppButton(
                      title: submitting ? 'Submitting…' : 'Submit',
                      onPressed: onSubmit,
                      loading: submitting,
                      disabled: submitting,
                      color: Palette.violet[600],
                      icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
                    )
                  : AppButton(
                      title: 'Next',
                      onPressed: () => index.value = i + 1 > total - 1 ? total - 1 : i + 1,
                      rightIcon: const Icon(LucideIcons.chevronRight, size: 16, color: Palette.white),
                    ),
            ),
          ],
        ),
        if (!last) AppButton(title: submitting ? 'Submitting…' : 'Submit now', variant: ButtonVariant.outline, onPressed: onSubmit, loading: submitting, disabled: submitting),
      ],
    );
  }
}

/// RN `styles.option`; the tappable variant gets a Material ripple (RN Pressable has none) — the
/// decoration is painted by `Ink` so the splash renders above the option background.
class QuizOptionTile extends StatelessWidget {
  final Color border, bg;
  final List<Widget> children;
  final VoidCallback? onTap;
  final bool? selected;
  const QuizOptionTile({super.key, required this.border, required this.bg, required this.children, this.onTap, this.selected});

  @override
  Widget build(BuildContext context) {
    final deco = BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(Radii.md));
    // Min-height, not a fixed height: a two-line option at 1.6x text scale must grow, not clip.
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(padding: const EdgeInsets.all(Spacing.md), child: Row(spacing: Spacing.sm, children: children)),
    );
    if (onTap == null) return DecoratedBox(decoration: deco, child: row);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(borderRadius: BorderRadius.circular(Radii.md), onTap: onTap, child: Ink(decoration: deco, child: row)),
      ),
    );
  }
}

/// The question being answered: prompt, options, flag and clear. Its own widget so the 1 Hz timer tick
/// repaints only the timer bar, and so a rebuild of the screen shell does not walk the options again.
class QuizQuestionCard extends ConsumerWidget {
  final QuizQuestion question;
  final int index, total;
  final int? selected;
  final bool flagged;
  final ValueChanged<int> onChoose;
  final VoidCallback onToggleFlag, onClear;

  const QuizQuestionCard({
    super.key,
    required this.question,
    required this.index,
    required this.total,
    required this.selected,
    required this.flagged,
    required this.onChoose,
    required this.onToggleFlag,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Flexible(child: AppText('Question ${index + 1} of $total · ${_pts(question.points)}', variant: TextVariant.label, tone: TextTone.muted)),
              Semantics(
                button: true,
                label: flagged ? 'Unflag question' : 'Flag for review',
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Radii.sm),
                    onTap: onToggleFlag,
                    child: Padding(
                      // RN hitSlop={8}: a little extra tap area; kept small so the header row height barely changes.
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          // RN fills the Lucide flag amber when flagged; Lucide glyphs are stroke-only, so swap to the filled Material flag.
                          flagged ? Icon(Icons.flag_rounded, size: 17, color: Palette.amber[600]) : Icon(LucideIcons.flag, size: 16, color: c.mutedForeground),
                          Flexible(child: AppText(flagged ? 'Flagged' : 'Review later', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          AppText(question.prompt, variant: TextVariant.subheading),
          for (var oi = 0; oi < question.options.length; oi++)
            () {
              final isSelected = selected == oi;
              return QuizOptionTile(
                key: ValueKey('opt-$oi'),
                selected: isSelected,
                onTap: () => onChoose(oi),
                border: isSelected ? Palette.violet[600]! : c.border,
                bg: isSelected ? (isDark ? const Color.fromRGBO(139, 92, 246, 0.2) : Palette.violet[50]!) : Colors.transparent,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: isSelected ? Palette.violet[600] : Colors.transparent, border: Border.all(width: 2, color: isSelected ? Palette.violet[600]! : c.inputBorder)),
                    child: AppText(_letters[oi], variant: TextVariant.small, color: isSelected ? Palette.white : c.foreground, fontWeight: FontWeight.w700),
                  ),
                  Expanded(child: AppText(question.options[oi])),
                ],
              );
            }(),
          if (selected != null)
            Align(
              alignment: Alignment.centerLeft,
              child: AppButton(title: 'Clear answer', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: onClear),
            ),
        ],
      ),
    );
  }
}
