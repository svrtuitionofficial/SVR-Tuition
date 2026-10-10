import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../../auth/auth_provider.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_debounced.dart';
import '../../../lib/device_profile.dart';
import '../../../lib/haptics.dart';
import '../../../lib/isolates.dart';
import '../../../lib/quiz_parse.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

// Question bank = every question in the quizzes RLS lets this tutor read (no schema of its own).

const _letters = ['A', 'B', 'C', 'D', 'E', 'F'];
const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
const _autoCounts = [5, 10, 15, 20];
// Table/column/relationship not deployed yet → empty bank, no error toast.
const _schemaMissing = {'42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204', 'PGRST200'};

/// One past question tagged with its source quiz.
class BankQuestion {
  final String key;
  final ParsedQuestion question;
  final String quizId;
  final String quizTitle;
  final String subject;
  BankQuestion({required this.key, required this.question, required this.quizId, required this.quizTitle, required this.subject});

  late final String norm = normalizeQuestion(question.prompt);
  // Precomputed once so a search keystroke is a plain substring scan.
  late final String haystack = [norm, for (final o in question.options) o.toLowerCase(), quizTitle.toLowerCase()].join('\n');

  Map<String, dynamic> toJson() => {'key': key, 'q': question.toJson(), 'quizId': quizId, 'quizTitle': quizTitle, 'subject': subject};
  static BankQuestion? fromJson(Map<String, dynamic> j) {
    final q = parseBankQuestion(j['q']);
    if (q == null) return null;
    return BankQuestion(key: '${j['key']}', question: q, quizId: '${j['quizId']}', quizTitle: (j['quizTitle'] as String?) ?? '', subject: (j['subject'] as String?) ?? '');
  }
}

