import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../core/retry.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../models/models.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// One curated row of `doubt_faqs` (migration 20261004): question + answer only, never the asker.
class BatchFaq {
  final String id, batchId, question, answer;
  final String? doubtId, subject, chapter, createdAt;
  const BatchFaq({required this.id, required this.batchId, required this.question, required this.answer, this.doubtId, this.subject, this.chapter, this.createdAt});

  factory BatchFaq.fromJson(Map<String, dynamic> j) => BatchFaq(
        id: (j['id'] ?? '').toString(),
        batchId: (j['batch_id'] ?? '').toString(),
        question: (j['question'] ?? '').toString(),
        answer: (j['answer'] ?? '').toString(),
        doubtId: j['doubt_id'] as String?,
        subject: j['subject'] as String?,
        chapter: j['chapter'] as String?,
        createdAt: j['created_at'] as String?,
      );
  Map<String, dynamic> toJson() => {'id': id, 'batch_id': batchId, 'question': question, 'answer': answer, 'doubt_id': doubtId, 'subject': subject, 'chapter': chapter, 'created_at': createdAt};

  String get topic => [subject, chapter].where((s) => s != null && s.isNotEmpty).join(' · ');
}

const _cols = 'id, batch_id, doubt_id, subject, chapter, question, answer, created_at';

/// Table/column/RPC not deployed yet (migration not applied): the FAQ feature hides itself.
bool isMissingSchema(Object e) => e is PostgrestException && const {'42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'}.contains(e.code);

const _stop = {
  'the', 'an', 'is', 'are', 'was', 'what', 'how', 'why', 'when', 'where', 'which', 'to', 'of', 'in', 'on', 'and', 'or', 'for', 'do', 'does', 'did', 'can', 'it', 'this', 'that',
  'my', 'me', 'with', 'be', 'we', 'you', 'not', 'dont', 'didnt', 'cant', 'understand', 'understanding', 'please', 'sir', 'mam', 'maam', 'question', 'doubt', 'from', 'get', 'got', 'its',
  'there', 'here', 'about', 'have', 'has', 'into', 'than', 'then', 'so', 'if', 'at', 'by', 'as', 'no', 'all', 'any', 'one', 'solve', 'explain', 'answer',
};

