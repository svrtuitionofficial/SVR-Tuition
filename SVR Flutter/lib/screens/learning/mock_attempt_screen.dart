import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../lib/haptics.dart';
import '../../lib/quiz_parse.dart' show optionLetter;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'learning_data.dart';
import 'learning_logic.dart';
import 'mock_models.dart';
import 'mock_result_screen.dart';

enum SaveState { saved, saving, offline }

String _draftKey(String quizId) => 'svr-mock-attempt:$quizId';

/// OMR palette colours (NTA style).
({Color bg, Color fg, Color? border}) paletteColors(PaletteState s, ThemeColors c) => switch (s) {
      PaletteState.notVisited => (bg: c.muted, fg: c.foreground, border: c.border),
      PaletteState.notAnswered => (bg: Palette.rose[500]!, fg: Palette.white, border: null),
      PaletteState.answered => (bg: Palette.emerald[500]!, fg: Palette.white, border: null),
      PaletteState.review => (bg: Palette.violet[500]!, fg: Palette.white, border: null),
      PaletteState.answeredReview => (bg: Palette.violet[500]!, fg: Palette.white, border: Palette.emerald[400]),
    };

/// Full-screen timed attempt. Time is server-authoritative: the deadline is fixed server-side at start; this screen only
/// counts down to it (corrected for device clock skew), autosaves every change, and auto-submits at 0:00. If the app is
/// killed, the server grades the autosaved answers when the deadline passes.
class MockAttemptScreen extends HookConsumerWidget {
  final String quizId;
  const MockAttemptScreen({super.key, required this.quizId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final open = useState<OpenMock?>(null);
    final error = useState<Object?>(null);
    final answers = useState<Map<int, MockAnswer>>(const {});
    final visited = useState<Set<int>>(const {});
    final pos = useState(0);
    final saveState = useState(SaveState.saved);
    final submitting = useState(false);
    final submitError = useState<String?>(null);
    final remaining = useValueNotifier<int>(0);
    final skewMs = useRef(0);
    final enteredAt = useRef(DateTime.now());
    final saving = useRef(false);
    final pendingSave = useRef(false);
    final done = useRef(false);
    final autoFired = useRef(false);
    final submitRef = useRef<Future<void> Function({bool auto})?>(null);

    // Distraction-free full screen while attempting; system bars come back on exit.
    useEffect(() {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      return () => SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    }, const []);

    void goResult(Map<String, dynamic>? payload) {
      if (!context.mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => MockResultScreen(quizId: quizId, initial: payload == null ? null : MockResult.fromJson(payload)),
      ));
    }

    int currentIndex() {
      final o = open.value;
      if (o == null || o.order.isEmpty) return 0;
      return o.order[pos.value.clamp(0, o.order.length - 1)];
    }

    /// Adds the time spent on the current question since it was shown.
    void flushTime() {
      if (open.value == null) return;
      final now = DateTime.now();
      final secs = now.difference(enteredAt.value).inSeconds;
      if (secs <= 0) return;
      enteredAt.value = enteredAt.value.add(Duration(seconds: secs));
      final i = currentIndex();
      final a = answers.value[i] ?? const MockAnswer();
      answers.value = {...answers.value, i: a.copyWith(time: a.time + secs.clamp(0, 3600))};
    }

    void persistDraft() {
      Storage.setJSON(_draftKey(quizId), {'answers': encodeMockAnswers(answers.value), 'visited': visited.value.toList(), 'pos': pos.value});
    }

    Future<void> save() async {
      if (done.value) return;
      persistDraft();
      if (saving.value) {
        pendingSave.value = true;
        return;
      }
      saving.value = true;
      saveState.value = SaveState.saving;
      try {
        final res = await supabase.rpc('mock_save', params: {'p_quiz_id': quizId, 'p_answers': encodeMockAnswers(answers.value)});
        if (!context.mounted) return;
        if (res is Map && res['submitted'] == true) {
          done.value = true;
          await Storage.remove(_draftKey(quizId));
          toast.info('Time is up', 'Your saved answers were submitted.');
          goResult(null);
          return;
        }
        saveState.value = SaveState.saved;
      } catch (_) {
        if (context.mounted) saveState.value = SaveState.offline;
      } finally {
        saving.value = false;
        if (pendingSave.value && context.mounted && !done.value) {
          pendingSave.value = false;
          unawaited(save());
        }
      }
    }

    Future<void> load() async {
      error.value = null;
      try {
        final raw = Map<String, dynamic>.from(await supabase.rpc('mock_open', params: {'p_quiz_id': quizId}) as Map);
        if (!context.mounted) return;
        final o = OpenMock.fromJson(raw);
        skewMs.value = o.serverNow.difference(DateTime.now()).inMilliseconds;
        if (o.submittedAt != null) {
          done.value = true;
          await Storage.remove(_draftKey(quizId));
          goResult(null);
          return;
        }
        if (open.value == null) {
          // First load: server answers overlaid with the local draft (written before every save, so never older).
          final draft = await Storage.getJSON<Map<String, dynamic>?>(_draftKey(quizId), null);
          if (!context.mounted) return;
          final merged = {...o.answers, ...parseMockAnswers(draft?['answers'])}..removeWhere((k, _) => k >= o.questions.length);
          answers.value = merged;
          final v = <int>{...merged.keys};
          for (final x in (draft?['visited'] as List? ?? const [])) {
            if (x is int && x >= 0 && x < o.questions.length) v.add(x);
          }
          final p = (draft?['pos'] is int ? draft!['pos'] as int : 0).clamp(0, o.order.isEmpty ? 0 : o.order.length - 1);
          if (o.order.isNotEmpty) v.add(o.order[p]);
          visited.value = v;
          pos.value = p;
          enteredAt.value = DateTime.now();
        }
        open.value = o;
        remaining.value = o.deadlineAt.difference(DateTime.now().add(Duration(milliseconds: skewMs.value))).inSeconds;
      } catch (e) {
        if (context.mounted && open.value == null) error.value = e;
      }
    }

    useEffect(() {
      load();
      return null;
    }, const []);

    Future<void> submit({bool auto = false}) async {
      final o = open.value;
      if (o == null || done.value || submitting.value) return;
      flushTime();
      if (!auto) {
        final answered = answers.value.values.where((a) => a.choice != null).length;
        final review = answers.value.values.where((a) => a.review).length;
        final ok = await showConfirmDialog(
          context,
          title: 'Submit test?',
          message: 'Answered $answered of ${o.questions.length}'
              '${review > 0 ? ' · $review marked for review' : ''}'
              '${o.questions.length - answered > 0 ? ' · ${o.questions.length - answered} not answered' : ''}.\n'
              'You cannot change answers after submitting.',
          confirmLabel: 'Submit',
        );
        if (!ok || !context.mounted || done.value) return;
      }
      submitting.value = true;
      submitError.value = null;
      persistDraft();
      try {
        final res = await supabase.rpc('mock_submit', params: {'p_quiz_id': quizId, 'p_answers': encodeMockAnswers(answers.value), 'p_auto': auto});
        done.value = true;
        await Storage.remove(_draftKey(quizId));
        haptics.successPattern();
        goResult(res is Map ? Map<String, dynamic>.from(res) : null);
      } catch (e) {
        if (!context.mounted) return;
        submitting.value = false;
        submitError.value = auto
            ? 'Time is up, but the server could not be reached. Your answers are saved on this phone and on the server up to the last save — the result will be ready when you are back online.'
            : errorMessage(e);
        toast.error('Could not submit', errorMessage(e));
      }
    }

    submitRef.value = submit;

    // Countdown against the server deadline. Only the timer text listens to [remaining].
    useEffect(() {
      final o = open.value;
      if (o == null) return null;
      void tick() {
        final left = o.deadlineAt.difference(DateTime.now().add(Duration(milliseconds: skewMs.value))).inSeconds;
        remaining.value = left;
        if (left <= 0 && !autoFired.value && !done.value) {
          autoFired.value = true;
          submitRef.value?.call(auto: true);
        }
      }

      tick();
      final t = Timer.periodic(const Duration(seconds: 1), (_) => tick());
      return t.cancel;
    }, [open.value?.deadlineAt]);

    // Backgrounding: bank the time and save; on return resync the clock (the deadline kept running server-side).
    useOnAppLifecycleStateChange((_, state) {
      if (open.value == null || done.value) return;
      if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
        flushTime();
        save();
      } else if (state == AppLifecycleState.resumed) {
        enteredAt.value = DateTime.now();
        load();
      }
    });

