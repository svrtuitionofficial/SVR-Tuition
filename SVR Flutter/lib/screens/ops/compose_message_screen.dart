import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show getTodayIST;
import '../../lib/device_tier.dart' show listCacheExtent;
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ops_logic.dart';

typedef Named = ({String id, String name});

/// A template's notification title, else its name.
String _titleOf(Map<String, dynamic>? t) {
  final title = '${t?['title'] ?? ''}'.trim();
  return title.isNotEmpty ? title : '${t?['name'] ?? ''}';
}

/// Batches (admin: all active; tutor: own active) and the students the sender may pick one by one.
Future<({List<Named> batches, List<Named> students})> loadComposeScope(bool admin, String uid) async {
  if (admin) {
    final b = await supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(500);
    final s = await supabase.from('profiles').select('id, full_name').eq('role', 'student').eq('is_active', true).order('full_name').limit(3000);
    return (batches: [for (final r in b) (id: '${r['id']}', name: '${r['name'] ?? 'Batch'}')], students: [for (final r in s) (id: '${r['id']}', name: '${r['full_name'] ?? 'Student'}')]);
  }
  final links = await supabase.from('batch_tutors').select('batches:batch_id(id, name, is_active)').eq('tutor_id', uid);
  final batches = <Named>[];
  for (final l in links) {
    final raw = l['batches'];
    final b = raw is List ? (raw.isNotEmpty ? raw.first as Map? : null) : raw as Map?;
    if (b != null && b['is_active'] == true) batches.add((id: '${b['id']}', name: '${b['name'] ?? 'Batch'}'));
  }
  batches.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  if (batches.isEmpty) return (batches: batches, students: const <Named>[]);
  final rows = await supabase.from('enrollments').select('student_id, profiles:student_id(full_name)').inFilter('batch_id', [for (final b in batches) b.id]).eq('is_active', true).limit(3000);
  final seen = <String, String>{};
  for (final r in rows) {
    final p = r['profiles'];
    final name = (p is Map ? p['full_name'] : null) ?? 'Student';
    seen['${r['student_id']}'] = '$name';
  }
  final students = [for (final e in seen.entries) (id: e.key, name: e.value)]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return (batches: batches, students: students);
}

/// Compose a message: audience → template or free text with placeholders → live preview for a real recipient →
/// channels → send now or schedule (IST, optional daily / weekly repeat).
class ComposeMessageScreen extends HookConsumerWidget {
  final Map<String, dynamic>? template;

  /// Tests inject the batches / students and templates instead of querying Supabase.
  @visibleForTesting
  final Future<({List<Named> batches, List<Named> students})> Function()? scopeLoader;
  @visibleForTesting
  final Future<List<Map<String, dynamic>>> Function()? templatesLoader;
  const ComposeMessageScreen({super.key, this.template, this.scopeLoader, this.templatesLoader});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final admin = ref.watch(roleProvider) == UserRole.admin;
    final uid = ref.watch(userIdProvider) ?? '';
    final scope = useFuture(useMemoized(() => scopeLoader?.call() ?? loadComposeScope(admin, uid), [admin, uid]));
    final templates = useFuture(
      useMemoized(
        () async => templatesLoader != null
            ? await templatesLoader!()
            : await supabase.from('message_templates').select('id, name, title, body, category, channels').order('category').order('name').limit(200),
      ),
    );

    final mode = useState('batches');
    final batchIds = useState<Set<String>>({});
    final students = useState<Map<String, String>>({});
    final sendTo = useState('parents');
    final templateId = useState<String?>(template?['id'] as String?);
    final category = useState('${template?['category'] ?? 'general'}');
    final title = useTextEditingController(text: _titleOf(template));
    final body = useTextEditingController(text: '${template?['body'] ?? ''}');
    useListenable(title);
    useListenable(body);
    final channels = useState<Set<String>>({
      ...((template?['channels'] as List?)?.map((e) => '$e') ?? const ['inapp', 'push']),
    });
    final when = useState('now');
    final date = useState<String?>(getTodayIST());
    final time = useState('18:00');
    final repeat = useState('none');
    final sending = useState(false);
    final preview = useState<Map<String, dynamic>?>(null);
    final previewError = useState<String?>(null);

