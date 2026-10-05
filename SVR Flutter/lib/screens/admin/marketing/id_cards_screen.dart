import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../components/pdf/pdf_viewer_screen.dart';
import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../../engagement/id_card_pdf.dart';
import '../../engagement/rewards_data.dart';
import '../../engagement/student_picker.dart';

enum _Tab { cards, certificates, issued }

/// Most students in one PDF (photos are held in memory while the document is built).
const _maxPerPdf = 200;

/// A9: bulk ID cards (CR80, 10 per A4 or single) and certificates with verification QR + issue log.
class IdCardsScreen extends HookConsumerWidget {
  const IdCardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final tab = useState(_Tab.cards);
    final data = useAsyncData(loadStudentPicks);
    final search = useTextEditingController();
    final query = useValueListenable(search).text;
    final batch = useState('');
    final selected = useState<Set<String>>({});
    final sheet = useState(true);
    final validity = useState(idCardValidity(DateTime.now()));
    final busy = useState(false);
    final logVersion = useState(0);

    final all = data.data?.students ?? const <StudentPick>[];
    final shown = useMemoized(() => filterPicks(all, query, batch.value), [all, query, batch.value]);
    final allShownSelected = shown.isNotEmpty && shown.every((s) => selected.value.contains(s.id));
    final picked = [for (final s in all) if (selected.value.contains(s.id)) s];

    void toggle(String id) {
      final next = {...selected.value};
      next.contains(id) ? next.remove(id) : next.add(id);
      selected.value = next;
    }

    void toggleAll() {
      final next = {...selected.value};
      if (allShownSelected) {
        next.removeAll(shown.map((s) => s.id));
      } else {
        next.addAll(shown.map((s) => s.id));
      }
      selected.value = next;
    }

    bool tooMany() {
      if (picked.length <= _maxPerPdf) return false;
      toast.error('Too many students', 'Pick at most $_maxPerPdf at a time (filter by batch).');
      return true;
    }

    Future<void> makeCards() async {
      if (picked.isEmpty || tooMany()) return;
      final cards = [for (final s in picked) IdCardData(id: s.id, name: s.name, batch: s.batchLabel, phone: s.phone, photoUrl: s.avatarUrl)];
      await openPdfViewer(
        context,
        title: 'ID cards',
        subtitle: '${cards.length} student${cards.length == 1 ? '' : 's'} · ${sheet.value ? '10 per A4 sheet' : 'single cards'}',
        fileName: pdfFileName('SVR ID cards ${getTodayIST()}'),
        load: () => idCardsPdfBytes(cards, sheet: sheet.value, validity: validity.value),
      );
    }

    Future<void> editValidity() async {
      final v = await showAppSheet<String>(context, title: 'Validity text', builder: (_) => _TextSheet(initial: validity.value, label: 'Printed on every card', action: 'Use this'));
      if (v != null && v.trim().isNotEmpty) validity.value = v.trim();
    }

