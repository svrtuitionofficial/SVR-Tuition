import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart' show api, errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/whatsapp.dart';
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../admin/components/paged_select.dart';
import 'rewards_data.dart';
import 'student_picker.dart';

// ------------------------------------------------------------------------------------------------ consent

/// Per-student family consent for the public toppers page (listing + photo).
class ToppersConsentScreen extends HookConsumerWidget {
  const ToppersConsentScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final search = useTextEditingController();
    final q = useValueListenable(search).text;
    final onlyListed = useState(false);
    final saving = useState<String?>(null);
    final data = useAsyncData(() async {
      final res = await Future.wait<Object>([
        loadStudentPicks(),
        selectAll((f, t) => supabase.from('marketing_consents').select('student_id, show_on_toppers, show_photo').order('student_id').range(f, t)),
      ]);
      final picks = res[0] as ({List<StudentPick> students, List<({String id, String name})> batches});
      final consents = {
        for (final r in res[1] as List<Map<String, dynamic>>) '${r['student_id']}': (listed: r['show_on_toppers'] == true, photo: r['show_photo'] == true),
      };
      return (students: picks.students, consents: consents);
    });
    final local = useState<Map<String, ({bool listed, bool photo})>>({});

    ({bool listed, bool photo}) stateOf(String id) => local.value[id] ?? data.data?.consents[id] ?? (listed: false, photo: false);

    Future<void> save(StudentPick s, ({bool listed, bool photo}) next) async {
      final prev = stateOf(s.id);
      local.value = {...local.value, s.id: next};
      saving.value = s.id;
      try {
        await supabase.from('marketing_consents').upsert({
          'student_id': s.id,
          'show_on_toppers': next.listed,
          'show_photo': next.listed && next.photo,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
        toast.success(next.listed ? '${s.name} can appear on the toppers page' : '${s.name} is hidden from the toppers page', next.listed ? (next.photo ? 'With photo' : 'Without photo') : null);
      } catch (e) {
        local.value = {...local.value, s.id: prev};
        toast.error('Could not save consent', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = null;
      }
    }

    Widget body() {
      if (data.error != null && data.data == null) {
        return Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: isMissingSchema(data.error) ? SetupNeededState(migration: engagementMigration, feature: 'Toppers page consent', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch),
        );
      }
      final d = data.data;
      if (d == null) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 6));
      final shown = [for (final s in filterPicks(d.students, q, '')) if (!onlyListed.value || stateOf(s.id).listed) s];
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  const AppText(
                    'Only switch a student on after the family agrees. The page shows first name + last initial, batch and average test score; the photo only when "Photo" is on.',
                    variant: TextVariant.caption,
                    tone: TextTone.muted,
                  ),
                  AppInput(controller: search, placeholder: 'Search students', left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground)),
                  Segmented<bool>(
                    value: onlyListed.value,
                    options: const [SegmentOption(value: false, label: 'All students'), SegmentOption(value: true, label: 'Consented')],
                    onChanged: (v) => onlyListed.value = v,
                  ),
                ],
              ),
            ),
          ),
          if (shown.isEmpty)
            SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(Spacing.lg), child: EmptyState(title: onlyListed.value ? 'No consents recorded yet' : 'No students match', icon: Icon(LucideIcons.userCheck, size: 26, color: c.mutedForeground))))
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (_, i) {
                  final s = shown[i];
                  final st = stateOf(s.id);
                  final busy = saving.value == s.id;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                    child: Row(
                      spacing: Spacing.sm,
                      children: [
                        Avatar(name: s.name, email: s.email, url: s.avatarUrl, size: 36),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppText(s.name, variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                              AppText(s.batchLabel ?? 'No active batch', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ),
                        _MiniSwitch(label: 'List', value: st.listed, onChanged: busy ? null : (v) => save(s, (listed: v, photo: v && st.photo))),
                        _MiniSwitch(label: 'Photo', value: st.listed && st.photo, onChanged: busy || !st.listed ? null : (v) => save(s, (listed: true, photo: v))),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: Spacing.xxl)),
        ],
      );
    }

    return Scaffold(appBar: stackAppBar(context, ref, 'Toppers page consent'), body: body());
  }
}

class _MiniSwitch extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  const _MiniSwitch({required this.label, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    toggled: value,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Switch.adaptive(value: value, onChanged: onChanged, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
        AppText(label, variant: TextVariant.small, tone: TextTone.muted),
      ],
    ),
  );
}

// ------------------------------------------------------------------------------------------------ reviews

/// Families with great attendance and a recent paid fee → one-tap WhatsApp or a push asking for a Google review.
class HappyFamiliesScreen extends HookConsumerWidget {
  final String reviewLink;
  const HappyFamiliesScreen({super.key, required this.reviewLink});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final minPct = useState(90);
    final hideAsked = useState(true);
    final selected = useState<Set<String>>({});
    final sending = useState(false);
    final asked = useState<Set<String>>({});
    final data = useAsyncData<List<Map<String, dynamic>>>(() async {
      final rows = await supabase.rpc('happy_families', params: {'p_min_pct': minPct.value, 'p_days': 60});
      return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
    }, keys: [minPct.value]);

    bool recentlyAsked(Map<String, dynamic> r) {
      if (asked.value.contains(r['student_id'])) return true;
      final at = DateTime.tryParse('${r['last_asked_at']}');
      return at != null && DateTime.now().difference(at).inDays < 90;
    }

    Future<void> log(Iterable<String> ids, String channel) async {
      try {
        await supabase.from('review_requests').insert([for (final id in ids) {'student_id': id, 'channel': channel}]);
      } catch (_) {} // the ask itself already happened; the log only prevents re-asking too soon
      asked.value = {...asked.value, ...ids};
    }