    Map<String, Object?> audience() => switch (mode.value) {
      'all' => {'all': true},
      'students' => {'studentIds': students.value.keys.toList()},
      _ => {'batchIds': batchIds.value.toList()},
    };
    final hasAudience = mode.value == 'all' || (mode.value == 'students' ? students.value.isNotEmpty : batchIds.value.isNotEmpty);
    final used = usedPlaceholders([title.text, body.text]);
    final usedKey = (used.toList()..sort()).join(',');
    final audienceKey = '${mode.value}|${batchIds.value.join(',')}|${students.value.keys.join(',')}|${sendTo.value}';

    // Recipient count + one real recipient's placeholder values; asked again when the audience or the set of
    // placeholders changes (not on every keystroke).
    useEffect(() {
      if (!hasAudience) {
        preview.value = null;
        return null;
      }
      var alive = true;
      final t = Timer(const Duration(milliseconds: 600), () async {
        try {
          final res = await api<Map<String, dynamic>>('/api/messaging/preview', body: {'audience': audience(), 'sendTo': sendTo.value, 'title': title.text, 'body': body.text});
          if (alive) {
            preview.value = res;
            previewError.value = null;
          }
        } catch (e) {
          if (alive) previewError.value = isMissingSchema(e) ? 'Messaging needs the one-time update ($opsMigration).' : errorMessage(e);
        }
      });
      return () {
        alive = false;
        t.cancel();
      };
    }, [audienceKey, usedKey]);

    void applyTemplate(String? id) {
      templateId.value = id;
      final t = (templates.data ?? const []).where((r) => r['id'] == id).firstOrNull;
      if (t == null) return;
      title.text = _titleOf(t);
      body.text = '${t['body'] ?? ''}';
      category.value = '${t['category'] ?? 'general'}';
      final ch = ((t['channels'] as List?) ?? const []).map((e) => '$e').toSet();
      if (ch.isNotEmpty) channels.value = ch;
    }

    void insertPlaceholder(String p) {
      final sel = body.selection;
      final text = body.text;
      final at = sel.isValid ? sel.start : text.length;
      final end = sel.isValid ? sel.end : text.length;
      body.value = TextEditingValue(
        text: text.replaceRange(at, end, '{$p}'),
        selection: TextSelection.collapsed(offset: at + p.length + 2),
      );
    }

    Future<void> pickStudents(List<Named> all) async {
      final picked = await showAppSheet<Map<String, String>>(
        context,
        title: 'Choose students',
        scroll: false,
        builder: (_) => _NamedPicker(all: all, initial: students.value, noun: 'student'),
      );
      if (picked != null) students.value = picked;
    }

    Future<void> pickBatches(List<Named> all) async {
      final initial = {
        for (final b in all)
          if (batchIds.value.contains(b.id)) b.id: b.name,
      };
      final picked = await showAppSheet<Map<String, String>>(
        context,
        title: 'Choose batches',
        scroll: false,
        builder: (_) => _NamedPicker(all: all, initial: initial, noun: 'batch'),
      );
      if (picked != null) batchIds.value = picked.keys.toSet();
    }

    String audienceLabel(List<Named> batches) => switch (mode.value) {
      'all' => 'Everyone',
      'students' => students.value.length <= 3 ? students.value.values.join(', ') : '${students.value.length} students',
      _ => [
        for (final b in batches)
          if (batchIds.value.contains(b.id)) b.name,
      ].join(', '),
    };

