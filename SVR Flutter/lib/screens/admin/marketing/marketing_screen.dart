import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../../engagement/link_qr_card.dart';
import '../../engagement/marketing_parts.dart';
import '../../engagement/rewards_data.dart';

const _reviewKey = 'google_review_link';

/// A8 marketing kit: public toppers page (+ consent), referrals, Google review requests, admission form link.
class MarketingScreen extends HookConsumerWidget {
  const MarketingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final data = useAsyncData<_MarketingData>(_load);
    final d = data.data;

    final Widget body;
    if (data.error != null && d == null) {
      body = Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: isMissingSchema(data.error) ? SetupNeededState(migration: engagementMigration, feature: 'Marketing kit', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch),
      );
    } else if (d == null) {
      body = const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 4, lines: 3));
    } else {
      body = AppScreen(
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.lg,
          children: [
            LinkQrCard(
              title: 'Toppers page',
              subtitle: 'Public page of your best students (only families who agreed). Share it on WhatsApp status or print the QR.',
              url: toppersUrl(),
              shareMessage: 'Meet the toppers of SVR Tuition this term! ${toppersUrl()}',
              extra: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  if (d.toppers.isEmpty)
                    const AppText('Nobody is on the page yet: record family consent for your toppers first.', variant: TextVariant.caption, tone: TextTone.muted)
                  else ...[
                    const AppText('On the page now', variant: TextVariant.label),
                    for (final t in d.toppers.take(5))
                      Row(
                        spacing: Spacing.sm,
                        children: [
                          SizedBox(width: 28, child: AppText('#${t['rank']}', variant: TextVariant.small, tone: TextTone.muted)),
                          Expanded(child: AppText('${t['display_name']} · ${t['batch_name'] ?? '—'}', variant: TextVariant.caption, maxLines: 1, overflow: TextOverflow.ellipsis)),
                          AppText('${t['avg_percent']}%', variant: TextVariant.label, color: c.success),
                        ],
                      ),
                  ],
                  AppButton(
                    title: 'Manage family consent (${d.consented})',
                    variant: ButtonVariant.outline,
                    icon: Icon(LucideIcons.userCheck, size: 16, color: c.foreground),
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ToppersConsentScreen()));
                      await data.refresh();
                    },
                  ),
                ],
              ),
            ),
            _ReferralCard(uses: d.referrals, onChanged: data.refresh),
            _ReviewCard(link: d.reviewLink, onSaved: data.refresh),
            LinkQrCard(
              title: 'Admission enquiry form',
              subtitle: 'Parents fill it on their phone; it lands in Admissions. Referral codes can be added as ?ref=CODE.',
              url: enquireUrl(),
              shareMessage: 'Admissions are open at SVR Tuition! Enquire here: ${enquireUrl()}',
            ),
          ],
        ),
      );
    }
    return Scaffold(appBar: stackAppBar(context, ref, 'Marketing Kit'), body: body);
  }
}

class _MarketingData {
  final List<Map<String, dynamic>> toppers, referrals;
  final int consented;
  final String? reviewLink;
  const _MarketingData({required this.toppers, required this.referrals, required this.consented, this.reviewLink});
}

Future<_MarketingData> _load() async {
  final res = await Future.wait<Object?>([
    supabase.rpc('public_toppers', params: {'p_days': 120}),
    supabase
        .from('referral_uses')
        .select('created_at, code, points, referrer:profiles!referral_uses_referrer_id_fkey(full_name), student:profiles!referral_uses_new_student_id_fkey(full_name)')
        .order('created_at', ascending: false)
        .limit(30),
    supabase.from('marketing_consents').select('student_id').eq('show_on_toppers', true).limit(2000),
    supabase.from('app_settings').select('value').eq('key', _reviewKey).maybeSingle(),
  ]);
  return _MarketingData(
    toppers: [for (final r in res[0] as List) Map<String, dynamic>.from(r as Map)],
    referrals: [for (final r in res[1] as List) Map<String, dynamic>.from(r as Map)],
    consented: (res[2] as List).length,
    reviewLink: (res[3] as Map?)?['value'] as String?,
  );
}

String? _nameIn(Object? v) => v is Map ? v['full_name'] as String? : null;

