import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatRelativeTime;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'lead_sheets.dart';
import 'ops_logic.dart';

typedef LeadData = ({Lead lead, List<Map<String, dynamic>> activities, String? demoBatch});

/// One lead: contact in one tap, stage, follow-ups, demo, conversion and the activity timeline.
class LeadDetailScreen extends HookConsumerWidget {
  final String leadId;

  /// Called after any change so the pipeline refreshes.
  final VoidCallback? onChanged;
  const LeadDetailScreen({super.key, required this.leadId, this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final busy = useState(false);
    final q = useAsyncData<LeadData>(() async {
      final row = await supabase.from('leads').select().eq('id', leadId).maybeSingle();
      if (row == null) throw Exception('This lead was deleted.');
      final lead = Lead.fromJson(row);
      final acts = await supabase.from('lead_activities').select('id, kind, note, from_status, to_status, created_at').eq('lead_id', leadId).order('created_at', ascending: false).limit(100);
      String? demoBatch;
      if (lead.demoBatchId != null) demoBatch = (await supabase.from('batches').select('name').eq('id', lead.demoBatchId!).maybeSingle())?['name'] as String?;
      return (lead: lead, activities: acts, demoBatch: demoBatch);
    }, keys: [leadId]);

    Future<void> changed() async {
      onChanged?.call();
      await q.refetch();
    }

    Future<void> sheet(String title, Widget Function() body) => showAppSheet<void>(context, title: title, builder: (_) => body());

    Future<void> setStage(Lead lead, String status) async {
      if (status == lead.status) return;
      if (status == 'lost') return sheet('Mark lost', () => LostSheet(lead: lead, onSaved: changed));
      if (status == 'joined') return sheet('Convert to student', () => ConvertSheet(lead: lead, onSaved: changed));
      if (status == 'demo_scheduled') return sheet('Book a demo class', () => DemoSheet(lead: lead, onSaved: changed));
      busy.value = true;
      try {
        await supabase.from('leads').update({'status': status}).eq('id', lead.id);
        await logLeadActivity(lead.id, 'status', from: lead.status, to: status);
        toast.success('Moved to ${stageLabel(status)}');
        await changed();
      } catch (e) {
        toast.error('Could not change the stage', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Future<void> delete(Lead lead) async {
      if (!await confirm(context, 'Delete ${lead.name} and the whole activity history? This cannot be undone.', title: 'Delete lead', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('leads').delete().eq('id', lead.id);
        toast.success('Lead deleted');
        onChanged?.call();
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not delete', errorMessage(e));
      }
    }

    final d = q.data;
    return Scaffold(
      appBar: stackAppBar(
        context,
        ref,
        'Lead',
        actions: [
          if (d != null)
            AppIconButton(
              label: 'Edit lead',
              icon: Icon(LucideIcons.pen, size: 18, color: c.foreground),
              onPressed: () => sheet('Edit lead', () => LeadFormSheet(lead: d.lead, onSaved: changed)),
            ),
          if (d != null)
            AppIconButton(
              label: 'Delete lead',
              icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive),
              onPressed: () => delete(d.lead),
            ),
        ],
      ),
      body: AppScreen(
        onRefresh: q.refresh,
        child: d == null
            ? (q.error != null
                  ? (isMissingSchema(q.error) ? SetupNeededState(migration: opsMigration, feature: 'Admissions', onRetry: q.refetch) : ErrorState(error: q.error, onRetry: q.refetch))
                  : const SkeletonList(count: 4))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  LeadHeader(data: d),
                  Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      AppButton(
                        title: 'Call',
                        size: ButtonSize.sm,
                        icon: const Icon(LucideIcons.phone, size: 16, color: Palette.white),
                        onPressed: d.lead.contactPhone == null ? null : () => callLead(context, ref, d.lead).then((_) => q.refetch()),
                      ),
                      AppButton(
                        title: 'WhatsApp',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.success,
                        icon: const Icon(LucideIcons.messageCircle, size: 16, color: Palette.white),
                        onPressed: d.lead.contactPhone == null ? null : () => whatsAppLead(context, ref, d.lead).then((_) => q.refetch()),
                      ),
                      AppButton(
                        title: 'Log / follow-up',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        icon: const Icon(LucideIcons.notebookPen, size: 16),
                        onPressed: () => sheet('Log activity', () => LogActivitySheet(lead: d.lead, onSaved: changed)),
                      ),
                    ],
                  ),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.sm,
                      children: [
                        const CardHeader(title: 'Stage'),
                        AppSelect<String>(
                          value: d.lead.status,
                          disabled: busy.value,
                          onChanged: (v) => setStage(d.lead, v),
                          options: [for (final s in leadStages) SelectOption(value: s, label: stageLabel(s))],
                        ),
                        if (d.lead.isOpen)
                          Wrap(
                            spacing: Spacing.sm,
                            runSpacing: Spacing.sm,
                            children: [
                              AppButton(
                                title: 'Book demo',
                                size: ButtonSize.sm,
                                variant: ButtonVariant.secondary,
                                icon: const Icon(LucideIcons.calendarPlus, size: 16),
                                onPressed: () => sheet('Book a demo class', () => DemoSheet(lead: d.lead, onSaved: changed)),
                              ),
                              AppButton(
                                title: 'Convert to student',
                                size: ButtonSize.sm,
                                icon: const Icon(LucideIcons.userCheck, size: 16, color: Palette.white),
                                onPressed: () => sheet('Convert to student', () => ConvertSheet(lead: d.lead, onSaved: changed)),
                              ),
                              AppButton(
                                title: 'Mark lost',
                                size: ButtonSize.sm,
                                variant: ButtonVariant.ghost,
                                onPressed: () => sheet('Mark lost', () => LostSheet(lead: d.lead, onSaved: changed)),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CardHeader(title: 'Activity', subtitle: '${d.activities.length} entr${d.activities.length == 1 ? 'y' : 'ies'}'),
                        if (d.activities.isEmpty) const AppText('Nothing logged yet.', tone: TextTone.muted),
                        for (final a in d.activities) LeadActivityRow(a: a),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class LeadHeader extends ConsumerWidget {
  final LeadData data;
  const LeadHeader({super.key, required this.data});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = data.lead;
    final now = DateTime.now();
    Widget line(IconData icon, String text, {TextTone tone = TextTone.defaultTone}) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: ref.watch(colorsProvider).mutedForeground),
        ),
        Expanded(
          child: AppText(text, variant: TextVariant.caption, tone: tone),
        ),
      ],
    );
    final overdue = l.isOpen && l.nextFollowUpAt != null && l.nextFollowUpAt!.isBefore(now);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText(l.name, variant: TextVariant.title, maxLines: 2)),
              AppBadge(label: stageLabel(l.status), tone: stageTone(l.status)),
            ],
          ),
          if (l.summary.isNotEmpty) line(LucideIcons.graduationCap, l.summary),
          if (l.parentName != null || l.parentPhone != null) line(LucideIcons.user, [l.parentName, l.parentPhone].whereType<String>().join(' · ')),
          if (l.phone != null) line(LucideIcons.smartphone, 'Student: ${l.phone}'),
          if (l.email != null) line(LucideIcons.mail, l.email!),
          if (l.area != null) line(LucideIcons.mapPin, l.area!),
          line(
            LucideIcons.radioTower,
            '${sourceLabel(l.source)}${l.referralCode != null ? ' · code ${l.referralCode}' : ''}${l.createdAt != null ? ' · ${formatRelativeTime(l.createdAt!.toIso8601String())}' : ''}',
          ),
          if (l.nextFollowUpAt != null && l.isOpen)
            line(LucideIcons.bellRing, '${overdue ? 'Overdue follow-up' : 'Follow-up'}: ${formatIstShort(l.nextFollowUpAt!)}', tone: overdue ? TextTone.destructive : TextTone.defaultTone),
          if (l.demoAt != null) line(LucideIcons.presentation, 'Demo: ${formatIstShort(l.demoAt!)}${data.demoBatch != null ? ' · ${data.demoBatch}' : ''}'),
          if (l.lostReason != null && l.status == 'lost') line(LucideIcons.circleX, 'Lost: ${l.lostReason}', tone: TextTone.destructive),
          if (l.notes != null) line(LucideIcons.stickyNote, l.notes!),
        ],
      ),
    );
  }
}

class LeadActivityRow extends ConsumerWidget {
  final Map<String, dynamic> a;
  const LeadActivityRow({super.key, required this.a});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final kind = '${a['kind']}';
    final icon = switch (kind) {
      'call' => LucideIcons.phone,
      'whatsapp' => LucideIcons.messageCircle,
      'status' => LucideIcons.arrowRightLeft,
      'demo' => LucideIcons.presentation,
      'follow_up' => LucideIcons.bellRing,
      'converted' => LucideIcons.userCheck,
      'created' => LucideIcons.userPlus,
      _ => LucideIcons.stickyNote,
    };
    final from = a['from_status'], to = a['to_status'];
    final title = kind == 'status' && to != null ? '${from != null ? '${stageLabel('$from')} → ' : ''}${stageLabel('$to')}' : activityLabel(kind);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: Spacing.sm,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle),
            child: Icon(icon, size: 15, color: c.primary),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText(title, variant: TextVariant.label),
                if ((a['note'] ?? '').toString().isNotEmpty) AppText('${a['note']}', variant: TextVariant.caption, tone: TextTone.muted),
                AppText(formatRelativeTime('${a['created_at']}'), variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