    Future<void> send(List<Named> batches) async {
      if (!hasAudience) return toast.error('Choose who should receive this message');
      if (title.text.trim().isEmpty || body.text.trim().isEmpty) return toast.error('Add a title and the message');
      if (channels.value.isEmpty) return toast.error('Choose at least one channel');
      DateTime? at;
      if (when.value == 'later') {
        at = istInstant(date.value, time.value);
        if (at == null || at.isBefore(DateTime.now())) return toast.error('Pick a time in the future');
      }
      final n = preview.value?['recipients'];
      final who = n is num ? '${n.toInt()} ${n == 1 ? 'person' : 'people'}' : audienceLabel(batches);
      final question = at == null
          ? 'Send "${title.text.trim()}" to $who now?'
          : 'Schedule "${title.text.trim()}" for ${formatIstShort(at)}${repeat.value != 'none' ? ', repeating ${repeat.value}' : ''}?';
      if (!await confirm(context, question, title: at == null ? 'Send message' : 'Schedule message', confirmLabel: at == null ? 'Send' : 'Schedule')) return;
      sending.value = true;
      try {
        final res = await api<Map<String, dynamic>>(
          '/api/messaging/send',
          body: {
            'title': title.text.trim(),
            'body': body.text.trim(),
            'templateId': ?templateId.value,
            'category': category.value,
            'audience': audience(),
            'audienceLabel': audienceLabel(batches),
            'sendTo': sendTo.value,
            'channels': channels.value.toList(),
            if (at != null) 'sendAt': at.toIso8601String(),
            'repeat': at == null ? 'none' : repeat.value,
          },
          timeout: const Duration(seconds: 75),
        );
        if (res['scheduled'] == true) {
          toast.success('Message scheduled', formatIstShort(at!));
        } else {
          final s = (res['stats'] as Map?) ?? const {};
          final parts = [
            '${s['recipients'] ?? 0} recipients',
            if ((s['pushSent'] ?? 0) != 0) '${s['pushSent']} push',
            if ((s['emailQueued'] ?? 0) != 0) '${s['emailQueued']} emails queued',
            if ((s['waQueued'] ?? 0) != 0) '${s['waQueued']} in WhatsApp queue',
          ];
          toast.success('Message sent', parts.join(' · '));
        }
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (e) {
        toast.error(at == null ? 'Could not send' : 'Could not schedule', errorMessage(e));
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    final sample = preview.value?['sample'] as Map?;
    final vars = Map<String, Object?>.from((sample?['vars'] as Map?) ?? const {});

    Widget content() {
      if (scope.hasError) return isMissingSchema(scope.error) ? const SetupNeededState(migration: opsMigration, feature: 'Messaging') : ErrorState(error: scope.error);
      if (!scope.hasData || scope.data == null) return const SkeletonList(count: 4);
      final s = scope.data!;
      if (!admin && s.batches.isEmpty) return const EmptyState(title: 'No batches assigned', description: 'You can message the batches you teach once an admin links you to one.');
      final tpl = templates.data ?? const <Map<String, dynamic>>[];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'Who'),
                Segmented<String>(
                  value: mode.value,
                  onChanged: (v) => mode.value = v,
                  options: [
                    const SegmentOption(value: 'batches', label: 'Batches'),
                    const SegmentOption(value: 'students', label: 'Students'),
                    if (admin) const SegmentOption(value: 'all', label: 'Everyone'),
                  ],
                ),
                if (mode.value == 'batches') ...[
                  AppButton(
                    title: batchIds.value.isEmpty ? 'Choose batches' : '${batchIds.value.length} batch${batchIds.value.length == 1 ? '' : 'es'} · change',
                    variant: ButtonVariant.outline,
                    icon: const Icon(LucideIcons.layers, size: 16),
                    disabled: s.batches.isEmpty,
                    onPressed: () => pickBatches(s.batches),
                  ),
                  if (batchIds.value.isNotEmpty) AppText(audienceLabel(s.batches), variant: TextVariant.caption, tone: TextTone.muted, maxLines: 3),
                  if (s.batches.isEmpty) const AppText('No active batches', tone: TextTone.muted),
                ],
                if (mode.value == 'students')
                  AppButton(
                    title: students.value.isEmpty ? 'Choose students' : '${students.value.length} selected · change',
                    variant: ButtonVariant.outline,
                    icon: const Icon(LucideIcons.users, size: 16),
                    onPressed: () => pickStudents(s.students),
                  ),
                if (mode.value == 'all') const AppText('Every active student (and their parents, if chosen below).', variant: TextVariant.caption, tone: TextTone.muted),
                const AppText('Send to', variant: TextVariant.label),
                Segmented<String>(
                  value: sendTo.value,
                  onChanged: (v) => sendTo.value = v,
                  options: [for (final e in sendToLabels.entries) SegmentOption(value: e.key, label: e.value)],
                ),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'Message'),
                if (tpl.isNotEmpty)
                  AppSelect<String?>(
                    label: 'Template',
                    value: templateId.value,
                    searchable: tpl.length > 8,
                    onChanged: applyTemplate,
                    placeholder: 'Free text',
                    options: [for (final t in tpl) SelectOption(value: '${t['id']}', label: '${t['name']}', description: categoryLabel('${t['category']}'))],
                  ),
                AppInput(label: 'Title', controller: title, maxLength: 100),
                AppInput(label: 'Message', controller: body, multiline: true, minLines: 4, maxLength: 1000),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final p in placeholders) AppChip(label: '{$p}', selected: false, outline: true, onTap: () => insertPlaceholder(p))],
                ),
              ],
            ),
          ),
          AppCard(
            color: c.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                CardHeader(
                  title: 'Preview',
                  subtitle: !hasAudience
                      ? 'Choose who receives it'
                      : previewError.value ??
                            (preview.value == null
                                ? 'Counting recipients…'
                                : 'Reaches ${preview.value!['recipients']} (${preview.value!['withApp']} with the app${(preview.value!['phoneOnly'] ?? 0) != 0 ? ', ${preview.value!['phoneOnly']} WhatsApp only' : ''})'),
                ),
                if (sample != null) AppText('To ${sample['name']} (${sample['role']})', variant: TextVariant.small, tone: TextTone.muted),
                AppText(renderTemplate(title.text.isEmpty ? 'Title' : title.text, vars), variant: TextVariant.label),
                AppText(renderTemplate(body.text.isEmpty ? 'Your message appears here.' : body.text, vars), variant: TextVariant.caption),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'Channels', subtitle: 'Push and email follow each person\'s notification settings'),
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
                if (channels.value.contains('whatsapp_queue'))
                  const AppText('WhatsApp messages are queued in the WhatsApp tab: you send each one from your phone with one tap.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.md,
              children: [
                const CardHeader(title: 'When'),
                Segmented<String>(
                  value: when.value,
                  onChanged: (v) => when.value = v,
                  options: const [
                    SegmentOption(value: 'now', label: 'Send now'),
                    SegmentOption(value: 'later', label: 'Schedule'),
                  ],
                ),
                if (when.value == 'later') ...[
                  Wrap(
                    spacing: Spacing.md,
                    runSpacing: Spacing.md,
                    children: [
                      SizedBox(
                        width: 170,
                        child: DateField(label: 'Date', value: date.value, onChanged: (v) => date.value = v, minimumDate: DateTime.now().subtract(const Duration(days: 1))),
                      ),
                      SizedBox(
                        width: 130,
                        child: DateField(label: 'Time (IST)', value: time.value, mode: DateFieldMode.time, onChanged: (v) => time.value = v),
                      ),
                    ],
                  ),
                  AppSelect<String>(
                    label: 'Repeat',
                    value: repeat.value,
                    onChanged: (v) => repeat.value = v,
                    options: const [
                      SelectOption(value: 'none', label: 'Once'),
                      SelectOption(value: 'daily', label: 'Every day'),
                      SelectOption(value: 'weekly', label: 'Every week'),
                    ],
                  ),
                ],
              ],
            ),
          ),
          AppButton(
            title: when.value == 'now' ? 'Send now' : 'Schedule',
            loading: sending.value,
            disabled: !hasAudience,
            icon: Icon(when.value == 'now' ? LucideIcons.send : LucideIcons.calendarClock, size: 18, color: Palette.white),
            onPressed: () => send(s.batches),
            fullWidth: true,
            size: ButtonSize.lg,
          ),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'New message'),
      body: AppScreen(child: content()),
    );
  }
}