    void goTo(int p) {
      final o = open.value;
      if (o == null || o.order.isEmpty) return;
      final np = p.clamp(0, o.order.length - 1);
      flushTime();
      pos.value = np;
      visited.value = {...visited.value, o.order[np]};
      enteredAt.value = DateTime.now();
      save();
    }

    void choose(int k) {
      flushTime();
      final i = currentIndex();
      final a = answers.value[i] ?? const MockAnswer();
      haptics.selection();
      answers.value = {...answers.value, i: a.copyWith(choice: k)};
      save();
    }

    void clear() {
      flushTime();
      final i = currentIndex();
      final a = answers.value[i];
      if (a?.choice == null) return;
      answers.value = {...answers.value, i: a!.copyWith(clearChoice: true)};
      save();
    }

    void reviewNext() {
      flushTime();
      final i = currentIndex();
      final a = answers.value[i] ?? const MockAnswer();
      answers.value = {...answers.value, i: a.copyWith(review: !a.review)};
      final o = open.value!;
      if (!a.review && pos.value < o.order.length - 1) {
        goTo(pos.value + 1);
      } else {
        save();
      }
    }

    Future<void> openPalette() async {
      final o = open.value;
      if (o == null) return;
      final picked = await showAppSheet<int>(
        context,
        title: 'Question palette',
        subtitle: o.title,
        builder: (_) => MockPalette(open: o, answers: answers.value, visited: visited.value, current: pos.value),
      );
      if (picked != null) goTo(picked);
    }

