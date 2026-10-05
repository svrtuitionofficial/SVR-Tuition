import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/share.dart';
import '../../models/models.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';
import 'ai_widgets.dart';

const suggestedQuestions = [
  'Who has not paid fees this month?',
  'Students with attendance below 75%',
  'How full are our batches?',
  'Who was absent 3 classes in a row?',
  'Top 10 performers in the last 3 months',
  'Revenue for the last 6 months',
  'Payments waiting for approval',
  'Fees collected this week',
  'New admissions in the last 30 days',
  'Upcoming exams in the next 2 weeks',
  'Homework completion by batch',
  'Students without a parent linked',
  'Birthdays this week',
];

/// A4 Ask Your Data (admin): plain-language questions answered by whitelisted server reports (never model SQL).
class AskDataScreen extends HookConsumerWidget {
  const AskDataScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final perf = ref.watch(perfProvider);
    final isAdmin = ref.watch(roleProvider) == UserRole.admin;
    final input = useTextEditingController();
    final messages = useState<List<AskMessage>>(const []);
    final remaining = useState<int?>(null);
    final unavailable = useState(false);
    final scroll = useScrollController();
    final busy = messages.value.any((m) => m.pending);

    void toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scroll.hasClients) scroll.animateTo(scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        });

    Future<void> ask([String? preset]) async {
      final q = (preset ?? input.text).trim();
      if (q.length < 3 || busy) return;
      input.clear();
      FocusScope.of(context).unfocus();
      final index = messages.value.length;
      messages.value = [...messages.value, AskMessage(question: q, pending: true)];
      toBottom();
      AskMessage done;
      try {
        final res = await aiPost('/api/ai/ask-data', {'question': q});
        remaining.value = (res['remaining'] as num?)?.toInt();
        unavailable.value = false;
        done = AskMessage(
          question: q,
          answer: '${res['answer'] ?? ''}',
          tool: res['tool'] as String?,
          table: AskTable.fromJson(res['table']),
          actions: [for (final a in (res['actions'] as List? ?? const [])) if (a is Map && '${a['route']}'.startsWith('/admin')) (label: '${a['label']}', route: '${a['route']}')],
        );
      } catch (e) {
        unavailable.value = isAiUnavailable(e);
        done = AskMessage(question: q, error: aiErrorText(e));
      }
      if (!context.mounted) return;
      messages.value = [for (var i = 0; i < messages.value.length; i++) i == index ? done : messages.value[i]];
      toBottom();
    }

    Future<void> exportCsv(AskMessage m) async {
      final t = m.table;
      if (t == null) return;
      try {
        final ok = await shareTextFile(t.toCsvText(), 'svr-${m.tool ?? 'report'}-${getTodayIST()}.csv', 'text/csv');
        if (ok) toast.success('Exported ${t.rows.length} rows');
      } catch (e) {
        toast.error('Could not export the table');
      }
    }

    if (!isAdmin) {
      return Scaffold(
        appBar: stackAppBar(context, ref, 'Ask Your Data'),
        body: Padding(padding: const EdgeInsets.all(Spacing.lg), child: EmptyState(title: 'Admins only', description: 'Ask Your Data is available to the centre admin.', icon: Icon(LucideIcons.lock, size: 26, color: c.mutedForeground))),
      );
    }

    final list = messages.value;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Ask Your Data', actions: [
        if (list.isNotEmpty) AppIconButton(label: 'Clear conversation', onPressed: busy ? null : () => messages.value = const [], icon: Icon(LucideIcons.eraser, size: 18, color: c.foreground)),
      ]),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.all(Spacing.lg),
                scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
                addAutomaticKeepAlives: false,
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: list.length + 1,
                itemBuilder: (_, i) {
                  if (i == 0) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: Spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.md,
                        children: [
                          if (unavailable.value) const AiUnavailableState(),
                          if (list.isEmpty) ...[
                            const AppText('Ask about fees, attendance, batches, tests, homework or admissions.', variant: TextVariant.body, tone: TextTone.muted),
                            const AiDisclaimer('Answers come from fixed, read-only reports on your data. The AI only picks the report and words the answer; it never sees student names.'),
                          ],
                          Wrap(spacing: 6, runSpacing: 6, children: [
                            for (final q in list.isEmpty ? suggestedQuestions : suggestedQuestions.take(4)) AppChip(label: q, selected: false, outline: true, onTap: busy ? () {} : () => ask(q)),
                          ]),
                        ],
                      ),
                    );
                  }
                  final m = list[i - 1];
                  return Padding(
                    key: ValueKey('m$i'),
                    padding: const EdgeInsets.only(bottom: Spacing.lg),
                    child: AskDataBubble(message: m, onAction: (route) => context.push(route), onExport: () => exportCsv(m)),
                  );
                },
              ),
            ),
            Container(
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
              padding: EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.md, Spacing.sm + MediaQuery.paddingOf(context).bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: [
                  Row(
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: AppInput(
                          controller: input,
                          placeholder: 'Ask a question about your centre…',
                          textInputAction: TextInputAction.send,
                          onSubmitted: ask,
                          enabled: !busy,
                          maxLength: 300,
                        ),
                      ),
                      AppIconButton(label: 'Ask', onPressed: busy ? null : ask, variant: ButtonVariant.primary, icon: const Icon(LucideIcons.sendHorizontal, size: 18, color: Palette.white)),
                    ],
                  ),
                  if (remaining.value != null) AppText('${remaining.value} questions left today', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