/// Lowercased content words, crude plural strip ("equations" ~ "equation").
Set<String> faqTokens(String s) => {
      for (final t in s.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
        if (t.length > 1 && !_stop.contains(t)) t.length > 3 && t.endsWith('s') && !t.endsWith('ss') ? t.substring(0, t.length - 1) : t,
    };

/// Up to [limit] FAQs sharing words with [query], best overlap first (ties keep the input order, i.e. newest).
/// A hit needs 2+ shared words, or half the query's words for one/two-word queries.
/// ponytail: bag-of-words overlap over ≤50 rows, no ranking model; swap in Postgres full-text search if FAQs grow past a few hundred per batch.
List<BatchFaq> matchFaqs(String query, List<BatchFaq> faqs, {int limit = 3}) {
  final q = faqTokens(query);
  if (q.isEmpty) return const [];
  final scored = <({BatchFaq faq, int hits, int i})>[];
  for (var i = 0; i < faqs.length; i++) {
    final f = faqs[i];
    final hits = faqTokens('${f.question} ${f.subject ?? ''} ${f.chapter ?? ''}').intersection(q).length;
    if (hits >= 2 || (hits > 0 && hits * 2 >= q.length)) scored.add((faq: f, hits: hits, i: i));
  }
  scored.sort((a, b) => a.hits != b.hits ? b.hits - a.hits : a.i - b.i);
  return [for (final s in scored.take(limit)) s.faq];
}

/// Every FAQ the viewer may read (RLS scopes to their batches). Missing table → empty, so callers just hide.
AsyncData<List<BatchFaq>> useBatchFaqs(String uid) => useAsyncData<List<BatchFaq>>(
      () async {
        try {
          final rows = await supabase.from('doubt_faqs').select(_cols).order('created_at', ascending: false).limit(50);
          return rows.map(BatchFaq.fromJson).toList();
        } catch (e) {
          if (isMissingSchema(e)) return const [];
          rethrow;
        }
      },
      cacheKey: 'doubt-faqs:v1:$uid',
      keys: [uid],
      encode: (l) => l.map((f) => f.toJson()).toList(),
      decode: (j) => (asList(j) ?? []).map((e) => BatchFaq.fromJson(asMap(e)!)).toList(),
    );

/// The FAQ pinned from one doubt. `available: false` when the table is not deployed.
Future<({bool available, BatchFaq? faq})> fetchDoubtFaq(String doubtId) async {
  try {
    final row = await supabase.from('doubt_faqs').select(_cols).eq('doubt_id', doubtId).limit(1).maybeSingle();
    return (available: true, faq: row == null ? null : BatchFaq.fromJson(row));
  } catch (e) {
    if (isMissingSchema(e)) return (available: false, faq: null);
    rethrow;
  }
}

/// Confirm, then delete with optimistic [onRemove] and [onRestore] rollback.
Future<void> unpinFaq(BuildContext context, WidgetRef ref, BatchFaq faq, {required VoidCallback onRemove, required VoidCallback onRestore}) async {
  final toast = ref.read(toastProvider);
  if (!await confirm(context, 'Students in this batch will no longer see this answer.', title: 'Unpin FAQ?', confirmLabel: 'Unpin', destructive: true)) return;
  onRemove();
  try {
    await supabase.from('doubt_faqs').delete().eq('id', faq.id);
    haptics.lightClick();
    toast.success('Removed from batch FAQ');
  } catch (e) {
    onRestore();
    toast.error(errorMessage(e, 'Could not unpin'));
  }
}

/// Pin (insert) or edit (update) sheet. Resolves to the saved row, plus whether to resolve the source doubt.
Future<({BatchFaq faq, bool resolve})?> showFaqEditor(
  BuildContext context, {
  required String batchId,
  String? doubtId,
  String? subject,
  String? chapter,
  required String question,
  required String answer,
  BatchFaq? existing,
  bool offerResolve = false,
}) =>
    showAppSheet<({BatchFaq faq, bool resolve})>(
      context,
      title: existing == null ? 'Pin as batch FAQ' : 'Edit FAQ',
      subtitle: 'Everyone in this batch can read it',
      builder: (_) => _FaqEditorSheet(batchId: batchId, doubtId: doubtId, subject: subject, chapter: chapter, question: question, answer: answer, existing: existing, offerResolve: offerResolve),
    );

class _FaqEditorSheet extends HookConsumerWidget {
  final String batchId, question, answer;
  final String? doubtId, subject, chapter;
  final BatchFaq? existing;
  final bool offerResolve;
  const _FaqEditorSheet({required this.batchId, required this.question, required this.answer, this.doubtId, this.subject, this.chapter, this.existing, this.offerResolve = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final q = useState(question);
    final a = useState(answer);
    final resolve = useState(offerResolve);
    final saving = useState(false);

    Future<void> save() async {
      if (q.value.trim().length < 5 || a.value.trim().isEmpty) {
        toast.error('Add both the question and the answer');
        return;
      }
      saving.value = true;
      try {
        final patch = {'question': q.value.trim(), 'answer': a.value.trim()};
        final row = existing == null
            ? await supabase.from('doubt_faqs').insert({...patch, 'batch_id': batchId, 'doubt_id': doubtId, 'subject': subject, 'chapter': chapter}).select(_cols).single()
            : await supabase.from('doubt_faqs').update(patch).eq('id', existing!.id).select(_cols).single();
        haptics.successPattern();
        toast.success(existing == null ? 'Pinned to batch FAQ' : 'FAQ updated');
        if (context.mounted) Navigator.of(context).pop((faq: BatchFaq.fromJson(row), resolve: offerResolve && resolve.value));
      } catch (e) {
        toast.error(e is PostgrestException && e.code == '23505' ? 'This doubt is already pinned. Pull to refresh.' : errorMessage(e, 'Could not save FAQ'));
        if (context.mounted) saving.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppInput(label: 'Question', required: true, value: q.value, onChanged: (v) => q.value = v, multiline: true, minLines: 2, hint: 'Remove names or personal details: the whole batch sees this.'),
          AppInput(label: 'Answer', required: true, value: a.value, onChanged: (v) => a.value = v, multiline: true, minLines: 4, placeholder: 'The explanation students should read'),
          if (offerResolve)
            Tap(
              onTap: () => resolve.value = !resolve.value,
              semanticsLabel: 'Also mark this doubt resolved',
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: kTouchTarget),
                child: Row(
                  children: [
                    Checkbox.adaptive(value: resolve.value, onChanged: (v) => resolve.value = v ?? false, activeColor: c.primary),
                    const Expanded(child: AppText('Also mark this doubt resolved', variant: TextVariant.label)),
                  ],
                ),
              ),
            ),
          Row(
            spacing: Spacing.md,
            children: [
              Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value)),
              Expanded(child: AppButton(title: existing == null ? 'Pin FAQ' : 'Save', onPressed: save, loading: saving.value, icon: const Icon(LucideIcons.pin, size: 16, color: Palette.white))),
            ],
          ),
        ],
      ),
    );
  }
}

