import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/quiz_parse.dart';
import '../../models/json_helpers.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../tutor/components/question_bank_sheet.dart' show showQuestionBankSheet;
import 'chapter_picker.dart';
import 'learning_data.dart';
import 'learning_logic.dart';
import 'mock_models.dart';

class _Sec {
  final String name;
  final List<MockQuestion> questions;
  const _Sec(this.name, this.questions);
  _Sec copyWith({String? name, List<MockQuestion>? questions}) => _Sec(name ?? this.name, questions ?? this.questions);
}

MockQuestion _fromParsed(ParsedQuestion p) => MockQuestion(
      prompt: p.prompt,
      options: capQuizOptions(p.options),
      points: p.points < 1 ? 1 : p.points.toDouble(),
      correctIndex: p.correctIndex >= 0 && p.correctIndex < kMaxQuizOptions ? p.correctIndex : null,
      explanation: p.explanation,
    );

bool _answerOk(MockQuestion q) => q.correctIndex != null && q.correctIndex! >= 0 && q.correctIndex! < q.options.length && q.options[q.correctIndex!].trim().isNotEmpty;

/// IST 'YYYY-MM-DD' + 'HH:mm' → UTC ISO; null when the date is blank.
String? istToIso(String? date, String? time) {
  final d = parseDay(date);
  if (d == null) return null;
  final hm = (time ?? '').split(':');
  final h = int.tryParse(hm.isNotEmpty ? hm[0] : '') ?? 0, m = int.tryParse(hm.length > 1 ? hm[1] : '') ?? 0;
  return DateTime.utc(d.year, d.month, d.day, h, m).subtract(const Duration(hours: 5, minutes: 30)).toIso8601String();
}

({String date, String time})? isoToIst(Object? iso) {
  final t = iso is String ? DateTime.tryParse(iso) : null;
  if (t == null) return null;
  final ist = t.toUtc().add(const Duration(hours: 5, minutes: 30));
  return (date: dayString(ist), time: '${ist.hour.toString().padLeft(2, '0')}:${ist.minute.toString().padLeft(2, '0')}');
}

