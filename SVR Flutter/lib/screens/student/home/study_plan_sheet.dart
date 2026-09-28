import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/study_plan.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

/// Topic checklist for one exam / test paper, kept on this phone. Resolves when the sheet closes.
Future<void> showStudyPlanSheet(
  BuildContext context, {
  required String uid,
  required String planId,
  required String title,
  String? subtitle,
  String? description,
}) => showAppSheet<void>(
  context,
  title: 'Study plan',
  subtitle: subtitle == null ? title : '$title · $subtitle',
  builder: (_) => StudyPlanEditor(uid: uid, planId: planId, description: description),
);

class StudyPlanEditor extends HookConsumerWidget {
  final String uid, planId;
  final String? description;
  const StudyPlanEditor({super.key, required this.uid, required this.planId, this.description});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final initial = useMemoized(() => loadStudyPlan(uid, planId, description), [uid, planId]);
    final items = useState<List<StudyItem>>(initial);
    final input = useTextEditingController();
    final p = studyProgress(items.value);

    void commit(List<StudyItem> next) {
      items.value = next;
      unawaited(saveStudyPlan(uid, planId, next));
    }

    void add() {
      final t = input.text.trim();
      if (t.isEmpty || items.value.length >= studyPlanMaxItems) return;
      commit([...items.value, StudyItem(t.length > studyTopicMaxLength ? t.substring(0, studyTopicMaxLength) : t)]);
      input.clear();
    }

    Future<void> rename(int i) async {
      final next = await showDialog<String>(
        context: context,
        builder: (_) => _RenameDialog(text: items.value[i].text),
      );
      if (next == null || next.trim().isEmpty || !context.mounted) return;
      final list = [...items.value];
      list[i] = list[i].copyWith(text: next.trim());
      commit(list);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppText(
                p.total == 0 ? 'Add the topics you need to revise' : '${p.done} of ${p.total} topics done',
                variant: TextVariant.label,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (p.total > 0) AppText('${(p.done * 100 / p.total).round()}%', variant: TextVariant.label, color: c.primary, fontWeight: FontWeight.w800),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(Radii.full),
          child: LinearProgressIndicator(value: p.total == 0 ? 0 : p.done / p.total, minHeight: 8, backgroundColor: c.muted, color: Palette.emerald[500]),
        ),
        if (items.value.isEmpty)
          AppCard(
            child: AppText(
              'No topics yet. Add each chapter or topic below, then tick it off as you revise.',
              variant: TextVariant.caption,
              tone: TextTone.muted,
            ),
          )
        else
          for (var i = 0; i < items.value.length; i++)
            _TopicRow(
              key: ValueKey('$i:${items.value[i].text}'),
              item: items.value[i],
              onToggle: () {
                final list = [...items.value];
                list[i] = list[i].copyWith(done: !list[i].done);
                commit(list);
              },
              onRename: () => rename(i),
              onRemove: () => commit([...items.value]..removeAt(i)),
            ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: AppInput(
                controller: input,
                placeholder: 'Add a topic',
                maxLength: studyTopicMaxLength,
                textInputAction: TextInputAction.done,
                onSubmitted: add,
              ),
            ),
            AppIconButton(
              icon: Icon(LucideIcons.plus, size: 20, color: c.primaryForeground),
              color: c.primary,
              accessibilityLabel: 'Add topic',
              onPressed: add,
            ),
          ],
        ),
      ],
    );
  }
}

class _TopicRow extends ConsumerWidget {
  final StudyItem item;
  final VoidCallback onToggle, onRename, onRemove;
  const _TopicRow({super.key, required this.item, required this.onToggle, required this.onRename, required this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      constraints: const BoxConstraints(minHeight: kTouchTarget),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: c.cardBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              checked: item.done,
              button: true,
              label: item.text,
              child: InkWell(
                onTap: onToggle,
                onLongPress: onRename,
                borderRadius: BorderRadius.circular(Radii.lg),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      Icon(item.done ? LucideIcons.circleCheck : LucideIcons.circle, size: 20, color: item.done ? Palette.emerald[500] : c.mutedForeground),
                      Expanded(
                        child: ExcludeSemantics(
                          child: AppText(
                            item.text,
                            variant: TextVariant.body,
                            tone: item.done ? TextTone.muted : TextTone.defaultTone,
                            style: item.done ? const TextStyle(decoration: TextDecoration.lineThrough) : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AppIconButton(
            icon: Icon(LucideIcons.pen, size: 16, color: c.mutedForeground),
            accessibilityLabel: 'Rename topic',
            onPressed: onRename,
          ),
          AppIconButton(
            icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
            accessibilityLabel: 'Remove topic',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _RenameDialog extends HookWidget {
  final String text;
  const _RenameDialog({required this.text});

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController(text: text);
    void save() => Navigator.of(context).pop(ctl.text);
    return AlertDialog(
      title: const Text('Rename topic'),
      content: TextField(controller: ctl, autofocus: true, maxLength: studyTopicMaxLength, textInputAction: TextInputAction.done, onSubmitted: (_) => save()),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: save, child: const Text('Save')),
      ],
    );
  }
}

/// "Study plan · 2/5" action for an exam row; re-reads its progress when the sheet closes.
class StudyPlanButton extends HookConsumerWidget {
  final String uid, planId, title;
  final String? subtitle, description;
  const StudyPlanButton({super.key, required this.uid, required this.planId, required this.title, this.subtitle, this.description});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final rev = useState(0);
    final p = useMemoized(() => studyProgress(loadStudyPlan(uid, planId, description)), [uid, planId, rev.value]);
    return AppButton(
      title: p.total == 0 ? 'Study plan' : 'Study plan · ${p.done}/${p.total}',
      variant: ButtonVariant.outline,
      size: ButtonSize.sm,
      icon: Icon(LucideIcons.listChecks, size: 14, color: c.primary),
      onPressed: () async {
        await showStudyPlanSheet(context, uid: uid, planId: planId, title: title, subtitle: subtitle, description: description);
        if (context.mounted) rev.value++;
      },
    );
  }
}