/// Collapsible "Batch FAQ" card at the top of the Doubt Desk. Renders nothing until there is at least one FAQ
/// (also covers the migration not being applied). [canManage] adds Edit / Unpin per row (tutor, admin).
class BatchFaqSection extends HookConsumerWidget {
  final AsyncData<List<BatchFaq>> state;
  final bool canManage;
  final Map<String, String> batchNames;
  const BatchFaqSection({super.key, required this.state, required this.canManage, this.batchNames = const {}});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final open = useState(false);
    final query = useState('');
    final faqs = state.data ?? const <BatchFaq>[];
    final shown = useMemoized(() {
      final t = query.value.trim().toLowerCase();
      if (t.isEmpty) return faqs;
      return faqs.where((f) => '${f.question} ${f.answer} ${f.topic}'.toLowerCase().contains(t)).toList();
    }, [faqs, query.value]);
    final rows = useWindowed(shown, pageSize: 10);
    if (faqs.isEmpty) return const SizedBox.shrink();
    final accent = isDark ? Palette.amber[400]! : Palette.amber[600]!;

    Future<void> edit(BatchFaq f) async {
      final res = await showFaqEditor(context, batchId: f.batchId, question: f.question, answer: f.answer, existing: f);
      if (res != null) state.setData((prev) => [for (final x in prev ?? const <BatchFaq>[]) x.id == f.id ? res.faq : x]);
    }

    void unpin(BatchFaq f) {
      final before = state.data ?? const <BatchFaq>[];
      unpinFaq(context, ref, f,
          onRemove: () => state.setData((prev) => (prev ?? const <BatchFaq>[]).where((x) => x.id != f.id).toList()),
          onRestore: () => state.setData((_) => before));
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Tap(
            onTap: () {
              haptics.selection();
              open.value = !open.value;
            },
            semanticsLabel: open.value ? 'Collapse batch FAQ' : 'Expand batch FAQ',
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kTouchTarget),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.lightbulb, size: 20, color: accent),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppText('Batch FAQ', variant: TextVariant.subheading),
                        AppText(
                          canManage ? '${faqs.length} pinned · students see these before asking' : '${faqs.length} answered by your tutor · check before asking',
                          variant: TextVariant.small,
                          tone: TextTone.muted,
                          maxLines: 2,
                          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                        ),
                      ],
                    ),
                  ),
                  Icon(open.value ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: c.mutedForeground),
                ],
              ),
            ),
          ),
          if (open.value) ...[
            if (faqs.length > 5)
              AppInput(placeholder: 'Search FAQ', value: query.value, onChanged: (v) => query.value = v, left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground), textInputAction: TextInputAction.search),
            if (shown.isEmpty) AppText('Nothing matches "${query.value.trim()}". Ask it as a doubt instead.', variant: TextVariant.caption, tone: TextTone.muted),
            for (final f in rows.visible)
              FaqTile(
                key: ValueKey(f.id),
                faq: f,
                batchName: batchNames[f.batchId],
                onEdit: canManage ? () => edit(f) : null,
                onUnpin: canManage ? () => unpin(f) : null,
              ),
            ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
          ],
        ],
      ),
    );
  }
}

