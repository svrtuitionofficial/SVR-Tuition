import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'rewards_data.dart';

/// Create / edit a store item. Pops true when saved.
class RewardItemSheet extends HookConsumerWidget {
  final RewardItem? item;
  const RewardItemSheet({super.key, this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final name = useTextEditingController(text: item?.name ?? '');
    final desc = useTextEditingController(text: item?.description ?? '');
    final cost = useTextEditingController(text: item == null ? '' : '${item!.cost}');
    final stock = useTextEditingController(text: item?.stock == null ? '' : '${item!.stock}');
    final image = useTextEditingController(text: item?.imageUrl ?? '');
    final active = useState(item?.isActive ?? true);
    final errors = useState<Map<String, String>>({});
    final saving = useState(false);

    Future<void> save() async {
      final e = validateRewardItem(name: name.text, cost: cost.text, stock: stock.text, imageUrl: image.text);
      errors.value = e;
      if (e.isNotEmpty) return;
      saving.value = true;
      final row = {
        'name': name.text.trim(),
        'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
        'cost_points': int.parse(cost.text.trim()),
        'stock': stock.text.trim().isEmpty ? null : int.parse(stock.text.trim()),
        'image_url': image.text.trim().isEmpty ? null : image.text.trim(),
        'is_active': active.value,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      try {
        if (item == null) {
          await supabase.from('reward_items').insert(row);
        } else {
          await supabase.from('reward_items').update(row).eq('id', item!.id);
        }
        toast.success(item == null ? 'Reward added' : 'Reward updated', name.text.trim());
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not save the reward', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Name', controller: name, required: true, maxLength: 80, error: errors.value['name'], placeholder: 'e.g. Geometry box'),
        AppInput(label: 'Description', controller: desc, multiline: true, maxLength: 300, placeholder: 'Optional'),
        AppInput(label: 'Cost (points)', controller: cost, required: true, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], error: errors.value['cost']),
        AppInput(label: 'Stock', controller: stock, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], hint: 'Leave blank for unlimited', error: errors.value['stock']),
        AppInput(label: 'Image link', controller: image, keyboardType: TextInputType.url, hint: 'Optional https:// link to a photo', error: errors.value['image']),
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: active.value,
          onChanged: (v) => active.value = v,
          title: const AppText('Show in the store', variant: TextVariant.label),
        ),
        AppButton(title: item == null ? 'Add reward' : 'Save changes', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}

/// Create / edit a weekly challenge. Pops true when saved.
class ChallengeSheet extends HookConsumerWidget {
  final WeeklyChallenge? challenge;
  final List<({String id, String name})> batches;
  const ChallengeSheet({super.key, this.challenge, required this.batches});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final ch = challenge;
    final title = useTextEditingController(text: ch?.title ?? '');
    final desc = useTextEditingController(text: ch?.description ?? '');
    final kind = useState(ch?.kind ?? 'homework_all');
    final target = useTextEditingController(text: '${ch?.target ?? 3}');
    final bonus = useTextEditingController(text: '${ch?.bonus ?? 20}');
    final batch = useState<String>(ch?.batchId ?? '');
    final active = useState(ch?.isActive ?? true);
    final error = useState<String?>(null);
    final saving = useState(false);

    Future<void> save() async {
      final t = int.tryParse(target.text.trim()) ?? 0;
      final b = int.tryParse(bonus.text.trim()) ?? 0;
      if (title.text.trim().length < 3) {
        error.value = 'Give the challenge a title (3+ characters)';
        return;
      }
      if (challengeUsesTarget(kind.value) && (t < 1 || t > 1000)) {
        error.value = 'Target must be 1 to 1000';
        return;
      }
      if (b < 1 || b > 1000) {
        error.value = 'Bonus must be 1 to 1000 points';
        return;
      }
      error.value = null;
      saving.value = true;
      final row = {
        'title': title.text.trim(),
        'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
        'kind': kind.value,
        'target': challengeUsesTarget(kind.value) ? t : 1,
        'bonus_points': b,
        'batch_id': batch.value.isEmpty ? null : batch.value,
        'is_active': active.value,
      };
      try {
        if (ch == null) {
          await supabase.from('weekly_challenges').insert(row);
        } else {
          await supabase.from('weekly_challenges').update(row).eq('id', ch.id);
        }
        toast.success(ch == null ? 'Challenge created' : 'Challenge updated', 'Students see it in Streaks & Rewards');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error('Could not save the challenge', errorMessage(err));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Title', controller: title, required: true, maxLength: 80, placeholder: 'e.g. Homework hero'),
        AppInput(label: 'Description', controller: desc, multiline: true, maxLength: 300, placeholder: 'Optional, shown to students'),
        AppSelect<String>(
          label: 'Goal',
          value: kind.value,
          options: [for (final e in challengeKinds.entries) SelectOption(value: e.key, label: e.value)],
          onChanged: (v) => kind.value = v,
        ),
        if (challengeUsesTarget(kind.value))
          AppInput(label: 'Target (N)', controller: target, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        AppInput(label: 'Bonus points', controller: bonus, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        AppSelect<String>(
          label: 'Who',
          value: batch.value,
          searchable: batches.length > 8,
          options: [const SelectOption(value: '', label: 'Every student'), for (final b in batches) SelectOption(value: b.id, label: b.name)],
          onChanged: (v) => batch.value = v,
        ),
        SwitchListTile.adaptive(contentPadding: EdgeInsets.zero, value: active.value, onChanged: (v) => active.value = v, title: const AppText('Active', variant: TextVariant.label)),
        if (error.value != null) AppText(error.value!, variant: TextVariant.caption, tone: TextTone.destructive),
        AppButton(title: ch == null ? 'Create challenge' : 'Save changes', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}

/// Manual points adjustment with a reason. [studentId] preselects (leaderboard row tap). Pops the new balance.
class AdjustPointsSheet extends HookConsumerWidget {
  final String? studentId;
  final String? studentName;
  const AdjustPointsSheet({super.key, this.studentId, this.studentName});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final students = useMemoized(() => studentId == null ? loadStudentNames() : Future.value(const <({String id, String name, String? avatarUrl})>[]));
    final snap = useFuture(students);
    final picked = useState<String?>(studentId);
    final add = useState(true);
    final points = useTextEditingController();
    final reason = useTextEditingController();
    final error = useState<String?>(null);
    final saving = useState(false);

    String nameOf(String id) => studentName ?? (snap.data ?? const []).where((s) => s.id == id).map((s) => s.name).firstOrNull ?? 'the student';

    Future<void> save() async {
      final id = picked.value;
      if (id == null) {
        error.value = 'Choose a student';
        return;
      }
      final raw = points.text.trim();
      final err = validateAdjustment(raw, reason.text);
      if (err != null) {
        error.value = err;
        return;
      }
      error.value = null;
      final n = int.parse(raw) * (add.value ? 1 : -1);
      saving.value = true;
      try {
        final bal = await supabase.rpc('admin_adjust_points', params: {'p_student': id, 'p_points': n, 'p_note': reason.text.trim()});
        toast.success('${n > 0 ? 'Added' : 'Removed'} ${n.abs()} points', '${nameOf(id)} now has $bal points');
        if (context.mounted) Navigator.of(context).pop(bal);
      } catch (e) {
        error.value = errorMessage(e);
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (studentId == null)
          snap.hasError
              ? AppText('Could not load students: ${errorMessage(snap.error)}', variant: TextVariant.caption, tone: TextTone.destructive)
              : AppSelect<String>(
                  label: 'Student',
                  value: picked.value,
                  placeholder: snap.connectionState == ConnectionState.done ? 'Choose a student' : 'Loading students…',
                  disabled: snap.connectionState != ConnectionState.done,
                  searchable: true,
                  options: [for (final s in snap.data ?? const <({String id, String name, String? avatarUrl})>[]) SelectOption(value: s.id, label: s.name)],
                  onChanged: (v) => picked.value = v,
                )
        else
          AppText(studentName ?? 'Student', variant: TextVariant.heading),
        Segmented<bool>(
          value: add.value,
          options: const [SegmentOption(value: true, label: 'Add points'), SegmentOption(value: false, label: 'Remove points')],
          onChanged: (v) => add.value = v,
        ),
        AppInput(label: 'Points', controller: points, required: true, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        AppInput(label: 'Reason', controller: reason, required: true, maxLength: 200, hint: 'Saved in the points history with your name', placeholder: 'e.g. Helped organise the science fair'),
        if (error.value != null) AppText(error.value!, variant: TextVariant.caption, tone: TextTone.destructive),
        AppButton(title: 'Save adjustment', fullWidth: true, loading: saving.value, onPressed: save),
      ],
    );
  }
}

/// Asks for an optional reason (decline). Pops the text ('' = no reason) or null when dismissed.
class ReasonSheet extends HookWidget {
  final String action;
  const ReasonSheet({super.key, required this.action});

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Reason (shown to the student)', controller: ctl, multiline: true, maxLength: 200, placeholder: 'Optional'),
        AppButton(title: action, variant: ButtonVariant.destructive, fullWidth: true, onPressed: () => Navigator.of(context).pop(ctl.text.trim())),
      ],
    );
  }
}