/// Create / edit a mock test: sections, questions (paste, question bank, AI papers, manual), duration, negative marking,
/// shuffle, schedule window, batch. Saved through `mock_save_test` (server validates and grades).
class MockComposeScreen extends HookConsumerWidget {
  final String? editId;
  const MockComposeScreen({super.key, this.editId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final role = ref.watch(roleProvider);
    final batches = useAsyncData<List<BatchLite>>(
      () => fetchStaffBatches(uid, role),
      cacheKey: 'learning-staff-batches:$uid',
      keys: [uid, role],
      encode: (l) => [for (final b in l) b.toJson()],
      decode: decodeBatches,
    );

    final title = useState('');
    final notes = useState('');
    final batchId = useState<String?>(null);
    final duration = useState('60');
    final negative = useState('0');
    final shuffle = useState(false);
    final opensDate = useState<String?>(null), opensTime = useState<String?>('09:00');
    final closesDate = useState<String?>(null), closesTime = useState<String?>('21:00');
    final sections = useState<List<_Sec>>(const [_Sec('Section 1', [])]);
    final current = useState(0);
    final locked = useState(false);
    final loaded = useState(editId == null);
    final loadError = useState<Object?>(null);
    final saving = useState(false);
    final dirty = useState(false);
    final formKey = useState(0); // bumps to remount inputs after the edit payload loads

    useEffect(() {
      final b = batches.data?.firstOrNull;
      if (batchId.value == null && b != null && editId == null) batchId.value = b.id;
      return null;
    }, [batches.data]);

    Future<void> loadEdit() async {
      loadError.value = null;
      try {
        final j = Map<String, dynamic>.from(await supabase.rpc('mock_tutor_get', params: {'p_id': editId}) as Map);
        if (!context.mounted) return;
        final qs = parseMockQuestions(j['questions']);
        final secs = parseSections(j['sections'], qs.length);
        var start = 0;
        sections.value = [
          for (final s in secs)
            () {
              final out = _Sec(s.name, qs.sublist(start, start + s.count));
              start += s.count;
              return out;
            }(),
        ];
        title.value = '${j['title'] ?? ''}';
        notes.value = '${j['description'] ?? ''}';
        batchId.value = '${j['batch_id']}';
        duration.value = '${asInt(j['duration_minutes']) ?? 60}';
        negative.value = fmtNum(asDouble(j['negative_marking']) ?? 0);
        shuffle.value = j['shuffle'] == true;
        final o = isoToIst(j['opens_at']), cl = isoToIst(j['closes_at']);
        opensDate.value = o?.date;
        opensTime.value = o?.time ?? '09:00';
        closesDate.value = cl?.date;
        closesTime.value = cl?.time ?? '21:00';
        locked.value = j['locked'] == true;
        loaded.value = true;
        formKey.value++;
      } catch (e) {
        if (context.mounted) loadError.value = e;
      }
    }

    useEffect(() {
      if (editId != null) loadEdit();
      return null;
    }, const []);

    final sec = sections.value[current.value.clamp(0, sections.value.length - 1)];
    final shown = useWindowed(sec.questions, resetKeys: [current.value]);
    final total = sections.value.fold<int>(0, (a, s) => a + s.questions.length);
    final marks = sections.value.fold<double>(0, (a, s) => a + s.questions.fold<double>(0, (b, q) => b + (q.points < 1 ? 1 : q.points)));
    final missing = sections.value.fold<int>(0, (a, s) => a + s.questions.where((q) => !_answerOk(q)).length);

    void setSec(int i, _Sec s) {
      sections.value = [for (var k = 0; k < sections.value.length; k++) k == i ? s : sections.value[k]];
      dirty.value = true;
    }

    void addQuestions(List<MockQuestion> qs) {
      if (qs.isEmpty) return;
      final i = current.value;
      setSec(i, sections.value[i].copyWith(questions: [...sections.value[i].questions, ...qs]));
      haptics.successPattern();
      final noKey = qs.where((q) => !_answerOk(q)).length;
      toast.success('${qs.length} question${qs.length == 1 ? '' : 's'} added to ${sections.value[i].name}', noKey > 0 ? '$noKey need an answer — tap them to set it.' : null);
    }

    Future<void> editQuestion(int index) async {
      final i = current.value;
      final res = await showAppSheet<({MockQuestion? q, bool delete})>(
        context,
        title: 'Question ${index + 1}',
        subtitle: sections.value[i].name,
        builder: (_) => _QuestionSheet(question: sections.value[i].questions[index], batchId: batchId.value ?? ''),
      );
      if (res == null || !context.mounted) return;
      final list = [...sections.value[i].questions];
      if (res.delete) {
        list.removeAt(index);
      } else if (res.q != null) {
        list[index] = res.q!;
      }
      setSec(i, sections.value[i].copyWith(questions: list));
    }

    Future<void> newQuestion() async {
      final res = await showAppSheet<({MockQuestion? q, bool delete})>(
        context,
        title: 'New question',
        subtitle: sec.name,
        builder: (_) => _QuestionSheet(question: const MockQuestion(prompt: '', options: ['', '', '', '']), batchId: batchId.value ?? ''),
      );
      if (res?.q != null && context.mounted) addQuestions([res!.q!]);
    }

    Future<void> paste() async {
      final text = await showAppSheet<String>(context, title: 'Paste questions', subtitle: 'Numbered MCQs with options and "Ans: B" lines', builder: (_) => const _PasteSheet());
      if (text == null || text.trim().isEmpty || !context.mounted) return;
      final result = await runHeavy(() => parseQuizText(text), size: text.length);
      if (!context.mounted) return;
      if (result.questions.isEmpty) {
        toast.error('No questions found', 'Number each question and put options on lines starting A) B) C) D).');
        return;
      }
      addQuestions([for (final p in result.questions) _fromParsed(p)]);
    }

    Future<void> bank() => showQuestionBankSheet(
          context,
          existingPrompts: [for (final s in sections.value) for (final q in s.questions) q.prompt],
          onAdd: (picked) => addQuestions([for (final p in picked) _fromParsed(p)]),
        );

    Future<void> aiPapers() async {
      final qs = await showAppSheet<List<MockQuestion>>(context, title: 'AI generated papers', subtitle: 'Adds every MCQ with an answer key', scroll: false, builder: (_) => const _AiPapersSheet());
      if (qs != null && context.mounted) addQuestions(qs);
    }

    Future<void> renameSection(int i) async {
      final name = await showAppSheet<String>(context, title: 'Section name', builder: (_) => _NameSheet(initial: sections.value[i].name));
      if (name == null || name.trim().isEmpty || !context.mounted) return;
      setSec(i, sections.value[i].copyWith(name: name.trim().length > 40 ? name.trim().substring(0, 40) : name.trim()));
    }

    Future<void> addSection() async {
      final name = await showAppSheet<String>(context, title: 'New section', builder: (_) => _NameSheet(initial: 'Section ${sections.value.length + 1}'));
      if (name == null || name.trim().isEmpty || !context.mounted) return;
      sections.value = [...sections.value, _Sec(name.trim(), const [])];
      current.value = sections.value.length - 1;
      dirty.value = true;
    }

    Future<void> removeSection(int i) async {
      final s = sections.value[i];
      if (s.questions.isNotEmpty && !await confirm(context, 'Delete section "${s.name}" and its ${s.questions.length} questions?', destructive: true, confirmLabel: 'Delete')) return;
      sections.value = [for (var k = 0; k < sections.value.length; k++) if (k != i) sections.value[k]];
      current.value = (i - 1).clamp(0, sections.value.length - 1);
      dirty.value = true;
    }

    String? validate() {
      if (title.value.trim().isEmpty) return 'Enter a title';
      if (batchId.value == null) return 'Pick a batch';
      final d = int.tryParse(duration.value.trim());
      if (d == null || d < 1 || d > 180) return 'Duration must be 1–180 minutes';
      final n = double.tryParse(negative.value.trim().isEmpty ? '0' : negative.value.trim());
      if (n == null || n < 0 || n > 100) return 'Negative marks must be 0–100';
      if (total == 0) return 'Add at least one question';
      for (final s in sections.value) {
        for (var k = 0; k < s.questions.length; k++) {
          final q = s.questions[k];
          if (q.prompt.trim().isEmpty) return '${s.name} Q${k + 1}: question is empty';
          if (q.options.where((o) => o.trim().isNotEmpty).length < 2) return '${s.name} Q${k + 1}: needs 2+ options';
          if (!_answerOk(q)) return '${s.name} Q${k + 1}: select the correct answer';
        }
      }
      final opens = istToIso(opensDate.value, opensTime.value), closes = istToIso(closesDate.value, closesTime.value);
      if (opens != null && closes != null && !DateTime.parse(closes).isAfter(DateTime.parse(opens))) return 'The window must close after it opens';
      if (closes != null && DateTime.parse(closes).isBefore(DateTime.now())) return 'The closing time is in the past';
      return null;
    }

    Future<void> save() async {
      final problem = validate();
      if (problem != null) {
        toast.error(problem);
        return;
      }
      final batch = batches.data?.where((b) => b.id == batchId.value).firstOrNull;
      final opens = istToIso(opensDate.value, opensTime.value), closes = istToIso(closesDate.value, closesTime.value);
      final minutes = int.parse(duration.value.trim());
      if (editId == null) {
        final ok = await confirm(
          context,
          '$total questions · $minutes min · ${fmtNum(marks)} marks for ${batch?.name ?? 'the batch'}.\n'
          '${opens == null ? 'Students can start right away.' : 'Opens ${mockWhen(DateTime.parse(opens))}.'} Students are notified now.',
          title: 'Create mock test?',
          confirmLabel: 'Create',
        );
        if (!ok || !context.mounted) return;
      }
      final secs = [for (final s in sections.value) if (s.questions.isNotEmpty) s];
      final payload = [
        for (final s in secs)
          for (final q in s.questions)
            () {
              final kept = [for (var i = 0; i < q.options.length; i++) (o: q.options[i].trim(), i: i)].where((x) => x.o.isNotEmpty).toList();
              return MockQuestion(
                prompt: q.prompt.trim(),
                options: [for (final x in kept) x.o],
                correctIndex: kept.indexWhere((x) => x.i == q.correctIndex),
                points: q.points.round().clamp(1, 100).toDouble(),
                explanation: q.explanation?.trim(),
                chapterId: q.chapterId,
              ).toJson();
            }(),
      ];
      final singleDefault = secs.length == 1 && RegExp(r'^Section \d+$').hasMatch(secs.first.name);
      saving.value = true;
      try {
        final id = await supabase.rpc('mock_save_test', params: {
          'p_id': editId,
          'p_batch_id': batchId.value,
          'p_title': title.value.trim(),
          'p_description': notes.value.trim(),
          'p_questions': payload,
          'p_sections': singleDefault ? null : [for (final s in secs) MockSection(s.name, s.questions.length).toJson()],
          'p_duration': minutes,
          'p_negative': double.parse(negative.value.trim().isEmpty ? '0' : negative.value.trim()),
          'p_shuffle': shuffle.value,
          'p_opens_at': opens,
          'p_closes_at': closes,
        }).timeout(const Duration(seconds: 75));
        if (editId == null && batch != null) {
          try {
            await api<Object?>('/api/notifications/send', body: {
              'title': 'New mock test: ${title.value.trim()}',
              'message': '$total Qs · $minutes min${opens == null ? '' : ' · opens ${mockWhen(DateTime.parse(opens))}'}',
              'type': 'test',
              'priority': 'high',
              'relatedId': id,
              'link': '/student/mock-tests',
              'recipients': 'batch:${batch.id}',
            });
          } catch (_) {
            // Created; a failed alert must not report the create as failed.
          }
        }
        if (!context.mounted) return;
        dirty.value = false;
        haptics.successPattern();
        toast.success(editId == null ? 'Mock test created' : 'Mock test saved', editId == null ? 'Students of ${batch?.name ?? 'the batch'} were notified.' : null);
        Navigator.of(context).pop(true);
      } catch (e) {
        if (context.mounted) toast.error('Could not save', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Widget body;
    if (!loaded.value) {
      body = loadError.value == null
          ? const Column(spacing: Spacing.md, children: [SkeletonCard(lines: 4), SkeletonCard(lines: 6)])
          : isMissingSchema(loadError.value)
              ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: loadEdit)
              : ErrorState(error: loadError.value, onRetry: loadEdit);
    } else {
      final blist = batches.data ?? const <BatchLite>[];
      body = Column(
        key: ValueKey(formKey.value),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'Details'),
                AppInput(label: 'Title', placeholder: 'e.g. JEE Main Mock 3', value: title.value, onChanged: (v) {
                  title.value = v;
                  dirty.value = true;
                }, required: true, maxLength: 200),
                AppInput(label: 'Instructions (optional)', value: notes.value, onChanged: (v) {
                  notes.value = v;
                  dirty.value = true;
                }, multiline: true),
                AppSelect<String>(
                  label: 'Batch',
                  value: batchId.value,
                  disabled: editId != null,
                  options: [for (final b in blist) SelectOption(value: b.id, label: b.label)],
                  onChanged: (v) {
                    batchId.value = v;
                    dirty.value = true;
                  },
                  searchable: blist.length > 8,
                  hint: editId != null ? 'A mock test stays in its batch' : null,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [
                    Expanded(
                      child: AppInput(label: 'Minutes', value: duration.value, enabled: !locked.value, keyboardType: TextInputType.number, onChanged: (v) {
                        duration.value = v;
                        dirty.value = true;
                      }),
                    ),
                    Expanded(
                      child: AppInput(
                        label: '− per wrong',
                        value: negative.value,
                        enabled: !locked.value,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (v) {
                          negative.value = v;
                          dirty.value = true;
                        },
                      ),
                    ),
                  ],
                ),
                Row(
                  spacing: Spacing.sm,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText('Shuffle questions', variant: TextVariant.label),
                          AppText('Different order per student, within each section', variant: TextVariant.small, tone: TextTone.muted),
                        ],
                      ),
                    ),
                    Switch(
                      value: shuffle.value,
                      activeThumbColor: c.primary,
                      onChanged: locked.value
                          ? null
                          : (v) {
                              shuffle.value = v;
                              dirty.value = true;
                            },
                    ),
                  ],
                ),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'Window', subtitle: 'IST. Leave blank to open now / never close.'),
                _WhenRow(
                  label: 'Opens',
                  date: opensDate.value,
                  time: opensTime.value,
                  onDate: (v) {
                    opensDate.value = v;
                    dirty.value = true;
                  },
                  onTime: (v) {
                    opensTime.value = v;
                    dirty.value = true;
                  },
                  onClear: () => opensDate.value = null,
                ),
                _WhenRow(
                  label: 'Closes',
                  date: closesDate.value,
                  time: closesTime.value,
                  onDate: (v) {
                    closesDate.value = v;
                    dirty.value = true;
                  },
                  onTime: (v) {
                    closesTime.value = v;
                    dirty.value = true;
                  },
                  onClear: () => closesDate.value = null,
                ),
                const AppText('A student who starts late still gets the full duration, but never past the closing time.', variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                CardHeader(title: 'Sections & questions', subtitle: '$total Qs · ${fmtNum(marks)} marks'),
                if (locked.value)
                  const AppText('Students have started this test, so questions, sections, timing and marking are locked. You can still edit the title, instructions and window.', variant: TextVariant.small, tone: TextTone.warning),
                Segmented<int>(
                  value: current.value.clamp(0, sections.value.length - 1),
                  scrollable: true,
                  onChanged: (v) => current.value = v,
                  options: [for (var i = 0; i < sections.value.length; i++) SegmentOption(value: i, label: sections.value[i].name, count: sections.value[i].questions.length)],
                ),
                if (!locked.value)
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      AppButton(title: 'Section', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: addSection, icon: Icon(LucideIcons.plus, size: 14, color: c.foreground)),
                      AppButton(title: 'Rename', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => renameSection(current.value), icon: Icon(LucideIcons.pencil, size: 14, color: c.foreground)),
                      if (sections.value.length > 1)
                        AppButton(title: 'Delete section', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => removeSection(current.value), icon: Icon(LucideIcons.trash2, size: 14, color: c.destructive)),
                    ],
                  ),
                if (missing > 0) AppText('$missing question${missing == 1 ? '' : 's'} need a correct answer', variant: TextVariant.small, tone: TextTone.warning),
                if (sec.questions.isEmpty) AppText('No questions in ${sec.name} yet.', variant: TextVariant.small, tone: TextTone.muted),
                for (var k = 0; k < shown.visible.length; k++)
                  _QuestionRow(
                    key: ValueKey('${current.value}-$k-${shown.visible[k].prompt.hashCode}'),
                    index: k,
                    q: shown.visible[k],
                    onTap: locked.value ? null : () => editQuestion(k),
                  ),
                ShowMore(remaining: shown.remaining, pageSize: shown.pageSize, onTap: shown.showMore),
                if (!locked.value)
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      AppButton(title: 'Paste', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: paste, icon: Icon(LucideIcons.clipboardPaste, size: 15, color: c.foreground)),
                      AppButton(title: 'Question bank', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: bank, icon: Icon(LucideIcons.libraryBig, size: 15, color: c.foreground)),
                      AppButton(title: 'AI papers', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: aiPapers, icon: Icon(LucideIcons.sparkles, size: 15, color: c.foreground)),
                      AppButton(title: 'Write one', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: newQuestion, icon: Icon(LucideIcons.plus, size: 15, color: c.foreground)),
                    ],
                  ),
              ],
            ),
          ),
          AppButton(
            title: saving.value ? 'Saving…' : (editId == null ? 'Create & notify' : 'Save changes'),
            size: ButtonSize.lg,
            onPressed: saving.value ? null : save,
            loading: saving.value,
            fullWidth: true,
            icon: const Icon(LucideIcons.send, size: 18, color: Palette.white),
          ),
        ],
      );
    }

    return PopScope(
      canPop: !dirty.value || saving.value,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        if (await showConfirmDialog(context, title: 'Discard changes?', message: 'This mock test is not saved.', confirmLabel: 'Discard', destructive: true)) nav.pop(false);
      },
      child: Scaffold(
        backgroundColor: c.background,
        appBar: stackAppBar(context, ref, editId == null ? 'New mock test' : 'Edit mock test'),
        body: AppScreen(child: body),
      ),
    );
  }
}