    Future<void> leave() async {
      final ok = await showConfirmDialog(
        context,
        title: 'Leave the test?',
        message: 'The timer keeps running. You can come back and resume until time is up; unanswered questions score 0.',
        confirmLabel: 'Leave',
        destructive: true,
      );
      if (!ok || !context.mounted) return;
      flushTime();
      await save();
      if (context.mounted) Navigator.of(context).pop();
    }

    final o = open.value;
    Widget body;
    if (o == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: error.value == null
              ? const LoadingState(label: 'Starting your test…')
              : isMissingSchema(error.value)
                  ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: load)
                  : ErrorState(error: error.value, onRetry: load, title: errorMessage(error.value!)),
        ),
      );
    } else {
      body = MockAttemptView(
        open: o,
        answers: answers.value,
        visited: visited.value,
        pos: pos.value,
        remaining: remaining,
        saveState: saveState.value,
        submitting: submitting.value,
        submitError: submitError.value,
        onChoose: choose,
        onClear: clear,
        onGoTo: goTo,
        onReviewNext: reviewNext,
        onPalette: openPalette,
        onSubmit: () => submit(auto: autoFired.value),
        onExit: leave,
      );
    }

    return PopScope(
      canPop: o == null || done.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !submitting.value) leave();
      },
      child: Scaffold(backgroundColor: c.background, body: SafeArea(child: body)),
    );
  }
}