/// One FAQ: question always visible, tap to reveal the answer. Expansion is row-local so a tap rebuilds one row.
class FaqTile extends HookConsumerWidget {
  final BatchFaq faq;
  final String? batchName;
  final VoidCallback? onEdit;
  final VoidCallback? onUnpin;
  const FaqTile({super.key, required this.faq, this.batchName, this.onEdit, this.onUnpin});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final expanded = useState(false);
    final meta = [faq.topic, batchName ?? ''].where((s) => s.isNotEmpty).join(' · ');
    final accent = isDark ? Palette.teal[500]! : Palette.teal[600]!;

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.lg)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Tap(
              onTap: () {
                haptics.selection();
                expanded.value = !expanded.value;
              },
              semanticsLabel: '${expanded.value ? 'Hide' : 'Show'} answer: ${faq.question}',
              child: Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          if (meta.isNotEmpty) AppText(meta, variant: TextVariant.small, color: accent, fontWeight: FontWeight.w700, maxLines: 1),
                          AppText(faq.question, variant: TextVariant.label, maxLines: expanded.value ? null : 2),
                        ],
                      ),
                    ),
                    Icon(expanded.value ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 16, color: c.mutedForeground),
                  ],
                ),
              ),
            ),
            if (expanded.value)
              Padding(
                padding: const EdgeInsets.fromLTRB(Spacing.md, 0, Spacing.md, Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    SelectableText(faq.answer, style: TextStyle(color: c.foreground, fontSize: FontSizes.sm, height: 1.45)),
                    if (onEdit != null || onUnpin != null)
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          if (onEdit != null) Expanded(child: AppButton(title: 'Edit', variant: ButtonVariant.outline, onPressed: onEdit, icon: Icon(LucideIcons.squarePen, size: 16, color: c.foreground))),
                          if (onUnpin != null) Expanded(child: AppButton(title: 'Unpin', variant: ButtonVariant.outline, onPressed: onUnpin, icon: Icon(LucideIcons.pinOff, size: 16, color: c.foreground))),
                        ],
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

/// "Already answered?" strip under the Ask-a-doubt question box: up to 3 FAQs matching what the student is typing
/// (debounced so matching does not run per keystroke).
/// Debounced FAQ matches for the student's draft question (empty until typing pauses).
List<BatchFaq> useFaqMatches(String query, List<BatchFaq> faqs) {
  final debounced = useState(query);
  useEffect(() {
    final t = Timer(const Duration(milliseconds: 350), () => debounced.value = query);
    return t.cancel;
  }, [query]);
  return useMemoized(() => faqs.isEmpty ? const <BatchFaq>[] : matchFaqs(debounced.value, faqs), [debounced.value, faqs]);
}

/// "Already answered?" card. The caller renders it only when [matches] is non-empty, so an empty card never
/// adds a Column gap to the student's Ask sheet.
class FaqSuggestions extends ConsumerWidget {
  final List<BatchFaq> matches;
  const FaqSuggestions({super.key, required this.matches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);

    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: isDark ? c.card : Palette.amber[50],
        border: Border.all(color: isDark ? c.cardBorder : Palette.amber[200]!),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.lightbulb, size: 16, color: isDark ? Palette.amber[400] : Palette.amber[600]),
              const Expanded(child: AppText('Already answered?', variant: TextVariant.label, fontWeight: FontWeight.w700)),
            ],
          ),
          const AppText('Your tutor has explained these for the batch. Tap to read.', variant: TextVariant.small, tone: TextTone.muted),
          for (final f in matches) FaqTile(key: ValueKey(f.id), faq: f),
        ],
      ),
    );
  }
}