/// Lowercase + collapsed whitespace: the identity used for dedupe against the draft and within the bank.
String normalizeQuestion(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

String? _str(Object? v) => v is String ? v : v is num ? v.toString() : v is Map ? (v['text'] ?? v['label'] ?? v['value'])?.toString() : null;

/// One stored question JSON (`{prompt, options, correctIndex, points, explanation?}`) → ParsedQuestion, or null when
/// malformed. Blank options are dropped (correctIndex remapped, like the builder's save payload); >6 options or a
/// missing/blank answer are skipped since the editor can't represent them.
ParsedQuestion? parseBankQuestion(Object? raw) {
  if (raw is! Map) return null;
  final prompt = (_str(raw['prompt']) ?? _str(raw['question']) ?? '').trim();
  final opts = raw['options'];
  if (prompt.isEmpty || opts is! List) return null;
  final ci = raw['correctIndex'] ?? raw['correct_index'];
  final correct = ci is num ? ci.toInt() : ci is String ? (int.tryParse(ci) ?? -1) : -1;
  final kept = <String>[];
  var mapped = -1;
  for (var i = 0; i < opts.length; i++) {
    final o = _str(opts[i])?.trim() ?? '';
    if (o.isEmpty) continue;
    if (i == correct) mapped = kept.length;
    kept.add(o);
  }
  if (kept.length < 2 || kept.length > _letters.length || mapped < 0) return null;
  final pts = raw['points'];
  final p = pts is num ? pts.toInt() : 1;
  final expl = _str(raw['explanation'])?.trim();
  return ParsedQuestion(prompt: prompt, options: kept, correctIndex: mapped, points: p < 1 ? 1 : p, explanation: expl == null || expl.isEmpty ? null : expl);
}

/// Quiz rows (newest first) → flat, deduped bank. The first (newest) copy of a repeated question wins.
List<BankQuestion> flattenQuizBank(List<Map<String, dynamic>> quizzes) {
  final seen = <String>{};
  final out = <BankQuestion>[];
  for (final quiz in quizzes) {
    final id = '${quiz['id'] ?? ''}';
    var qs = quiz['questions'];
    if (qs is String) {
      try {
        qs = jsonDecode(qs);
      } catch (_) {
        continue;
      }
    }
    if (qs is! List) continue;
    final batch = quiz['batch'];
    final subject = ((batch is Map ? _str(batch['subject']) : null) ?? _str(quiz['subject']) ?? '').trim();
    final title = (_str(quiz['title']) ?? '').trim();
    for (var i = 0; i < qs.length; i++) {
      final q = parseBankQuestion(qs[i]);
      if (q == null) continue;
      final b = BankQuestion(key: '$id#$i', question: q, quizId: id, quizTitle: title.isEmpty ? 'Untitled test' : title, subject: subject);
      if (seen.add(b.norm)) out.add(b);
    }
  }
  return out;
}

/// Search (prompt / options / quiz title), subject + source-quiz filters, minus anything already in the draft.
List<BankQuestion> filterBank(List<BankQuestion> bank, {String query = '', String? subject, String? quizId, Set<String> exclude = const {}}) {
  final q = normalizeQuestion(query);
  return [
    for (final b in bank)
      if (!exclude.contains(b.norm) && (subject == null || b.subject == subject) && (quizId == null || b.quizId == quizId) && (q.isEmpty || b.haystack.contains(q))) b,
  ];
}

/// [n] distinct questions in random order (all of them when the pool is smaller). Pass a seeded [rng] for tests.
List<BankQuestion> pickRandom(List<BankQuestion> pool, int n, Random rng) => (List.of(pool)..shuffle(rng)).take(n).toList();

Future<List<BankQuestion>> _fetchBank() async {
  try {
    final rows = await supabase.from('quizzes').select('id, title, questions, created_at, batch:batches(subject)').order('created_at', ascending: false).limit(100);
    return await runHeavy(() => flattenQuizBank(rows), size: rows.length * 2048);
  } on PostgrestException catch (e) {
    if (_schemaMissing.contains(e.code)) return const [];
    rethrow;
  }
}

Future<void> showQuestionBankSheet(BuildContext context, {required Iterable<String> existingPrompts, required ValueChanged<List<ParsedQuestion>> onAdd}) => showAppSheet<void>(
      context,
      title: 'Question bank',
      subtitle: 'Reuse questions from your past tests',
      scroll: false,
      maxHeightFraction: 0.92,
      builder: (_) => QuestionBankSheet(existingPrompts: existingPrompts, onAdd: onAdd),
    );

enum _Mode { pick, auto }

class QuestionBankSheet extends HookConsumerWidget {
  final Iterable<String> existingPrompts;
  final ValueChanged<List<ParsedQuestion>> onAdd;
  const QuestionBankSheet({super.key, required this.existingPrompts, required this.onAdd});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final cacheExtent = ref.watch(perfProvider.select((p) => p.listCacheExtent));
    final uid = ref.watch(userIdProvider) ?? '';
    final mode = useState(_Mode.pick);
    final searchCtl = useTextEditingController();
    final query = useDebouncedText(searchCtl);
    final subject = useState<String?>(null);
    final quizId = useState<String?>(null);
    final selected = useState<Set<String>>(const {});
    final count = useState(10);
    final exclude = useMemoized(() => {for (final p in existingPrompts) normalizeQuestion(p)}, const []);

    final bank = useAsyncData<List<BankQuestion>>(
      _fetchBank,
      cacheKey: 'quiz-bank-v1:$uid',
      keys: [uid],
      refetchOnFocus: false,
      encode: (l) => [for (final b in l) b.toJson()],
      decode: (j) => [for (final m in (j as List)) ?BankQuestion.fromJson(Map<String, dynamic>.from(m as Map))],
    );
    final all = bank.data ?? const <BankQuestion>[];

    final subjects = useMemoized(() => {for (final b in all) if (b.subject.isNotEmpty) b.subject}.toList()..sort(), [all]);
    final sources = useMemoized(() {
      final m = <String, String>{};
      for (final b in all) {
        if (subject.value == null || b.subject == subject.value) m.putIfAbsent(b.quizId, () => b.quizTitle);
      }
      return m.entries.toList();
    }, [all, subject.value]);
    final hidden = useMemoized(() => all.where((b) => exclude.contains(b.norm)).length, [all]);
    final visible = useMemoized(() => filterBank(all, query: query, subject: subject.value, quizId: quizId.value, exclude: exclude), [all, query, subject.value, quizId.value]);
    final filtered = query.isNotEmpty || subject.value != null || quizId.value != null;

    void clearFilters() {
      searchCtl.clear();
      subject.value = null;
      quizId.value = null;
    }

    void finish(List<BankQuestion> picked) {
      if (picked.isEmpty) return;
      onAdd([for (final b in picked) b.question]);
      Navigator.of(context).pop();
    }

    void toggle(String key) {
      haptics.selection();
      final s = Set.of(selected.value);
      if (!s.remove(key)) s.add(key);
      selected.value = s;
    }

    final allVisibleSelected = visible.isNotEmpty && visible.every((b) => selected.value.contains(b.key));
    final autoN = min(count.value, visible.length);
    // Keyboard up on a small phone leaves little room: keep just search + results while typing.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;

    Widget chipRow(List<Widget> chips) => SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: chips.length,
            separatorBuilder: (_, _) => const SizedBox(width: Spacing.xs),
            itemBuilder: (_, i) => Center(child: chips[i]),
          ),
        );

    Widget body() {
      if (bank.loading && bank.data == null) return const SingleChildScrollView(physics: NeverScrollableScrollPhysics(), child: SkeletonList(count: 5));
      if (bank.error != null && bank.data == null) return SingleChildScrollView(child: ErrorState(error: bank.error, onRetry: bank.refetch));
      if (all.isEmpty) {
        return SingleChildScrollView(
          child: EmptyState(
            title: 'Your question bank is empty',
            description: 'Questions from tests you create land here. Paste or add questions, assign the test, then reuse them anytime.',
            icon: Icon(LucideIcons.libraryBig, size: 26, color: c.mutedForeground),
            actionLabel: 'Close',
            action: () => Navigator.of(context).pop(),
          ),
        );
      }
      if (visible.isEmpty) {
        return SingleChildScrollView(
          child: EmptyState(
            title: filtered ? 'No matching questions' : 'All bank questions are in this test',
            description: filtered ? 'Try another word or clear the filters.' : 'Every question from your past tests is already in the draft.',
            icon: Icon(LucideIcons.search, size: 26, color: c.mutedForeground),
            actionLabel: filtered ? 'Clear filters' : null,
            action: filtered ? clearFilters : null,
          ),
        );
      }
      if (mode.value == _Mode.auto) {
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              const AppText('How many questions?', variant: TextVariant.label),
              Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  for (final n in _autoCounts)
                    AppChip(
                      label: '$n',
                      selected: count.value == n,
                      outline: true,
                      onTap: () {
                        haptics.selection();
                        count.value = n;
                      },
                    ),
                ],
              ),
              AppText(
                visible.length < count.value
                    ? 'Only ${visible.length} matching question${visible.length == 1 ? '' : 's'} — all of them will be added.'
                    : 'Picks ${count.value} random questions from the ${visible.length} that match your search and filters.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
                style: _tabular,
              ),
            ],
          ),
        );
      }
      return ListView.builder(
        key: const PageStorageKey('question-bank'),
        itemCount: visible.length,
        addAutomaticKeepAlives: false,
        scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemBuilder: (_, i) {
          final b = visible[i];
          return Padding(
            key: ValueKey(b.key),
            padding: const EdgeInsets.only(bottom: Spacing.xs),
            child: _BankRow(item: b, selected: selected.value.contains(b.key), onToggle: () => toggle(b.key)),
          );
        },
      );
    }

    final filters = <Widget>[
      if (!typing)
        Segmented<_Mode>(
          value: mode.value,
          onChanged: (v) => mode.value = v,
          options: [SegmentOption(value: _Mode.pick, label: 'Pick', count: selected.value.isEmpty ? null : selected.value.length), const SegmentOption(value: _Mode.auto, label: 'Auto-generate')],
        ),
      if (all.isNotEmpty) ...[
        AppInput(
          controller: searchCtl,
          placeholder: 'Search questions, options, tests',
          textInputAction: TextInputAction.search,
          left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground),
          right: query.isEmpty
              ? null
              : Semantics(
                  button: true,
                  label: 'Clear search',
                  child: Tap(onTap: searchCtl.clear, child: SizedBox(width: 32, height: 32, child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground))),
                ),
        ),
        if (!typing && subjects.length > 1)
          chipRow([
            AppChip(label: 'All subjects', selected: subject.value == null, onTap: () => subject.value = null),
            for (final s in subjects)
              AppChip(
                label: s,
                selected: subject.value == s,
                onTap: () {
                  subject.value = subject.value == s ? null : s;
                  quizId.value = null;
                },
              ),
          ]),
        if (!typing && sources.length > 1)
          chipRow([
            AppChip(label: 'All tests', icon: LucideIcons.bookCopy, selected: quizId.value == null, onTap: () => quizId.value = null),
            for (final e in sources) AppChip(label: e.value, selected: quizId.value == e.key, onTap: () => quizId.value = quizId.value == e.key ? null : e.key),
          ]),
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppText(
                '${visible.length} question${visible.length == 1 ? '' : 's'}${hidden > 0 ? ' · $hidden already in draft' : ''}',
                variant: TextVariant.small,
                tone: TextTone.muted,
                maxLines: 1,
                style: _tabular,
              ),
            ),
            if (mode.value == _Mode.pick && visible.isNotEmpty)
              AppButton(
                title: allVisibleSelected ? 'Clear' : 'Select all',
                size: ButtonSize.sm,
                variant: ButtonVariant.ghost,
                onPressed: () {
                  haptics.selection();
                  final s = Set.of(selected.value);
                  for (final b in visible) {
                    allVisibleSelected ? s.remove(b.key) : s.add(b.key);
                  }
                  selected.value = s;
                },
              ),
          ],
        ),
      ],
    ];
    final Widget? footer = typing
        ? null
        : mode.value == _Mode.pick
            ? AppButton(
                title: selected.value.isEmpty ? 'Select questions to add' : 'Add ${selected.value.length} question${selected.value.length == 1 ? '' : 's'}',
                disabled: selected.value.isEmpty,
                fullWidth: true,
                color: Palette.violet[600],
                icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
                onPressed: () => finish([for (final b in all) if (selected.value.contains(b.key)) b]),
              )
            : AppButton(
                title: autoN == 0 ? 'No questions to pick' : 'Add $autoN random question${autoN == 1 ? '' : 's'}',
                disabled: autoN == 0,
                fullWidth: true,
                color: Palette.violet[600],
                icon: const Icon(LucideIcons.shuffle, size: 16, color: Palette.white),
                onPressed: () => finish(pickRandom(visible, count.value, Random())),
              );
    // Phone landscape: the sheet is ~330 dp tall and the stacked filters alone would overflow it. Filters + action
    // go in a scrolling left pane, results on the right.
    if (MediaQuery.sizeOf(context).height < 500) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: filters))),
                ?footer,
              ],
            ),
          ),
          Expanded(child: body()),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        ...filters,
        Expanded(child: body()),
        ?footer,
      ],
    );
  }
}

