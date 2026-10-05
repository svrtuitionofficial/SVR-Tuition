import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../lib/whatsapp.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ops_logic.dart';

typedef OpsRow = Map<String, dynamic>;

Widget _missingOr(Object? error, VoidCallback retry, String feature) =>
    isMissingSchema(error) ? SetupNeededState(migration: opsMigration, feature: feature, onRetry: retry) : ErrorState(error: error, onRetry: retry);

// ---------------------------------------------------------------------------------------------------------
// WhatsApp queue
// ---------------------------------------------------------------------------------------------------------

/// Personalised WhatsApp messages waiting to be sent from this phone: "Send next" opens WhatsApp with the text,
/// then asks whether it went out.
class WhatsAppQueueTab extends HookConsumerWidget {
  const WhatsAppQueueTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final q = useAsyncData<List<OpsRow>>(
      () async => await supabase
          .from('message_deliveries')
          .select('id, recipient_name, recipient_role, phone, body, created_at, message:scheduled_messages(title)')
          .eq('wa_status', 'pending')
          .order('created_at')
          .limit(300),
    );
    final busy = useState<String?>(null);
    final items = q.data ?? const <OpsRow>[];

    Future<void> mark(OpsRow r, String status) async {
      busy.value = '${r['id']}';
      try {
        await supabase.from('message_deliveries').update({'wa_status': status, 'wa_sent_at': DateTime.now().toUtc().toIso8601String(), 'wa_sent_by': supabase.auth.currentUser?.id}).eq('id', r['id']);
        q.setData((prev) => prev?.where((x) => x['id'] != r['id']).toList());
      } catch (e) {
        toast.error('Could not update', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> send(OpsRow r) async {
      final ok = await openWhatsApp('${r['phone']}', '${r['body']}');
      if (!context.mounted) return;
      if (!ok) {
        toast.error('Could not open WhatsApp', 'Check the number ${r['phone']} or install WhatsApp.');
        return;
      }
      // Shown when the user comes back from WhatsApp.
      final answer = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Sent to ${r['recipient_name'] ?? r['phone']}?'),
          content: const Text('Mark it sent so it leaves the queue.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop('skipped'), child: const Text('Skip')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Not yet')),
            TextButton(onPressed: () => Navigator.of(ctx).pop('sent'), child: const Text('Yes, sent')),
          ],
        ),
      );
      if (answer != null) await mark(r, answer);
    }

    if (q.data == null) {
      return ListView(padding: const EdgeInsets.all(Spacing.lg), children: [q.error != null ? _missingOr(q.error, q.refetch, 'WhatsApp queue') : const SkeletonList(count: 4)]);
    }
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: q.refresh,
        child: ListView(
          padding: const EdgeInsets.all(Spacing.lg),
          children: [
            EmptyState(
              title: 'WhatsApp queue is empty',
              description: 'Choose the "WhatsApp queue" channel when sending a message: each personalised message waits here for a one-tap send.',
              icon: Icon(LucideIcons.messageCircle, size: 26, color: c.mutedForeground),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: q.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.xxl),
        addAutomaticKeepAlives: false,
        scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
        itemCount: items.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.sm,
                  children: [
                    AppText('${items.length} message${items.length == 1 ? '' : 's'} waiting${items.length >= 300 ? ' (first 300)' : ''}', variant: TextVariant.heading),
                    AppText('Next: ${items.first['recipient_name'] ?? ''} · ${items.first['phone']}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                    AppButton(
                      title: 'Send next on WhatsApp',
                      variant: ButtonVariant.success,
                      icon: const Icon(LucideIcons.send, size: 18, color: Palette.white),
                      disabled: busy.value != null,
                      onPressed: () => send(items.first),
                      fullWidth: true,
                    ),
                  ],
                ),
              ),
            );
          }
          final r = items[i - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: WhatsAppQueueCard(row: r, busy: busy.value != null, onSend: () => send(r), onMark: (status) => mark(r, status)),
          );
        },
      ),
    );
  }
}

/// One queued WhatsApp message.
class WhatsAppQueueCard extends StatelessWidget {
  final OpsRow row;
  final bool busy;
  final VoidCallback onSend;
  final void Function(String status) onMark;
  const WhatsAppQueueCard({super.key, required this.row, required this.busy, required this.onSend, required this.onMark});