class _WhenRow extends ConsumerWidget {
  final String label;
  final String? date, time;
  final ValueChanged<String> onDate, onTime;
  final VoidCallback onClear;
  const _WhenRow({required this.label, required this.date, required this.time, required this.onDate, required this.onTime, required this.onClear});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: Spacing.sm,
      children: [
        Expanded(flex: 3, child: DateField(label: label, value: date, placeholder: label == 'Opens' ? 'Now' : 'Never', onChanged: onDate)),
        if (date != null) ...[
          Expanded(flex: 2, child: DateField(mode: DateFieldMode.time, value: time, onChanged: onTime)),
          AppIconButton(label: 'Clear $label', size: 44, onPressed: onClear, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
        ],
      ],
    );
  }
}

class _QuestionRow extends ConsumerWidget {
  final int index;
  final MockQuestion q;
  final VoidCallback? onTap;
  const _QuestionRow({super.key, required this.index, required this.q, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final ok = _answerOk(q);
    return Tap(
      onTap: onTap,
      enabled: onTap != null,
      child: Container(
        padding: const EdgeInsets.all(Spacing.sm),
        decoration: BoxDecoration(color: c.surface, border: Border.all(color: ok ? c.border : Palette.amber[400]!), borderRadius: BorderRadius.circular(Radii.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            AppText('Q${index + 1}. ${q.prompt.isEmpty ? '(empty)' : q.prompt}', variant: TextVariant.body, maxLines: 2, overflow: TextOverflow.ellipsis),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                AppBadge(label: ok ? 'Ans ${optionLetter(q.correctIndex!)}' : 'No answer', tone: ok ? BadgeTone.success : BadgeTone.warning),
                AppBadge(label: '${fmtNum(q.points < 1 ? 1 : q.points)} mark${q.points == 1 ? '' : 's'}', tone: BadgeTone.neutral),
                if (q.chapterId != null) const AppBadge(label: 'Chapter tagged', tone: BadgeTone.primary),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QuestionSheet extends HookConsumerWidget {
  final MockQuestion question;
  final String batchId;
  const _QuestionSheet({required this.question, required this.batchId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final prompt = useState(question.prompt);
    final options = useState<List<String>>(capQuizOptions(question.options));
    final correct = useState<int?>(question.correctIndex);
    final points = useState(fmtNum(question.points < 1 ? 1 : question.points));
    final explanation = useState(question.explanation ?? '');
    final chapter = useState(question.chapterId);
    final optKey = useState(0);

    void done() {
      final p = int.tryParse(points.value.trim());
      if (prompt.value.trim().isEmpty) {
        toast.error('Enter the question');
        return;
      }
      if (p == null || p < 1 || p > 100) {
        toast.error('Marks must be a whole number 1–100');
        return;
      }
      Navigator.of(context).pop((
        q: MockQuestion(prompt: prompt.value, options: options.value, correctIndex: correct.value, points: p.toDouble(), explanation: explanation.value.trim().isEmpty ? null : explanation.value, chapterId: chapter.value),
        delete: false,
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Question', value: prompt.value, onChanged: (v) => prompt.value = v, multiline: true),
        Column(
          key: ValueKey(optKey.value),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.sm,
          children: [
            for (var k = 0; k < options.value.length; k++)
              Row(
                spacing: Spacing.sm,
                children: [
                  Tap(
                    semanticsLabel: 'Mark option ${optionLetter(k)} correct',
                    onTap: () => correct.value = k,
                    child: Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: correct.value == k ? Palette.emerald[600] : c.card,
                        border: Border.all(color: correct.value == k ? Palette.emerald[600]! : c.inputBorder, width: 2),
                      ),
                      child: correct.value == k ? const Icon(LucideIcons.check, size: 16, color: Palette.white) : AppText(optionLetter(k), variant: TextVariant.label),
                    ),
                  ),
                  Expanded(
                    child: AppInput(
                      placeholder: 'Option ${optionLetter(k)}',
                      value: options.value[k],
                      onChanged: (v) => options.value = [for (var i = 0; i < options.value.length; i++) i == k ? v : options.value[i]],
                    ),
                  ),
                  if (options.value.length > 2)
                    AppIconButton(
                      label: 'Remove option',
                      size: 36,
                      onPressed: () {
                        options.value = [for (var i = 0; i < options.value.length; i++) if (i != k) options.value[i]];
                        final cv = correct.value;
                        correct.value = cv == null || cv == k ? null : (cv > k ? cv - 1 : cv);
                        optKey.value++;
                      },
                      icon: Icon(LucideIcons.x, size: 14, color: c.mutedForeground),
                    ),
                ],
              ),
          ],
        ),
        if (options.value.length < kMaxQuizOptions)
          Align(
            alignment: Alignment.centerLeft,
            child: AppButton(title: 'Add option', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => options.value = [...options.value, ''], icon: Icon(LucideIcons.plus, size: 14, color: c.foreground)),
          ),
        AppText(correct.value == null ? 'Tap a letter to mark the correct answer' : 'Answer: ${optionLetter(correct.value!)}', variant: TextVariant.small, tone: correct.value == null ? TextTone.warning : TextTone.muted),
        AppInput(label: 'Marks for correct', value: points.value, onChanged: (v) => points.value = v, keyboardType: TextInputType.number),
        AppInput(label: 'Solution (optional)', value: explanation.value, onChanged: (v) => explanation.value = v, multiline: true),
        if (batchId.isNotEmpty) ChapterPickerField(batchId: batchId, value: chapter.value, onChanged: (id) => chapter.value = id),
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppButton(
                title: 'Delete',
                variant: ButtonVariant.destructive,
                onPressed: () => Navigator.of(context).pop((q: null, delete: true)),
                icon: const Icon(LucideIcons.trash2, size: 16, color: Palette.white),
              ),
            ),
            Expanded(child: AppButton(title: 'Done', onPressed: done, icon: const Icon(LucideIcons.check, size: 16, color: Palette.white))),
          ],
        ),
      ],
    );
  }
}

class _PasteSheet extends HookConsumerWidget {
  const _PasteSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = useState('');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(placeholder: '1. Question…\nA) …\nB) …\nC) …\nD) …\nAns: B', value: text.value, onChanged: (v) => text.value = v, multiline: true, minLines: 8),
        AppButton(title: 'Add questions', onPressed: text.value.trim().isEmpty ? null : () => Navigator.of(context).pop(text.value), fullWidth: true),
      ],
    );
  }
}

class _NameSheet extends HookConsumerWidget {
  final String initial;
  const _NameSheet({required this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = useState(initial);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Name', value: name.value, onChanged: (v) => name.value = v, maxLength: 40, autofocus: true),
        AppButton(title: 'Save', onPressed: name.value.trim().isEmpty ? null : () => Navigator.of(context).pop(name.value), fullWidth: true),
      ],
    );
  }
}