    Future<void> whatsapp(Map<String, dynamic> r) async {
      final ok = await openWhatsApp(r['phone'] as String?, reviewRequestMessage('${r['full_name']}', reviewLink));
      if (!ok) {
        toast.error('Could not open WhatsApp', r['phone'] == null ? 'No family phone number saved for ${r['full_name']}' : 'Check that WhatsApp is installed');
        return;
      }
      await log(['${r['student_id']}'], 'whatsapp');
    }

    Future<void> pushSelected(List<Map<String, dynamic>> rows) async {
      final ids = [for (final r in rows) if (selected.value.contains(r['student_id'])) '${r['student_id']}'];
      if (ids.isEmpty) return;
      if (!await confirm(context, 'Send a review request to ${ids.length} famil${ids.length == 1 ? 'y' : 'ies'} (student + linked parents) as an app notification?', title: 'Ask for Google reviews', confirmLabel: 'Send')) return;
      sending.value = true;
      var reached = 0;
      try {
        for (var i = 0; i < ids.length; i += 500) {
          final part = ids.sublist(i, (i + 500).clamp(0, ids.length));
          final res = await api<Map<String, dynamic>?>(
            '/api/notifications/send',
            method: 'POST',
            timeout: const Duration(seconds: 75),
            body: {
              'title': 'Enjoying SVR Tuition?',
              'message': 'If you are happy with the classes, please leave us a Google review: $reviewLink',
              'recipients': [for (final id in part) 'family:$id'],
              'type': 'announcement',
            },
          );
          reached += (res?['recipientCount'] as num?)?.toInt() ?? 0;
          await log(part, 'push');
        }
        selected.value = {};
        toast.success('Review requests sent', '$reached people notified');
      } catch (e) {
        toast.error('Could not send', errorMessage(e));
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    final all = data.data;
    final rows = all == null ? null : [for (final r in all) if (!hideAsked.value || !recentlyAsked(r)) r];
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Happy families'),
      body: Column(
        children: [
          Expanded(
            child: data.error != null && all == null
                ? Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: isMissingSchema(data.error) ? SetupNeededState(migration: engagementMigration, feature: 'Review requests', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch),
                  )
                : CustomScrollView(
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
                        sliver: SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: Spacing.sm,
                            children: [
                              const AppText('Students with high attendance over the last 60 days and a fee paid in the last 45 days.', variant: TextVariant.caption, tone: TextTone.muted),
                              Segmented<int>(
                                value: minPct.value,
                                options: const [SegmentOption(value: 95, label: '95%+'), SegmentOption(value: 90, label: '90%+'), SegmentOption(value: 85, label: '85%+')],
                                onChanged: (v) => minPct.value = v,
                              ),
                              Row(
                                children: [
                                  Expanded(child: AppText('Hide families asked in the last 90 days', variant: TextVariant.caption, maxLines: 2)),
                                  Switch.adaptive(value: hideAsked.value, onChanged: (v) => hideAsked.value = v),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (rows == null)
                        const SliverPadding(padding: EdgeInsets.all(Spacing.lg), sliver: SliverToBoxAdapter(child: SkeletonList(count: 5)))
                      else if (rows.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(Spacing.lg),
                            child: EmptyState(title: 'No families to ask right now', description: 'Try a lower attendance level or show families asked recently.', icon: Icon(LucideIcons.smile, size: 26, color: c.mutedForeground)),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                          sliver: SliverList.builder(
                            itemCount: rows.length,
                            itemBuilder: (_, i) {
                              final r = rows[i];
                              final id = '${r['student_id']}';
                              final isSel = selected.value.contains(id);
                              final lastAsked = DateTime.tryParse('${r['last_asked_at']}');
                              return InkWell(
                                onTap: () => selected.value = isSel ? ({...selected.value}..remove(id)) : {...selected.value, id},
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                                  child: Row(
                                    spacing: Spacing.sm,
                                    children: [
                                      Icon(isSel ? LucideIcons.squareCheck : LucideIcons.square, size: 20, color: isSel ? c.primary : c.mutedForeground),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          spacing: 2,
                                          children: [
                                            AppText('${r['full_name']}', variant: TextVariant.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                                            AppText(
                                              '${r['attendance_pct']}% of ${r['classes']} classes${lastAsked != null || asked.value.contains(id) ? ' · asked ${asked.value.contains(id) ? 'just now' : formatRelativeTime(lastAsked!.toIso8601String())}' : ''}',
                                              variant: TextVariant.small,
                                              tone: TextTone.muted,
                                              maxLines: 2,
                                            ),
                                          ],
                                        ),
                                      ),
                                      AppIconButton(
                                        icon: Image.asset('assets/logos/whatsapp.png', width: 22, height: 22, cacheWidth: 66),
                                        accessibilityLabel: 'Ask ${r['full_name']} on WhatsApp',
                                        onPressed: r['phone'] == null ? null : () => whatsapp(r),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SliverToBoxAdapter(child: SizedBox(height: Spacing.lg)),
                    ],
                  ),
          ),
          if (rows != null && rows.isNotEmpty)
            Container(
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
              padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm + MediaQuery.paddingOf(context).bottom),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppButton(
                      title: selected.value.isEmpty ? 'Select families to notify' : 'Send app notification (${selected.value.length})',
                      loading: sending.value,
                      onPressed: selected.value.isEmpty ? null : () => pushSelected(rows),
                    ),
                  ),
                  AppButton(
                    title: 'All',
                    variant: ButtonVariant.outline,
                    onPressed: () => selected.value = selected.value.length == rows.length ? {} : {for (final r in rows) '${r['student_id']}'},
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