    Future<void> issueCertificates() async {
      if (picked.isEmpty || tooMany()) return;
      final cfg = await showAppSheet<_CertConfig>(context, title: 'Issue certificates', subtitle: '${picked.length} student${picked.length == 1 ? '' : 's'} selected', builder: (_) => const _IssueSheet());
      if (cfg == null || !context.mounted) return;
      if (!await confirm(context, 'Issue "${cfg.title}" to ${picked.length} student${picked.length == 1 ? '' : 's'}? Each gets a numbered certificate that anyone can verify by scanning its QR code.', title: 'Issue certificates', confirmLabel: 'Issue')) return;
      busy.value = true;
      try {
        final issued = <Map<String, dynamic>>[];
        for (var i = 0; i < picked.length; i += 200) {
          final part = picked.sublist(i, (i + 200).clamp(0, picked.length));
          final rows = await supabase
              .from('certificates')
              .insert([
                for (final s in part)
                  {'student_id': s.id, 'student_name': s.name, 'type': cfg.type, 'title': cfg.title, 'description': cfg.description, 'issued_on': cfg.date},
              ])
              .select('number, student_name, type, title, description, issued_on');
          issued.addAll(rows);
        }
        logVersion.value++;
        toast.success('${issued.length} certificate${issued.length == 1 ? '' : 's'} issued', 'Opening the PDF to print or share');
        if (!context.mounted) return;
        await openPdfViewer(
          context,
          title: 'Certificates',
          subtitle: cfg.title,
          fileName: pdfFileName('SVR certificates ${cfg.date}'),
          load: () => certificatesPdfBytes([for (final r in issued) _certData(r)]),
        );
      } catch (e) {
        toast.error(isMissingSchema(e) ? 'Run $engagementMigration first' : 'Could not issue certificates', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Widget picker() {
      if (data.error != null && data.data == null) return Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: data.error, onRetry: data.refetch));
      if (data.data == null) return const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList(count: 6));
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
            sliver: SliverToBoxAdapter(
              child: StudentFilterBar(
                search: search,
                batchId: batch.value,
                batches: data.data!.batches,
                onBatch: (v) => batch.value = v,
                visible: shown.length,
                selected: selected.value.length,
                allVisibleSelected: allShownSelected,
                onToggleAll: toggleAll,
              ),
            ),
          ),
          if (shown.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(Spacing.lg),
                child: EmptyState(title: all.isEmpty ? 'No active students' : 'No students match', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground)),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (_, i) => StudentPickRow(s: shown[i], selected: selected.value.contains(shown[i].id), onTap: () => toggle(shown[i].id)),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: Spacing.lg)),
        ],
      );
    }

    Widget bottomBar() => Container(
      decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
      padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm + MediaQuery.paddingOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          if (tab.value == _Tab.cards) ...[
            Segmented<bool>(
              value: sheet.value,
              options: const [SegmentOption(value: true, label: '10 per A4'), SegmentOption(value: false, label: 'Single')],
              onChanged: (v) => sheet.value = v,
            ),
            Tap(
              onTap: editValidity,
              semanticsLabel: 'Change validity text',
              child: Row(
                spacing: Spacing.xs,
                children: [
                  Icon(LucideIcons.calendarClock, size: 14, color: c.mutedForeground),
                  Flexible(child: AppText(validity.value, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  AppText('Change', variant: TextVariant.small, color: c.primary),
                ],
              ),
            ),
            AppButton(
              title: picked.isEmpty ? 'Select students' : 'Create ${picked.length} ID card${picked.length == 1 ? '' : 's'}',
              icon: const Icon(LucideIcons.idCard, size: 16, color: Colors.white),
              onPressed: picked.isEmpty ? null : makeCards,
            ),
          ] else
            AppButton(
              title: picked.isEmpty ? 'Select students' : 'Issue certificate${picked.length == 1 ? '' : 's'} (${picked.length})',
              icon: const Icon(LucideIcons.award, size: 16, color: Colors.white),
              loading: busy.value,
              onPressed: picked.isEmpty ? null : issueCertificates,
            ),
        ],
      ),
    );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'ID Cards & Certificates'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, 0),
            child: Segmented<_Tab>(
              value: tab.value,
              scrollable: true,
              options: const [SegmentOption(value: _Tab.cards, label: 'ID cards'), SegmentOption(value: _Tab.certificates, label: 'Certificates'), SegmentOption(value: _Tab.issued, label: 'Issued')],
              onChanged: (v) => tab.value = v,
            ),
          ),
          Expanded(child: tab.value == _Tab.issued ? _IssuedLog(key: ValueKey(logVersion.value)) : picker()),
          if (tab.value != _Tab.issued && data.data != null) bottomBar(),
        ],
      ),
    );
  }
}

CertificateData _certData(Map<String, dynamic> r) => CertificateData(
  number: '${r['number']}',
  name: '${r['student_name']}',
  type: '${r['type']}',
  title: '${r['title']}',
  description: r['description'] as String?,
  issuedOn: formatDisplayDateIST('${r['issued_on']}', 'd MMM y'),
  verifyUrl: verifyUrl('${r['number']}'),
);

class _CertConfig {
  final String type, title, date;
  final String? description;
  const _CertConfig(this.type, this.title, this.date, this.description);
}

class _IssueSheet extends HookWidget {
  const _IssueSheet();

  @override
  Widget build(BuildContext context) {
    final type = useState('completion');
    final title = useTextEditingController(text: defaultCertificateTitle('completion'));
    final desc = useTextEditingController();
    final date = useState(getTodayIST());
    final error = useState<String?>(null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(
          label: 'Certificate type',
          value: type.value,
          options: [for (final e in certificateTypes.entries) SelectOption(value: e.key, label: e.value)],
          onChanged: (v) {
            if (title.text.trim().isEmpty || title.text == defaultCertificateTitle(type.value)) title.text = defaultCertificateTitle(v);
            type.value = v;
          },
        ),
        AppInput(label: 'Title (printed under the name)', controller: title, required: true, maxLength: 120, placeholder: 'e.g. Completed Class 10 Maths 2026'),
        AppInput(label: 'Details', controller: desc, multiline: true, maxLength: 300, placeholder: 'Optional, e.g. Scored 98% in the final test'),
        DateField(label: 'Issue date', value: date.value, onChanged: (v) => date.value = v, maximumDate: DateTime.now().add(const Duration(days: 365))),
        if (error.value != null) AppText(error.value!, variant: TextVariant.caption, tone: TextTone.destructive),
        AppButton(
          title: 'Continue',
          fullWidth: true,
          onPressed: () {
            if (title.text.trim().length < 3) {
              error.value = 'Enter a title (3+ characters)';
              return;
            }
            Navigator.of(context).pop(_CertConfig(type.value, title.text.trim(), date.value, desc.text.trim().isEmpty ? null : desc.text.trim()));
          },
        ),
      ],
    );
  }
}