/// Pure attempt UI (layout-tested): top bar with timer, section tabs, question, options, action bar.
class MockAttemptView extends ConsumerWidget {
  final OpenMock open;
  final Map<int, MockAnswer> answers;
  final Set<int> visited;
  final int pos;
  final ValueListenable<int> remaining;
  final SaveState saveState;
  final bool submitting;
  final String? submitError;
  final ValueChanged<int> onChoose;
  final VoidCallback onClear;
  final ValueChanged<int> onGoTo;
  final VoidCallback onReviewNext;
  final VoidCallback onPalette;
  final VoidCallback onSubmit;
  final VoidCallback onExit;
  const MockAttemptView({
    super.key,
    required this.open,
    required this.answers,
    required this.visited,
    required this.pos,
    required this.remaining,
    required this.saveState,
    this.submitting = false,
    this.submitError,
    required this.onChoose,
    required this.onClear,
    required this.onGoTo,
    required this.onReviewNext,
    required this.onPalette,
    required this.onSubmit,
    required this.onExit,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final o = open;
    if (o.questions.isEmpty || o.order.isEmpty) return const EmptyState(title: 'This test has no questions');
    final p = pos.clamp(0, o.order.length - 1);
    final qi = o.order[p];
    final q = o.questions[qi];
    final a = answers[qi];
    final sec = sectionOf(qi, o.sections);
    final multiSection = o.sections.length > 1;

    // First position of each section in this student's order (sections stay contiguous).
    final sectionStart = <int, int>{};
    for (var k = 0; k < o.order.length; k++) {
      sectionStart.putIfAbsent(sectionOf(o.order[k], o.sections), () => k);
    }

    if (submitting || submitError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.xl),
          child: submitError == null
              ? const LoadingState(label: 'Submitting…')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Spacing.md,
                  children: [
                    Icon(LucideIcons.cloudOff, size: 32, color: c.mutedForeground),
                    AppText(submitError!, textAlign: TextAlign.center),
                    AppButton(title: 'Try again', onPressed: onSubmit, icon: const Icon(LucideIcons.rotateCcw, size: 16, color: Palette.white)),
                    AppButton(title: 'Close', variant: ButtonVariant.ghost, onPressed: () => Navigator.of(context).maybePop()),
                  ],
                ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // ---- Top bar
        Container(
          padding: const EdgeInsets.fromLTRB(Spacing.xs, Spacing.xs, Spacing.sm, Spacing.xs),
          decoration: BoxDecoration(color: c.card, border: Border(bottom: BorderSide(color: c.border))),
          child: Row(
            spacing: Spacing.xs,
            children: [
              AppIconButton(label: 'Leave test', onPressed: onExit, icon: Icon(LucideIcons.x, size: 20, color: c.foreground)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(o.title, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                    _SaveIndicator(state: saveState),
                  ],
                ),
              ),
              _TimerPill(remaining: remaining),
              AppIconButton(label: 'Question palette', onPressed: onPalette, icon: Icon(LucideIcons.layoutGrid, size: 20, color: c.foreground)),
            ],
          ),
        ),
        // ---- Section tabs
        if (multiSection)
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
              children: [
                for (var s = 0; s < o.sections.length; s++)
                  Padding(
                    padding: const EdgeInsets.only(right: Spacing.xs),
                    child: AppChip(
                      label: '${o.sections[s].name} ${_answeredIn(s)}/${o.sections[s].count}',
                      selected: s == sec,
                      onTap: () => onGoTo(sectionStart[s] ?? 0),
                    ),
                  ),
              ],
            ),
          ),
        // ---- Question
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.lg),
            children: [
              Wrap(
                spacing: Spacing.sm,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppText('Question ${p + 1} of ${o.order.length}', variant: TextVariant.label, color: c.primary),
                  AppBadge(label: '+${fmtNum(q.points < 1 ? 1 : q.points)}${o.negative > 0 ? ' / −${fmtNum(o.negative)}' : ''}', tone: BadgeTone.neutral),
                  if (multiSection) AppBadge(label: o.sections[sec].name, tone: BadgeTone.info),
                  if (a?.review == true) AppBadge(label: 'Marked for review', tone: BadgeTone.violet),
                ],
              ),
              const SizedBox(height: Spacing.md),
              AppText(q.prompt, variant: TextVariant.body, fontSize: FontSizes.md),
              const SizedBox(height: Spacing.lg),
              for (var k = 0; k < q.options.length; k++)
                Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: _OptionTile(letter: optionLetter(k), text: q.options[k], selected: a?.choice == k, onTap: () => onChoose(k)),
                ),
              if (a?.choice != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(title: 'Clear response', variant: ButtonVariant.ghost, size: ButtonSize.sm, onPressed: onClear, icon: Icon(LucideIcons.eraser, size: 15, color: c.foreground)),
                ),
            ],
          ),
        ),
        // ---- Actions
        Container(
          padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.md, Spacing.sm),
          decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
          child: Column(
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppButton(
                      title: a?.review == true ? 'Unmark review' : 'Review & next',
                      variant: ButtonVariant.outline,
                      size: ButtonSize.sm,
                      onPressed: onReviewNext,
                      icon: Icon(LucideIcons.bookmark, size: 15, color: Palette.violet[600]),
                    ),
                  ),
                  Expanded(
                    child: AppButton(title: 'Submit', variant: ButtonVariant.success, size: ButtonSize.sm, onPressed: onSubmit, icon: const Icon(LucideIcons.send, size: 15, color: Palette.white)),
                  ),
                ],
              ),
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppButton(title: 'Previous', variant: ButtonVariant.outline, size: ButtonSize.sm, disabled: p == 0, onPressed: () => onGoTo(p - 1), icon: Icon(LucideIcons.chevronLeft, size: 16, color: c.foreground)),
                  ),
                  Expanded(
                    child: p == o.order.length - 1
                        ? AppButton(title: 'Palette', size: ButtonSize.sm, onPressed: onPalette, icon: const Icon(LucideIcons.layoutGrid, size: 15, color: Palette.white))
                        : AppButton(title: 'Save & next', size: ButtonSize.sm, onPressed: () => onGoTo(p + 1), rightIcon: const Icon(LucideIcons.chevronRight, size: 16, color: Palette.white)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  int _answeredIn(int section) {
    var n = 0;
    answers.forEach((i, a) {
      if (a.choice != null && sectionOf(i, open.sections) == section) n++;
    });
    return n;
  }
}

class _OptionTile extends ConsumerWidget {
  final String letter;
  final String text;
  final bool selected;
  final VoidCallback onTap;
  const _OptionTile({required this.letter, required this.text, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Semantics(
      selected: selected,
      button: true,
      label: 'Option $letter',
      child: Tap(
        onTap: onTap,
        haptic: false,
        child: Container(
          constraints: const BoxConstraints(minHeight: kTouchTarget + 4),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          decoration: BoxDecoration(
            color: selected ? c.primary.withValues(alpha: 0.10) : c.card,
            border: Border.all(color: selected ? c.primary : c.border, width: selected ? 2 : 1),
            borderRadius: BorderRadius.circular(Radii.lg),
          ),
          child: Row(
            spacing: Spacing.md,
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? c.primary : c.surface, border: Border.all(color: selected ? c.primary : c.inputBorder)),
                child: AppText(letter, variant: TextVariant.label, color: selected ? c.primaryForeground : c.foreground),
              ),
              Expanded(child: AppText(text, variant: TextVariant.body)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimerPill extends HookConsumerWidget {
  final ValueListenable<int> remaining;
  const _TimerPill({required this.remaining});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final left = useValueListenable(remaining);
    final low = left <= 300;
    return Semantics(
      liveRegion: left <= 60,
      label: 'Time left ${formatCountdown(left)}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 6),
        decoration: BoxDecoration(color: low ? Palette.rose[500] : c.muted, borderRadius: BorderRadius.circular(Radii.full)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Icon(LucideIcons.timer, size: 15, color: low ? Palette.white : c.foreground),
            Text(
              formatCountdown(left),
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: low ? Palette.white : c.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaveIndicator extends ConsumerWidget {
  final SaveState state;
  const _SaveIndicator({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) => switch (state) {
        SaveState.saved => const AppText('All answers saved', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
        SaveState.saving => const AppText('Saving…', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
        SaveState.offline => const AppText('Offline — saved on phone', variant: TextVariant.small, tone: TextTone.warning, maxLines: 1, overflow: TextOverflow.ellipsis),
      };
}

/// Palette sheet: legend + numbered bubbles per section; pops with the tapped position.
class MockPalette extends ConsumerWidget {
  final OpenMock open;
  final Map<int, MockAnswer> answers;
  final Set<int> visited;
  final int current;
  const MockPalette({super.key, required this.open, required this.answers, required this.visited, required this.current});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final o = open;
    final states = [for (final i in o.order) paletteState(answers[i], visited.contains(i))];
    int count(PaletteState s) => states.where((x) => x == s).length;
    final legend = [
      (PaletteState.answered, 'Answered'),
      (PaletteState.notAnswered, 'Not answered'),
      (PaletteState.notVisited, 'Not visited'),
      (PaletteState.review, 'Marked for review'),
      (PaletteState.answeredReview, 'Answered & marked'),
    ];
    final bySection = <int, List<int>>{};
    for (var p = 0; p < o.order.length; p++) {
      (bySection[sectionOf(o.order[p], o.sections)] ??= []).add(p);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Wrap(
          spacing: Spacing.md,
          runSpacing: 6,
          children: [
            for (final (s, label) in legend)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  _Bubble(text: '${count(s)}', colors: paletteColors(s, c), size: 26),
                  AppText(label, variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
          ],
        ),
        for (final e in bySection.entries) ...[
          if (o.sections.length > 1) AppText(o.sections[e.key].name, variant: TextVariant.label),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in e.value)
                Tap(
                  onTap: () => Navigator.of(context).pop(p),
                  semanticsLabel: 'Question ${p + 1}',
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: p == current ? c.primary : Colors.transparent, width: 2)),
                    child: _Bubble(text: '${p + 1}', colors: paletteColors(states[p], c), size: 40),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final ({Color bg, Color fg, Color? border}) colors;
  final double size;
  const _Bubble({required this.text, required this.colors, required this.size});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: colors.bg, shape: BoxShape.circle, border: colors.border == null ? null : Border.all(color: colors.border!, width: 3)),
        child: Text(text, maxLines: 1, style: TextStyle(fontSize: size > 30 ? 13 : 11, fontWeight: FontWeight.w700, color: colors.fg)),
      );
}