class _BankRow extends ConsumerWidget {
  final BankQuestion item;
  final bool selected;
  final VoidCallback onToggle;
  const _BankRow({required this.item, required this.selected, required this.onToggle});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final q = item.question;
    final ans = '${_letters[q.correctIndex]}. ${q.options[q.correctIndex]}';
    final source = item.subject.isEmpty ? item.quizTitle : '${item.quizTitle} · ${item.subject}';
    return Semantics(
      checked: selected,
      label: q.prompt,
      excludeSemantics: true,
      child: Tap(
        onTap: onToggle,
        haptic: false,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.all(Spacing.sm),
          decoration: BoxDecoration(
            color: selected ? (isDark ? const Color.fromRGBO(139, 92, 246, 0.18) : Palette.violet[50]) : c.surface,
            border: Border.all(color: selected ? Palette.violet[500]! : c.border),
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Container(
                width: 22,
                height: 22,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: selected ? Palette.violet[600] : Colors.transparent,
                  border: Border.all(color: selected ? Palette.violet[600]! : c.inputBorder, width: 2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: selected ? const Icon(LucideIcons.check, size: 14, color: Palette.white) : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(q.prompt, variant: TextVariant.label, maxLines: 3),
                    AppText('Ans: $ans', variant: TextVariant.small, color: Palette.emerald[600], maxLines: 1),
                    AppText('${q.options.length} options · ${q.points} pt${q.points == 1 ? '' : 's'} · $source', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, style: _tabular),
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