class _TextSheet extends HookWidget {
  final String initial, label, action;
  const _TextSheet({required this.initial, required this.label, required this.action});

  @override
  Widget build(BuildContext context) {
    final ctl = useTextEditingController(text: initial);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: label, controller: ctl, maxLength: 60),
        AppButton(title: action, fullWidth: true, onPressed: () => Navigator.of(context).pop(ctl.text)),
      ],
    );
  }
}

/// Issued certificates (latest 100, searchable): re-print one, or withdraw / restore it.
class _IssuedLog extends HookConsumerWidget {
  const _IssuedLog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final search = useTextEditingController();
    final q = useValueListenable(search).text.trim();
    final debounced = useState('');
    useEffect(() {
      final t = Future.delayed(const Duration(milliseconds: 350), () => debounced.value = q);
      return () => t.ignore();
    }, [q]);
    final data = useAsyncData<List<Map<String, dynamic>>>(() async {
      var b = supabase.from('certificates').select('id, number, student_name, type, title, description, issued_on, revoked');
      final term = debounced.value.replaceAll(RegExp(r'[,()%*]'), ' ').trim();
      if (term.isNotEmpty) b = b.or('number.ilike.%$term%,student_name.ilike.%$term%,title.ilike.%$term%');
      return await b.order('created_at', ascending: false).limit(100);
    }, keys: [debounced.value]);

    Future<void> setRevoked(Map<String, dynamic> r, bool revoked) async {
      if (revoked && !await confirm(context, 'Withdraw certificate ${r['number']}? Scanning its QR will then show it as withdrawn.', title: 'Withdraw certificate', confirmLabel: 'Withdraw', destructive: true)) return;
      try {
        await supabase.from('certificates').update({'revoked': revoked}).eq('id', r['id'] as Object);
        toast.success(revoked ? 'Certificate withdrawn' : 'Certificate restored', '${r['number']} · ${r['student_name']}');
        await data.refresh();
      } catch (e) {
        toast.error('Could not update', errorMessage(e));
      }
    }

    if (data.error != null && data.data == null) {
      return Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: isMissingSchema(data.error) ? SetupNeededState(migration: engagementMigration, feature: 'Certificates', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch),
      );
    }
    final rows = data.data;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
          sliver: SliverToBoxAdapter(child: AppInput(controller: search, placeholder: 'Search number, name or title', left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground))),
        ),
        if (rows == null)
          const SliverPadding(padding: EdgeInsets.all(Spacing.lg), sliver: SliverToBoxAdapter(child: SkeletonList(count: 4)))
        else if (rows.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: EmptyState(title: q.isEmpty ? 'No certificates issued yet' : 'No certificates match', description: q.isEmpty ? 'Select students on the Certificates tab to issue some.' : null, icon: Icon(LucideIcons.award, size: 26, color: c.mutedForeground)),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, 0, Spacing.lg, Spacing.lg),
            sliver: SliverList.builder(
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final r = rows[i];
                final revoked = r['revoked'] == true;
                return Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: AppCard(
                    padding: const EdgeInsets.all(Spacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        AppText('${r['student_name']}', variant: TextVariant.subheading, maxLines: 1, overflow: TextOverflow.ellipsis),
                        AppText('${r['title']}', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                        Wrap(
                          spacing: Spacing.sm,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            AppBadge(label: '${r['number']}', tone: BadgeTone.neutral),
                            AppBadge(label: certificateTypeLabel('${r['type']}'), tone: BadgeTone.warning),
                            if (revoked) const AppBadge(label: 'Withdrawn', tone: BadgeTone.destructive),
                            AppText(formatDisplayDateIST('${r['issued_on']}', 'd MMM y'), variant: TextVariant.small, tone: TextTone.muted),
                          ],
                        ),
                        Wrap(
                          spacing: Spacing.sm,
                          children: [
                            AppButton(
                              title: 'PDF',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.outline,
                              onPressed: () => openPdfViewer(
                                context,
                                title: 'Certificate ${r['number']}',
                                subtitle: '${r['student_name']}',
                                fileName: pdfFileName('Certificate ${r['number']}'),
                                load: () => certificatesPdfBytes([_certData(r)]),
                              ),
                            ),
                            AppButton(title: revoked ? 'Restore' : 'Withdraw', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => setRevoked(r, !revoked)),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