  @override
  Widget build(BuildContext context) {
    final r = row;
    final msg = r['message'];
    return AppCard(
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 4,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText('${r['recipient_name'] ?? 'Parent'} · ${r['phone']}', variant: TextVariant.label, maxLines: 1)),
              if (msg is Map)
                Flexible(
                  child: AppText('${msg['title']}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, textAlign: TextAlign.end),
                ),
            ],
          ),
          AppText('${r['body']}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              AppButton(title: 'Skip', size: ButtonSize.sm, variant: ButtonVariant.ghost, disabled: busy, onPressed: () => onMark('skipped')),
              AppButton(title: 'Mark sent', size: ButtonSize.sm, variant: ButtonVariant.outline, disabled: busy, onPressed: () => onMark('sent')),
              AppButton(
                title: 'WhatsApp',
                size: ButtonSize.sm,
                variant: ButtonVariant.success,
                icon: const Icon(LucideIcons.messageCircle, size: 16, color: Palette.white),
                disabled: busy,
                onPressed: onSend,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------------
// Templates
// ---------------------------------------------------------------------------------------------------------

class TemplatesTab extends HookConsumerWidget {
  final bool admin;
  final void Function(OpsRow template) onUse;
  const TemplatesTab({super.key, required this.admin, required this.onUse});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final q = useAsyncData<List<OpsRow>>(() async => await supabase.from('message_templates').select().order('category').order('name').limit(200));

    void edit([OpsRow? t]) => showAppSheet<void>(
      context,
      title: t == null ? 'New template' : 'Edit template',
      builder: (_) => TemplateFormSheet(template: t, onSaved: q.refetch),
    );

    Future<void> remove(OpsRow t) async {
      if (!await confirm(context, 'Delete the template "${t['name']}"? Automations using it stop until you pick another.', title: 'Delete template', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('message_templates').delete().eq('id', t['id']);
        toast.success('Template deleted');
        await q.refetch();
      } catch (e) {
        toast.error('Could not delete', errorMessage(e));
      }
    }

    final items = q.data;
    if (items == null) return ListView(padding: const EdgeInsets.all(Spacing.lg), children: [q.error != null ? _missingOr(q.error, q.refetch, 'Templates') : const SkeletonList(count: 4)]);
    return RefreshIndicator(
      onRefresh: q.refresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.xxl),
        addAutomaticKeepAlives: false,
        itemCount: items.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppText('Placeholders: ${placeholders.map((p) => '{$p}').join(' ')}', variant: TextVariant.small, tone: TextTone.muted),
                  ),
                  if (admin)
                    AppButton(
                      title: 'New',
                      size: ButtonSize.sm,
                      icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
                      onPressed: edit,
                    ),
                ],
              ),
            );
          }
          final t = items[i - 1];
          return Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: AppCard(
              padding: const EdgeInsets.all(Spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: AppText('${t['name']}', variant: TextVariant.label, maxLines: 1)),
                      AppBadge(label: categoryLabel('${t['category']}')),
                    ],
                  ),
                  AppText('${t['body']}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      if (admin)
                        AppIconButton(
                          label: 'Delete template',
                          size: 40,
                          icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive),
                          onPressed: () => remove(t),
                        ),
                      if (admin) AppButton(title: 'Edit', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => edit(t)),
                      AppButton(
                        title: 'Use',
                        size: ButtonSize.sm,
                        icon: const Icon(LucideIcons.send, size: 14, color: Palette.white),
                        onPressed: () => onUse(t),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class TemplateFormSheet extends HookConsumerWidget {
  final OpsRow? template;
  final VoidCallback onSaved;
  const TemplateFormSheet({super.key, this.template, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final t = template;
    final name = useState('${t?['name'] ?? ''}');
    final title = useState('${t?['title'] ?? ''}');
    final body = useTextEditingController(text: '${t?['body'] ?? ''}');
    final category = useState('${t?['category'] ?? 'general'}');
    final channels = useState<Set<String>>({
      ...((t?['channels'] as List?)?.map((e) => '$e') ?? const ['inapp', 'push']),
    });
    final saving = useState(false);

    Future<void> save() async {
      if (name.value.trim().isEmpty || body.text.trim().isEmpty) return toast.error('Add a name and the message');
      if (channels.value.isEmpty) return toast.error('Choose at least one channel');
      saving.value = true;
      final row = {
        'name': name.value.trim(),
        'title': title.value.trim().isEmpty ? name.value.trim() : title.value.trim(),
        'body': body.text.trim(),
        'category': category.value,
        'channels': channels.value.toList(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      try {
        if (t == null) {
          await supabase.from('message_templates').insert({...row, 'created_by': supabase.auth.currentUser?.id});
        } else {
          await supabase.from('message_templates').update(row).eq('id', t['id']);
        }
        toast.success(t == null ? 'Template added' : 'Template saved');
        onSaved();
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        final dup = '$e'.contains('23505');
        toast.error('Could not save', dup ? 'A template with this name already exists.' : errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    void insert(String p) {
      final sel = body.selection;
      final at = sel.isValid ? sel.start : body.text.length;
      final end = sel.isValid ? sel.end : body.text.length;
      body.value = TextEditingValue(
        text: body.text.replaceRange(at, end, '{$p}'),
        selection: TextSelection.collapsed(offset: at + p.length + 2),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Name', required: true, value: name.value, onChanged: (v) => name.value = v, maxLength: 80),
        AppInput(label: 'Notification title', value: title.value, onChanged: (v) => title.value = v, maxLength: 100, hint: 'Defaults to the name'),
        AppInput(label: 'Message', required: true, controller: body, multiline: true, minLines: 4, maxLength: 1000),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [for (final p in placeholders) AppChip(label: '{$p}', selected: false, outline: true, onTap: () => insert(p))],
        ),
        AppSelect<String>(
          label: 'Category',
          value: category.value,
          onChanged: (v) => category.value = v,
          options: [for (final c in templateCategories) SelectOption(value: c, label: categoryLabel(c))],
        ),
        const AppText('Default channels', variant: TextVariant.label),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final e in channelLabels.entries)
              AppChip(
                label: e.value,
                selected: channels.value.contains(e.key),
                onTap: () => channels.value = channels.value.contains(e.key) ? ({...channels.value}..remove(e.key)) : {...channels.value, e.key},
              ),
          ],
        ),
        AppButton(title: 'Save template', loading: saving.value, onPressed: save, fullWidth: true),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------------------
// Automations (admin)
// ---------------------------------------------------------------------------------------------------------

class AutomationsTab extends HookConsumerWidget {
  const AutomationsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = useAsyncData<({List<OpsRow> triggers, List<OpsRow> templates})>(() async {
      final t = await supabase.from('message_triggers').select().limit(20);
      final tpl = await supabase.from('message_templates').select('id, name, channels').order('name').limit(200);
      return (triggers: t, templates: tpl);
    });
    final d = q.data;
    if (d == null) return ListView(padding: const EdgeInsets.all(Spacing.lg), children: [q.error != null ? _missingOr(q.error, q.refetch, 'Automations') : const SkeletonList(count: 4)]);
    final byEvent = {for (final t in d.triggers) '${t['event']}': t};
    return RefreshIndicator(
      onRefresh: q.refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.xxl),
        children: [
          const AppText('Automatic messages run every 15 minutes. Each student is messaged once per event.', variant: TextVariant.caption, tone: TextTone.muted),
          const SizedBox(height: Spacing.md),
          for (final e in triggerEvents)
            Padding(
              padding: const EdgeInsets.only(bottom: Spacing.md),
              child: TriggerCard(event: e, row: byEvent[e], templates: d.templates, onSaved: q.refetch),
            ),
        ],
      ),
    );
  }
}

class TriggerCard extends HookConsumerWidget {
  final String event;
  final OpsRow? row;
  final List<OpsRow> templates;
  final Future<void> Function() onSaved;
  const TriggerCard({super.key, required this.event, required this.row, required this.templates, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final enabled = useState(row?['enabled'] == true);
    final templateId = useState<String?>(row?['template_id'] as String?);
    final sendTo = useState('${row?['send_to'] ?? 'parents'}');
    final channels = useState<Set<String>>({
      ...((row?['channels'] as List?)?.map((e) => '$e') ?? const ['inapp', 'push']),
    });
    final day = useState(((row?['config'] as Map?)?['day'] as num?)?.toInt() ?? 10);
    final saving = useState(false);
    final dirty = useState(false);
    void touch() => dirty.value = true;

    Future<void> save() async {
      if (enabled.value && templateId.value == null) return toast.error('Pick the template to send');
      if (channels.value.isEmpty) return toast.error('Choose at least one channel');
      saving.value = true;
      try {
        await supabase.from('message_triggers').upsert({
          'event': event,
          'enabled': enabled.value,
          'template_id': templateId.value,
          'send_to': sendTo.value,
          'channels': channels.value.toList(),
          'config': event == 'fee_due' ? {'day': day.value} : <String, Object>{},
          'updated_by': supabase.auth.currentUser?.id,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
        dirty.value = false;
        toast.success('${triggerLabel(event)}: ${enabled.value ? 'on' : 'off'}');
        await onSaved();
      } catch (e) {
        toast.error('Could not save', errorMessage(e));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText(triggerLabel(event), variant: TextVariant.label),
                    AppText(triggerWhen(event), variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
              Switch.adaptive(
                value: enabled.value,
                onChanged: (v) {
                  enabled.value = v;
                  touch();
                },
              ),
            ],
          ),
          if (enabled.value || dirty.value) ...[
            AppSelect<String?>(
              label: 'Template',
              value: templateId.value,
              placeholder: 'Choose template',
              onChanged: (v) {
                templateId.value = v;
                touch();
              },
              options: [for (final t in templates) SelectOption(value: '${t['id']}', label: '${t['name']}')],
            ),
            Segmented<String>(
              value: sendTo.value,
              onChanged: (v) {
                sendTo.value = v;
                touch();
              },
              options: [for (final e in sendToLabels.entries) SegmentOption(value: e.key, label: e.value)],
            ),
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                for (final e in channelLabels.entries)
                  AppChip(
                    label: e.value,
                    selected: channels.value.contains(e.key),
                    onTap: () {
                      channels.value = channels.value.contains(e.key) ? ({...channels.value}..remove(e.key)) : {...channels.value, e.key};
                      touch();
                    },
                  ),
              ],
            ),
            if (event == 'fee_due')
              AppSelect<int>(
                label: 'Day of the month',
                value: day.value,
                onChanged: (v) {
                  day.value = v;
                  touch();
                },
                options: [for (var d = 1; d <= 28; d++) SelectOption(value: d, label: '$d')],
              ),
          ],
          if (dirty.value) AppButton(title: 'Save', size: ButtonSize.sm, loading: saving.value, onPressed: save, fullWidth: true),
        ],
      ),
    );
  }
}