class _NamedPicker extends HookConsumerWidget {
  final List<Named> all;
  final Map<String, String> initial;
  final String noun;
  const _NamedPicker({required this.all, required this.initial, required this.noun});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final q = useState('');
    final picked = useState<Map<String, String>>({...initial});
    final list = useMemoized(() => q.value.isEmpty ? all : all.where((s) => s.name.toLowerCase().contains(q.value.toLowerCase())).toList(), [all, q.value]);
    final maxH = MediaQuery.sizeOf(context).height * 0.5;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(
          placeholder: 'Search ${noun == 'batch' ? 'batches' : 'students'}',
          value: q.value,
          onChanged: (v) => q.value = v,
          left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
        ),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: list.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(Spacing.lg),
                    child: AppText('Nothing found', tone: TextTone.muted, textAlign: TextAlign.center),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    addAutomaticKeepAlives: false,
                    scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final s = list[i];
                      final on = picked.value.containsKey(s.id);
                      return CheckboxListTile(
                        dense: true,
                        value: on,
                        activeColor: c.primary,
                        title: AppText(s.name, maxLines: 1),
                        onChanged: (_) => picked.value = on ? ({...picked.value}..remove(s.id)) : {...picked.value, s.id: s.name},
                      );
                    },
                  ),
          ),
        ),
        AppButton(
          title: picked.value.isEmpty
              ? 'Done'
              : 'Use ${picked.value.length} ${noun == 'batch' ? (picked.value.length == 1 ? 'batch' : 'batches') : (picked.value.length == 1 ? 'student' : 'students')}',
          onPressed: () => Navigator.of(context).pop(picked.value),
          fullWidth: true,
        ),
      ],
    );
  }
}