class _ReferralCard extends HookConsumerWidget {
  final List<Map<String, dynamic>> uses;
  final Future<void> Function() onChanged;
  const _ReferralCard({required this.uses, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          const CardHeader(
            title: 'Referral program',
            subtitle: 'Every student and parent has a code in Streaks & Rewards. When a new student joins with it, the referrer gets 100 points and the new student 25.',
          ),
          AppButton(
            title: 'Apply a referral code',
            variant: ButtonVariant.outline,
            icon: Icon(LucideIcons.ticket, size: 16, color: ref.watch(colorsProvider).foreground),
            onPressed: () async {
              final ok = await showAppSheet<bool>(context, title: 'Apply a referral code', subtitle: 'For a student who joined without going through Admissions', builder: (_) => const _ApplyReferralSheet());
              if (ok == true) await onChanged();
            },
          ),
          if (uses.isEmpty)
            const AppText('No referrals yet.', variant: TextVariant.caption, tone: TextTone.muted)
          else ...[
            const AppText('Recent referrals', variant: TextVariant.label),
            for (final u in uses)
              ListRow(
                padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                title: '${_nameIn(u['referrer']) ?? 'Someone'} → ${_nameIn(u['student']) ?? 'new student'}',
                subtitle: 'Code ${u['code']} · ${formatDisplayDateIST('${u['created_at']}', 'd MMM y')}${(u['points'] as num? ?? 0) > 0 ? ' · +${u['points']} pts' : ''}',
              ),
          ],
        ],
      ),
    );
  }
}

class _ApplyReferralSheet extends HookConsumerWidget {
  const _ApplyReferralSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final code = useTextEditingController();
    final students = useMemoized(loadStudentNames);
    final snap = useFuture(students);
    final picked = useState<String?>(null);
    final error = useState<String?>(null);
    final saving = useState(false);

    Future<void> apply() async {
      final cd = code.text.trim().toUpperCase();
      if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(cd)) {
        error.value = 'Codes are 6 letters / numbers';
        return;
      }
      if (picked.value == null) {
        error.value = 'Choose the new student';
        return;
      }
      error.value = null;
      saving.value = true;
      try {
        final res = await supabase.rpc('apply_referral', params: {'code': cd, 'new_student_id': picked.value});
        final m = res is Map ? res : const {};
        toast.success(m['already'] == true ? 'Already applied' : 'Referral applied', m['already'] == true ? 'This code was credited before' : '${m['referrer_name'] ?? 'The referrer'}\'s family got ${m['points'] ?? 0} points, the new student 25');
        if (context.mounted) Navigator.of(context).pop(true);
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
        AppInput(label: 'Referral code', controller: code, required: true, maxLength: 6, textCapitalization: TextCapitalization.characters, inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]'))]),
        AppSelect<String>(
          label: 'New student',
          value: picked.value,
          searchable: true,
          disabled: snap.connectionState != ConnectionState.done,
          placeholder: snap.connectionState == ConnectionState.done ? 'Choose a student' : 'Loading students…',
          options: [for (final s in snap.data ?? const <({String id, String name, String? avatarUrl})>[]) SelectOption(value: s.id, label: s.name)],
          onChanged: (v) => picked.value = v,
        ),
        if (error.value != null) AppText(error.value!, variant: TextVariant.caption, tone: TextTone.destructive),
        AppButton(title: 'Apply code', fullWidth: true, loading: saving.value, onPressed: apply),
      ],
    );
  }
}

class _ReviewCard extends HookConsumerWidget {
  final String? link;
  final Future<void> Function() onSaved;
  const _ReviewCard({required this.link, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final ctl = useTextEditingController(text: link ?? '');
    final text = useValueListenable(ctl).text.trim();
    final saving = useState(false);
    final error = useState<String?>(null);
    final dirty = text != (link ?? '');

    Future<void> save() async {
      if (text.isNotEmpty && !isLikelyReviewLink(text)) {
        error.value = 'Paste the https:// review link from your Google Business profile ("Ask for reviews")';
        return;
      }
      error.value = null;
      saving.value = true;
      try {
        if (text.isEmpty) {
          await supabase.from('app_settings').delete().eq('key', _reviewKey);
        } else {
          await supabase.from('app_settings').upsert({'key': _reviewKey, 'value': text, 'updated_at': DateTime.now().toUtc().toIso8601String()});
        }
        toast.success(text.isEmpty ? 'Review link removed' : 'Review link saved');
        await onSaved();
      } catch (e) {
        toast.error('Could not save', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final saved = link != null && link!.isNotEmpty;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          const CardHeader(title: 'Google reviews', subtitle: 'Ask your happiest families (great attendance, fees paid) for a review in one tap.'),
          AppInput(label: 'Google review link', controller: ctl, keyboardType: TextInputType.url, placeholder: 'https://g.page/r/…/review', error: error.value),
          if (dirty) AppButton(title: 'Save link', size: ButtonSize.sm, loading: saving.value, onPressed: save),
          AppButton(
            title: 'Find happy families',
            icon: Icon(LucideIcons.smile, size: 16, color: saved ? Colors.white : c.mutedForeground),
            onPressed: saved && !dirty ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HappyFamiliesScreen(reviewLink: link!))) : null,
          ),
          if (!saved) const AppText('Save the review link first.', variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}
