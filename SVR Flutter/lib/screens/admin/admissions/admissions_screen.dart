import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/device_tier.dart' show listCacheExtent;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../../ops/lead_detail_screen.dart';
import '../../ops/lead_sheets.dart';
import '../../ops/ops_logic.dart';

/// Admissions & enquiry CRM: pipeline (kanban on wide screens, stage list on phones), today's follow-ups,
/// funnel analytics and the shareable public enquiry link.
class AdmissionsScreen extends HookConsumerWidget {
  const AdmissionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tab = useState('pipeline');
    final q = useAsyncData<List<Lead>>(
      () async => [for (final r in await supabase.from('leads').select().order('created_at', ascending: false).limit(1000)) Lead.fromJson(r)],
      cacheKey: 'admin-leads',
      encode: (list) => [for (final l in list) _encode(l)],
      decode: (j) => [for (final r in (j as List).whereType<Map>()) Lead.fromJson(Map<String, dynamic>.from(r))],
    );

    void openLead(Lead l) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LeadDetailScreen(leadId: l.id, onChanged: q.refetch),
      ),
    );
    void addLead() => showAppSheet<void>(
      context,
      title: 'New lead',
      builder: (_) => LeadFormSheet(onSaved: q.refetch),
    );
    void shareLink() => showAppSheet<void>(context, title: 'Enquiry form link', builder: (_) => const EnquiryLinkSheet());

    final leads = q.data;
    Widget body;
    if (leads == null) {
      body = q.error != null
          ? ListView(
              padding: const EdgeInsets.all(Spacing.lg),
              children: [isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Admissions', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch)],
            )
          : ListView(padding: const EdgeInsets.all(Spacing.lg), children: const [SkeletonList(count: 5)]);
    } else {
      body = tab.value == 'pipeline'
          ? AdmissionsPipeline(leads: leads, onOpen: openLead, onRefresh: q.refresh, onAdd: addLead, onShare: shareLink, onChanged: q.refetch)
          : AdmissionsFunnel(leads: leads, onRefresh: q.refresh);
    }

    return Scaffold(
      appBar: stackAppBar(
        context,
        ref,
        'Admissions',
        actions: [
          AppIconButton(
            label: 'Enquiry link and QR',
            icon: Icon(LucideIcons.qrCode, size: 20, color: c.foreground),
            onPressed: shareLink,
          ),
          AppIconButton(
            label: 'Add lead',
            icon: Icon(LucideIcons.userPlus, size: 20, color: c.foreground),
            onPressed: addLead,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
              child: Segmented<String>(
                value: tab.value,
                onChanged: (v) => tab.value = v,
                options: const [
                  SegmentOption(value: 'pipeline', label: 'Pipeline'),
                  SegmentOption(value: 'funnel', label: 'Funnel'),
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

Map<String, dynamic> _encode(Lead l) => {
  'id': l.id,
  'name': l.name,
  'status': l.status,
  'source': l.source,
  'phone': l.phone,
  'parent_name': l.parentName,
  'parent_phone': l.parentPhone,
  'email': l.email,
  'standard': l.standard,
  'board': l.board,
  'area': l.area,
  'referral_code': l.referralCode,
  'lost_reason': l.lostReason,
  'assigned_to': l.assignedTo,
  'notes': l.notes,
  'demo_batch_id': l.demoBatchId,
  'converted_student_id': l.convertedStudentId,
  'subjects': l.subjects,
  'next_follow_up_at': l.nextFollowUpAt?.toIso8601String(),
  'demo_at': l.demoAt?.toIso8601String(),
  'converted_at': l.convertedAt?.toIso8601String(),
  'created_at': l.createdAt?.toIso8601String(),
  'status_changed_at': l.statusChangedAt?.toIso8601String(),
};

class AdmissionsPipeline extends HookConsumerWidget {
  final List<Lead> leads;
  final void Function(Lead) onOpen;
  final Future<void> Function() onRefresh;
  final VoidCallback onAdd, onShare, onChanged;
  const AdmissionsPipeline({super.key, required this.leads, required this.onOpen, required this.onRefresh, required this.onAdd, required this.onShare, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final layout = useLayout();
    final search = useState('');
    final stage = useState('open');
    final matched = useMemoized(() => leads.where((l) => l.matches(search.value)).toList(), [leads, search.value]);
    final followUps = useMemoized(() => dueFollowUps(matched, DateTime.now()), [matched]);
    final counts = useMemoized(() => {for (final s in leadStages) s: matched.where((l) => l.status == s).length}, [matched]);
    final visible = useMemoized(() => matched.where((l) => stage.value == 'open' ? l.isOpen : l.status == stage.value).toList(), [matched, stage.value]);

    final searchBox = AppInput(
      placeholder: 'Search name, parent, phone, area',
      value: search.value,
      onChanged: (v) => search.value = v,
      left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
    );

    if (leads.isEmpty) {
      return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          padding: const EdgeInsets.all(Spacing.lg),
          children: [
            EmptyState(
              title: 'No enquiries yet',
              description: 'Add walk-ins and phone enquiries here, or share the enquiry form link so parents can fill it themselves.',
              icon: Icon(LucideIcons.userPlus, size: 26, color: c.mutedForeground),
              action: onAdd,
              actionLabel: 'Add a lead',
            ),
            const SizedBox(height: Spacing.md),
            Center(
              child: AppButton(title: 'Share enquiry link', variant: ButtonVariant.ghost, icon: const Icon(LucideIcons.qrCode, size: 16), onPressed: onShare),
            ),
          ],
        ),
      );
    }

    // Wide screens: a real board, one column per stage (and today's follow-ups first).
    if (layout.isWide) {
      final columns = <(String, String, List<Lead>)>[
        if (followUps.isNotEmpty) ('due', 'Follow up today', followUps),
        for (final s in leadStages) (s, stageLabel(s), matched.where((l) => l.status == s).toList()),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
            child: SizedBox(width: 420, child: searchBox),
          ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
              itemCount: columns.length,
              itemBuilder: (_, i) {
                final (key, title, list) = columns[i];
                return Container(
                  width: 280,
                  margin: const EdgeInsets.only(right: Spacing.md),
                  decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.xl)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(Spacing.md),
                        child: Row(
                          children: [
                            Expanded(child: AppText(title, variant: TextVariant.label, maxLines: 1)),
                            AppBadge(label: '${list.length}', tone: key == 'due' ? BadgeTone.warning : stageTone(key)),
                          ],
                        ),
                      ),
                      Expanded(
                        child: list.isEmpty
                            ? const Padding(
                                padding: EdgeInsets.all(Spacing.md),
                                child: AppText('Nothing here', variant: TextVariant.caption, tone: TextTone.muted),
                              )
                            : ListView.builder(
                                padding: const EdgeInsets.fromLTRB(Spacing.sm, 0, Spacing.sm, Spacing.sm),
                                addAutomaticKeepAlives: false,
                                scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
                                itemCount: list.length,
                                itemBuilder: (_, j) => Padding(
                                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                                  child: LeadCard(lead: list[j], onTap: () => onOpen(list[j]), onContacted: onChanged),
                                ),
                              ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    // Phones: stage chips + one list.
    final showFollowUps = followUps.isNotEmpty && stage.value == 'open';
    final items = [if (showFollowUps) null, ...visible];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm), child: searchBox),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
          child: Row(
            spacing: Spacing.sm,
            children: [
              AppChip(label: 'Open (${openStages.fold<int>(0, (a, s) => a + (counts[s] ?? 0))})', selected: stage.value == 'open', onTap: () => stage.value = 'open'),
              for (final s in leadStages) AppChip(label: '${stageLabel(s)} (${counts[s]})', selected: stage.value == s, onTap: () => stage.value = s),
            ],
          ),
        ),
        const SizedBox(height: Spacing.sm),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: items.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(Spacing.lg),
                    children: [EmptyState(title: search.value.isEmpty ? 'No leads in ${stage.value == 'open' ? 'the open stages' : stageLabel(stage.value)}' : 'No match for "${search.value}"')],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.xxl),
                    addAutomaticKeepAlives: false,
                    scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
                    itemCount: items.length,
                    itemBuilder: (_, i) {
                      final l = items[i];
                      if (l == null) return _FollowUps(leads: followUps, onOpen: onOpen);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: Spacing.sm),
                        child: LeadCard(lead: l, onTap: () => onOpen(l), onContacted: onChanged),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class _FollowUps extends ConsumerWidget {
  final List<Lead> leads;
  final void Function(Lead) onOpen;
  const _FollowUps({required this.leads, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = DateTime.now();
    final shown = leads.take(5).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.md),
      child: AppCard(
        borderColor: Palette.amber[400]!.withValues(alpha: 0.6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CardHeader(title: "Today's follow-ups", subtitle: '${leads.length} to call'),
            for (final l in shown)
              ListRow(title: l.name, subtitle: '${l.nextFollowUpAt!.isBefore(now) ? 'Overdue · ' : ''}${formatIstShort(l.nextFollowUpAt!)} · ${stageLabel(l.status)}', onTap: () => onOpen(l)),
            if (leads.length > shown.length) AppText('+${leads.length - shown.length} more in the list below', variant: TextVariant.caption, tone: TextTone.muted),
          ],
        ),
      ),
    );
  }
}

/// Pipeline card with one-tap call / WhatsApp.
class LeadCard extends ConsumerWidget {
  final Lead lead;
  final VoidCallback onTap;
  final VoidCallback? onContacted;
  const LeadCard({super.key, required this.lead, required this.onTap, this.onContacted});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final l = lead;
    final overdue = l.isOpen && l.nextFollowUpAt != null && l.nextFollowUpAt!.isBefore(DateTime.now());
    return RepaintBoundary(
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(Spacing.md),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Flexible(child: AppText(l.name, variant: TextVariant.label, maxLines: 1)),
                      AppBadge(label: stageLabel(l.status), tone: stageTone(l.status)),
                    ],
                  ),
                  if (l.summary.isNotEmpty) AppText(l.summary, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  AppText([l.parentName, l.contactPhone].whereType<String>().join(' · '), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                  if (l.isOpen && l.nextFollowUpAt != null)
                    AppText(
                      '${overdue ? 'Overdue: ' : 'Follow up '}${formatIstShort(l.nextFollowUpAt!)}',
                      variant: TextVariant.small,
                      tone: overdue ? TextTone.destructive : TextTone.primary,
                      maxLines: 1,
                    ),
                ],
              ),
            ),
            if (l.contactPhone != null) ...[
              AppIconButton(
                label: 'Call ${l.name}',
                size: 40,
                icon: Icon(LucideIcons.phone, size: 18, color: c.primary),
                onPressed: () => callLead(context, ref, l).then((_) => onContacted?.call()),
              ),
              AppIconButton(
                label: 'WhatsApp ${l.name}',
                size: 40,
                icon: Icon(LucideIcons.messageCircle, size: 18, color: c.success),
                onPressed: () => whatsAppLead(context, ref, l).then((_) => onContacted?.call()),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class AdmissionsFunnel extends HookConsumerWidget {
  final List<Lead> leads;
  final Future<void> Function() onRefresh;
  const AdmissionsFunnel({super.key, required this.leads, required this.onRefresh});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final days = useState(0);
    final stats = useMemoized(() {
      final since = days.value == 0 ? null : DateTime.now().subtract(Duration(days: days.value));
      return funnelStats(since == null ? leads : leads.where((l) => l.createdAt != null && l.createdAt!.isAfter(since)).toList());
    }, [leads, days.value]);
    final maxStage = stats.byStage.values.fold<int>(1, (a, b) => b > a ? b : a);
    final sources = stats.bySource.entries.toList()..sort((a, b) => b.value.leads.compareTo(a.value.leads));

    Widget bar(String label, int value, int max, Color color, {String? trailing}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(
            children: [
              Expanded(child: AppText(label, variant: TextVariant.caption, maxLines: 1)),
              AppText(trailing ?? '$value', variant: TextVariant.label),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(Radii.sm),
            child: LinearProgressIndicator(value: max == 0 ? 0 : value / max, minHeight: 8, backgroundColor: c.muted, color: color),
          ),
        ],
      ),
    );

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(Spacing.lg),
        children: [
          Segmented<int>(
            value: days.value,
            onChanged: (v) => days.value = v,
            options: const [
              SegmentOption(value: 0, label: 'All time'),
              SegmentOption(value: 90, label: '90 days'),
              SegmentOption(value: 30, label: '30 days'),
            ],
          ),
          const SizedBox(height: Spacing.md),
          StatGrid(
            children: [
              StatTile(
                label: 'Leads',
                value: stats.total,
                icon: Icon(LucideIcons.users, size: 18, color: c.primary),
              ),
              StatTile(
                label: 'Open',
                value: stats.open,
                icon: Icon(LucideIcons.hourglass, size: 18, color: Palette.amber[600]),
              ),
              StatTile(
                label: 'Joined',
                value: stats.joined,
                color: c.success,
                icon: Icon(LucideIcons.userCheck, size: 18, color: c.success),
              ),
              StatTile(
                label: 'Conversion',
                value: '${stats.conversion.toStringAsFixed(stats.conversion < 10 ? 1 : 0)}%',
                icon: Icon(LucideIcons.trendingUp, size: 18, color: c.primary),
              ),
              StatTile(
                label: 'Avg days to join',
                value: stats.avgDaysToConvert == null ? '—' : stats.avgDaysToConvert!.toStringAsFixed(1),
                icon: Icon(LucideIcons.timer, size: 18, color: c.primary),
              ),
            ],
          ),
          const SizedBox(height: Spacing.md),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'By stage'),
                for (final s in leadStages)
                  bar(
                    stageLabel(s),
                    stats.byStage[s] ?? 0,
                    maxStage,
                    s == 'joined'
                        ? c.success
                        : s == 'lost'
                        ? c.destructive
                        : c.primary,
                  ),
              ],
            ),
          ),
          const SizedBox(height: Spacing.md),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const CardHeader(title: 'By source', subtitle: 'Leads and how many joined'),
                if (sources.isEmpty) const AppText('No leads in this period.', tone: TextTone.muted),
                for (final e in sources)
                  bar(
                    sourceLabel(e.key),
                    e.value.leads,
                    stats.total,
                    Palette.amber[500]!,
                    trailing: '${e.value.joined}/${e.value.leads} joined${e.value.leads == 0 ? '' : ' · ${(e.value.joined * 100 / e.value.leads).round()}%'}',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
