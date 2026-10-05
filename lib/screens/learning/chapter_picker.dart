import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../hooks/use_async_data.dart';
import '../../lib/haptics.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'learning_data.dart';
import 'learning_logic.dart';

/// Result of [showChapterPicker]: `chapter == null` means "No chapter" was picked (clear the tag).
class ChapterPick {
  final SyllabusChapter? chapter;
  const ChapterPick(this.chapter);
}

String _cacheKey(String batchId) => 'syllabus-chapters:$batchId';

AsyncData<List<SyllabusChapter>> useBatchChapters(String batchId) => useAsyncData<List<SyllabusChapter>>(
      () => fetchChapters(batchId),
      cacheKey: _cacheKey(batchId),
      keys: [batchId],
      enabled: batchId.isNotEmpty,
      refetchOnFocus: false,
      encode: (l) => [for (final c in l) c.toJson()],
      decode: (j) => [for (final c in (j as List)) SyllabusChapter.fromJson(Map<String, dynamic>.from(c as Map))],
    );

/// Pick one chapter of [batchId]'s syllabus. Null when dismissed.
Future<ChapterPick?> showChapterPicker(BuildContext context, {required String batchId, String? selectedId, String title = 'Tag chapter'}) =>
    showAppSheet<ChapterPick>(
      context,
      title: title,
      subtitle: 'Mastery and practice quizzes use this tag',
      scroll: false,
      maxHeightFraction: 0.85,
      builder: (_) => _ChapterPickerSheet(batchId: batchId, selectedId: selectedId),
    );

/// Drop-in field for exam / quiz editors: shows the tagged chapter and opens [showChapterPicker].
/// `ChapterPickerField(batchId: exam.batchId, value: exam.chapterId, onChanged: (id) => …)` — `id == null` clears.
class ChapterPickerField extends HookConsumerWidget {
  final String batchId;
  final String? value;
  final ValueChanged<String?> onChanged;
  final String? label;
  final bool enabled;
  const ChapterPickerField({super.key, required this.batchId, required this.value, required this.onChanged, this.label = 'Chapter', this.enabled = true});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final chapters = useBatchChapters(batchId);
    final current = value == null ? null : chapters.data?.where((x) => x.id == value).firstOrNull;
    final text = value == null ? 'No chapter' : (current?.label ?? (chapters.loading ? 'Loading…' : 'Chapter'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        if (label != null) FieldLabel(label!),
        FieldTrigger(
          disabled: !enabled || batchId.isEmpty,
          semanticsLabel: '${label ?? 'Chapter'}: $text',
          onTap: () async {
            final pick = await showChapterPicker(context, batchId: batchId, selectedId: value);
            if (pick != null) onChanged(pick.chapter?.id);
          },
          child: Row(
            spacing: Spacing.sm,
            children: [
              Icon(LucideIcons.bookMarked, size: 16, color: c.mutedForeground),
              Expanded(child: AppText(text, maxLines: 1, overflow: TextOverflow.ellipsis, tone: value == null ? TextTone.muted : TextTone.defaultTone)),
              Icon(LucideIcons.chevronDown, size: 16, color: c.mutedForeground),
            ],
          ),
        ),
      ],
    );
  }
}

class _ChapterPickerSheet extends HookConsumerWidget {
  final String batchId;
  final String? selectedId;
  const _ChapterPickerSheet({required this.batchId, this.selectedId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final data = useBatchChapters(batchId);
    final query = useState('');
    final all = data.data ?? const <SyllabusChapter>[];
    final q = query.value.trim().toLowerCase();
    final shown = q.isEmpty ? all : all.where((x) => x.label.toLowerCase().contains(q) || (x.subject ?? '').toLowerCase().contains(q)).toList();

    Widget row({required String title, String? subtitle, required bool selected, required VoidCallback onTap}) => Tap(
          onTap: () {
            haptics.selection();
            onTap();
          },
          haptic: false,
          child: Container(
            constraints: const BoxConstraints(minHeight: kTouchTarget),
            margin: const EdgeInsets.only(bottom: Spacing.xs),
            padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
            decoration: BoxDecoration(
              color: selected ? c.primary.withValues(alpha: 0.10) : c.surface,
              border: Border.all(color: selected ? c.primary : c.border),
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      AppText(title, variant: TextVariant.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (subtitle != null) AppText(subtitle, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ],
                  ),
                ),
                if (selected) Icon(LucideIcons.check, size: 18, color: c.primary),
              ],
            ),
          ),
        );

    final Widget body;
    if (data.loading && data.data == null) {
      body = const SkeletonList(count: 4, lines: 1);
    } else if (data.error != null && data.data == null) {
      body = isMissingSchema(data.error)
          ? SetupNeededState(migration: kLearningMigration, feature: 'Syllabus', onRetry: data.refetch)
          : ErrorState(error: data.error, onRetry: data.refetch);
    } else if (all.isEmpty) {
      body = EmptyState(
        title: 'No chapters yet',
        description: 'Add this batch\'s syllabus in Syllabus Tracker, then tag tests with its chapters.',
        icon: Icon(LucideIcons.listTodo, size: 26, color: c.mutedForeground),
      );
    } else {
      body = ListView.builder(
        shrinkWrap: true,
        itemCount: shown.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) return row(title: 'No chapter', selected: selectedId == null, onTap: () => Navigator.of(context).pop(const ChapterPick(null)));
          final ch = shown[i - 1];
          return row(
            title: ch.label,
            subtitle: ch.subject?.isNotEmpty == true ? ch.subject : null,
            selected: ch.id == selectedId,
            onTap: () => Navigator.of(context).pop(ChapterPick(ch)),
          );
        },
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        if (all.length > 8) AppInput(placeholder: 'Search chapters', value: query.value, onChanged: (v) => query.value = v, left: Icon(LucideIcons.search, size: 16, color: c.mutedForeground)),
        Flexible(child: body),
      ],
    );
  }
}