/// Lists recent rows of `ai_generated_papers` (built by the AI Paper Generator; tolerated when absent) and returns the
/// MCQs of the tapped paper.
class _AiPapersSheet extends HookConsumerWidget {
  const _AiPapersSheet();

  /// `paper` = {title, instructions, sections: [{title, type, questions: [{type, q, marks, options, answerIndex, answer, scheme}]}]}
  /// (backend src/lib/ai/paper.ts). Only MCQs with 2+ options and a valid answerIndex are usable in a mock test.
  static List<MockQuestion> extract(Map<String, dynamic> row) {
    final paper = asMap(row['paper']) ?? const {};
    final out = <MockQuestion>[];
    for (final sec in asList(paper['sections']) ?? const []) {
      if (sec is! Map) continue;
      for (final q in asList(sec['questions']) ?? const []) {
        if (q is! Map) continue;
        final options = asStringList(q['options']) ?? const [];
        final idx = asInt(q['answerIndex']);
        final prompt = '${q['q'] ?? ''}'.trim();
        if (prompt.isEmpty || options.length < 2 || options.length > kMaxQuizOptions || idx == null || idx < 0 || idx >= options.length) continue;
        final scheme = asStringList(q['scheme']) ?? const [];
        final answer = '${q['answer'] ?? ''}'.trim();
        out.add(MockQuestion(
          prompt: prompt,
          options: options,
          correctIndex: idx,
          points: ((asDouble(q['marks']) ?? 1).round().clamp(1, 100)).toDouble(),
          explanation: scheme.isNotEmpty ? scheme.join(' · ') : (answer.isEmpty ? null : answer),
        ));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final data = useAsyncData<List<Map<String, dynamic>>>(
      () async => await supabase.from('ai_generated_papers').select('id, title, subject, class_level, paper, created_at').order('created_at', ascending: false).limit(20),
      keys: const [],
    );
    final Widget body;
    if (data.error != null && data.data == null) {
      body = isMissingSchema(data.error)
          ? EmptyState(title: 'AI papers are not set up yet', description: 'Generate papers with AI Paper Generator once it is enabled.', icon: Icon(LucideIcons.sparkles, size: 26, color: c.mutedForeground))
          : ErrorState(error: data.error, onRetry: data.refetch);
    } else if (data.data == null) {
      body = const SkeletonList(count: 3, lines: 1);
    } else if (data.data!.isEmpty) {
      body = EmptyState(title: 'No AI papers yet', icon: Icon(LucideIcons.sparkles, size: 26, color: c.mutedForeground));
    } else {
      body = ListView.builder(
        shrinkWrap: true,
        itemCount: data.data!.length,
        itemBuilder: (_, i) {
          final row = data.data![i];
          final qs = extract(row);
          return ListRow(
            title: '${row['title'] ?? 'AI paper'}',
            subtitle: '${[if (row['subject'] != null) row['subject'], if (row['class_level'] != null) row['class_level']].join(' · ')}${row['subject'] != null || row['class_level'] != null ? ' · ' : ''}${qs.isEmpty ? 'no MCQs' : '${qs.length} MCQ${qs.length == 1 ? '' : 's'}'}',
            onTap: qs.isEmpty ? null : () => Navigator.of(context).pop(qs),
          );
        },
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [Flexible(child: body)]);
  }
}
