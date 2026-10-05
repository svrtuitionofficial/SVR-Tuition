import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../../../components/pdf/pdf_viewer_screen.dart';
import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/downloads.dart';
import '../../../lib/haptics.dart';
import '../../../lib/monitoring.dart';
import '../../../lib/pool.dart';
import '../../../lib/whatsapp.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../report_cards_screen.dart' show ReportCardSummary, reportCardWhatsAppMessage, reportMonthLabel, rcNum, reportCardsUnavailable;
import 'report_card_models.dart';

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// What the sheets need from the screen: the month, who is acting and the screen's send helpers.
class RcContext {
  final ReportMonth month;
  final bool admin, tracking;
  final String uid;
  final Future<ReportCardSummary> Function(RcStudent s) summaryFor;
  final Future<void> Function(RcStudent s, {bool force}) emailOne;
  final void Function(String targetKey) markWhatsApp;
  final Future<void> Function() reload;
  const RcContext({
    required this.month,
    required this.admin,
    required this.tracking,
    required this.uid,
    required this.summaryFor,
    required this.emailOne,
    required this.markWhatsApp,
    required this.reload,
  });

  String get noteLabel => admin ? 'Note' : "Tutor's note";
  String fileName(RcStudent s) => pdfFileName('Report-Card-${s.name}-${reportMonthLabel(month)}');
}

/// The month's PDF for one student, fetched with the signed-in user's token (no public link involved).
Future<Uint8List> fetchReportPdf(RcStudent s, RcContext ctx) async {
  final f = await downloadToCache(
    DownloadItem(
      url: '/api/report-cards/pdf?studentId=${Uri.encodeQueryComponent(s.id)}&month=${ctx.month.month}&year=${ctx.month.year}',
      name: ctx.fileName(s),
      resolveRedirect: false,
    ),
    force: true,
  );
  final bytes = await f.readAsBytes();
  // A JSON error body saved as .pdf would render as a broken document: fail loudly instead.
  if (bytes.length < 5 || String.fromCharCodes(bytes.take(5)) != '%PDF-') {
    throw ApiError(500, 'The server did not return a PDF. Try again in a minute.');
  }
  return bytes;
}

/// In-app viewer for one student's report card, with Email (server, to the family) next to Share/Print/Save.
Future<void> openReportPdf(BuildContext context, {required RcStudent student, required RcContext ctx}) => openPdfViewer(
      context,
      title: student.name,
      subtitle: '${reportMonthLabel(ctx.month)} report card',
      fileName: ctx.fileName(student),
      load: () => fetchReportPdf(student, ctx),
      shareText: 'Monthly report card of ${student.name} for ${reportMonthLabel(ctx.month)} - SVR Tuition',
      actions: [
        PdfAction(
          label: 'Email',
          icon: LucideIcons.mail,
          onTap: (context, _) async {
            final ok = await confirmEmail(context, student: student, monthLabel: reportMonthLabel(ctx.month));
            if (ok == true) await ctx.emailOne(student, force: true);
          },
        ),
      ],
    );

/// "Email the report card to the family?" — explicit, because it sends real mail.
Future<bool?> confirmEmail(BuildContext context, {required RcStudent student, required String monthLabel}) => showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Email report card'),
        content: Text('Send the $monthLabel report card PDF of ${student.name} to the student and linked parents by email?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Send email')),
        ],
      ),
    );

class EmailChoice {
  final bool resend;
  const EmailChoice(this.resend);
}

/// Confirm a bulk email. With [allowResend], the admin may also re-send to students already emailed.
Future<EmailChoice?> showEmailConfirm(BuildContext context, {required int count, required int alreadyEmailed, required String monthLabel, required bool allowResend}) {
  return showDialog<EmailChoice>(
    context: context,
    builder: (ctx) => _EmailConfirmDialog(count: count, alreadyEmailed: alreadyEmailed, monthLabel: monthLabel, allowResend: allowResend),
  );
}

class _EmailConfirmDialog extends HookWidget {
  final int count, alreadyEmailed;
  final String monthLabel;
  final bool allowResend;
  const _EmailConfirmDialog({required this.count, required this.alreadyEmailed, required this.monthLabel, required this.allowResend});

  @override
  Widget build(BuildContext context) {
    final resend = useState(false);
    final fresh = count - alreadyEmailed;
    final sending = resend.value ? count : fresh;
    return AlertDialog(
      title: const Text('Email report cards'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text('The $monthLabel report card PDF goes to each student and their linked parents.'),
          if (alreadyEmailed > 0)
            Text(
              resend.value ? 'All $count will be emailed, including $alreadyEmailed already emailed this month.' : '$alreadyEmailed already emailed this month will be skipped — $fresh will be sent.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (allowResend && alreadyEmailed > 0)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: resend.value,
              onChanged: (v) => resend.value = v ?? false,
              title: const Text('Send again to those already emailed'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: sending <= 0 ? null : () => Navigator.of(context).pop(EmailChoice(resend.value)),
          child: Text(sending <= 0 ? 'Nothing to send' : 'Send $sending'),
        ),
      ],
    );
  }
}

/// Best effort, like the web: the roster flags this number as messaged next time. A missing table/RLS policy
/// only means the flag stays on this device for now.
Future<void> recordWhatsAppSend(String studentId, ReportMonth m, String phone, String uid) async {
  try {
    await supabase.from('report_card_sends').insert({'student_id': studentId, 'month': m.month, 'year': m.year, 'channel': 'whatsapp', 'status': 'sent', 'recipient': phone, 'sent_by': uid});
  } catch (e, st) {
    captureException(e, stack: st, context: {'report_cards': {'op': 'record-whatsapp'}});
  }
}

/// Hand one target to WhatsApp with the month's summary; records the send. Returns false if WhatsApp didn't open.
Future<bool> sendReportWhatsApp(RcTarget t, RcStudent s, RcContext ctx, {String note = ''}) async {
  final summary = await ctx.summaryFor(s);
  final ok = await openWhatsApp(t.phone, reportCardWhatsAppMessage(relation: t.relation, contactName: t.contactName, s: summary, note: note, noteLabel: ctx.noteLabel));
  if (ok) {
    ctx.markWhatsApp(t.key);
    if (ctx.tracking) unawaited(recordWhatsAppSend(t.studentId, ctx.month, t.phone, ctx.uid));
  }
  return ok;
}

/// One student's report card: headline numbers, send status, and every action (view, email, WhatsApp).
class StudentReportSheet extends HookConsumerWidget {
  final RcStudent student;
  final List<RcTarget> targets;
  final RcStatus status;
  final RcContext ctx;
  final bool busy;
  const StudentReportSheet({super.key, required this.student, required this.targets, required this.status, required this.ctx, required this.busy});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final attempt = useState(0);
    final future = useMemoized(() => ctx.summaryFor(student), [attempt.value]);
    final snap = useFuture(future);
    final note = useState('');
    final sending = useState<String?>(null);
    final sentHere = useState<Set<String>>(const {});
    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final rose = isDark ? Palette.rose[400]! : Palette.rose[600]!;
    final s = snap.data;

    Widget figure(String label, String value, {Color? color}) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(value, variant: TextVariant.heading, color: color, style: _tabular, maxLines: 1)),
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
            ],
          ),
        );

    Future<void> whatsapp(RcTarget t) async {
      if (sending.value != null) return;
      sending.value = t.key;
      try {
        final ok = await sendReportWhatsApp(t, student, ctx, note: note.value);
        if (!context.mounted) return;
        if (ok) {
          haptics.successPattern();
          sentHere.value = {...sentHere.value, t.key};
        } else {
          haptics.errorPattern();
          toast.error('Could not open WhatsApp', 'Check the number ${t.phone}.');
        }
      } catch (e) {
        if (context.mounted) toast.error('Could not prepare the message', errorMessage(e));
      } finally {
        if (context.mounted) sending.value = null;
      }
    }

    final when = status.emailedAt == null ? '' : ' on ${DateFormat('d MMM, h:mm a').format(status.emailedAt!)}';
    final late = s?.lateCount ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (s == null && snap.hasError)
          ErrorState(error: reportCardsUnavailable(snap.error) ? 'Report cards are not available yet.' : snap.error, onRetry: () => attempt.value++)
        else if (s == null)
          const SkeletonCard(lines: 3)
        else ...[
          // Rows, not a fixed-aspect grid: figures grow with text scale instead of overflowing.
          Row(spacing: Spacing.sm, children: [
            Expanded(child: figure(late > 0 ? 'Attendance · $late late' : 'Attendance', s.attendancePercent == null ? '—' : '${rcNum(s.attendancePercent!)}%')),
            Expanded(child: figure('Average', s.averagePercent == null ? '—' : '${rcNum(s.averagePercent!)}%')),
          ]),
          Row(spacing: Spacing.sm, children: [
            Expanded(child: figure('Grade', s.grade)),
            Expanded(child: figure('Fee', s.feeStatus, color: s.feeStatus == 'Paid' ? green : (s.feeStatus == 'Due' ? rose : null))),
          ]),
          if (s.summary.trim().isNotEmpty) AppText(s.summary.trim(), variant: TextVariant.body, tone: TextTone.muted),
        ],
        // Email status
        AppCard(
          padding: const EdgeInsets.all(Spacing.md),
          child: Row(spacing: Spacing.md, children: [
            Icon(status.emailed ? LucideIcons.mailCheck : (status.emailProblem != null ? LucideIcons.mailX : LucideIcons.mail), size: 22, color: status.emailed ? green : (status.emailProblem != null ? rose : c.mutedForeground)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
                AppText(status.emailed ? 'Emailed$when' : (status.emailProblem != null ? 'Email not delivered' : 'Not emailed yet'), variant: TextVariant.label),
                if (status.emailed && status.emailedTo != null) AppText(status.emailedTo!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
                if (!status.emailed && status.emailProblem != null) AppText(status.emailProblem!, variant: TextVariant.small, color: rose, maxLines: 3),
              ]),
            ),
          ]),
        ),
        Row(spacing: Spacing.sm, children: [
          Expanded(
            child: AppButton(
              title: 'View PDF',
              icon: const Icon(LucideIcons.fileText, size: 18),
              onPressed: () => openReportPdf(context, student: student, ctx: ctx),
            ),
          ),
          Expanded(
            child: AppButton(
              title: status.emailed ? 'Email again' : 'Email family',
              variant: ButtonVariant.outline,
              icon: const Icon(LucideIcons.mail, size: 18),
              disabled: busy,
              onPressed: () async {
                final ok = await confirmEmail(context, student: student, monthLabel: reportMonthLabel(ctx.month));
                if (ok != true || !context.mounted) return;
                Navigator.of(context).pop();
                await ctx.emailOne(student, force: status.emailed);
              },
            ),
          ),
        ]),
        const AppDivider(),
        AppText('WhatsApp', variant: TextVariant.subheading),
        AppInput(
          label: 'Your note (optional)',
          placeholder: 'One line for the family, e.g. Great progress in algebra!',
          value: note.value,
          onChanged: (v) => note.value = v,
          maxLength: 140,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.sentences,
          hint: 'Added to the WhatsApp message only. The message carries a secure PDF link.',
        ),
        if (targets.isEmpty)
          const AppText('No parent or student phone number on file for WhatsApp. Add one in the student profile.', variant: TextVariant.caption, tone: TextTone.muted)
        else
          for (final t in targets)
            Builder(builder: (_) {
              final sent = t.sent || sentHere.value.contains(t.key);
              return ListRow(
                title: '${t.contactName} · ${t.relation}',
                subtitle: t.valid ? t.phone : '${t.phone} · invalid number',
                badge: sent ? AppBadge(label: 'Sent', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: green)) : null,
                right: sending.value == t.key
                    ? const SizedBox(width: kTouchTarget, height: kTouchTarget, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
                    : AppIconButton(
                        label: '${sent ? 'Send again' : 'Send'} to ${t.contactName} on WhatsApp',
                        icon: Icon(sent ? LucideIcons.rotateCcw : LucideIcons.send, size: 18, color: t.valid ? green : c.mutedForeground),
                        onPressed: t.valid && sending.value == null && s != null ? () => whatsapp(t) : null,
                      ),
                chevron: false,
              );
            }),
        if (!ctx.tracking) const AppText('Sends are not saved until the next server update.', variant: TextVariant.small, tone: TextTone.muted),
      ],
    );
  }
}

/// Guided WhatsApp run over many students: one tap opens the next family's chat with the prefilled message.
/// (WhatsApp has no bulk-send for personal numbers, so this is the fastest honest flow.)
Future<void> openWhatsAppQueue(
  BuildContext context, {
  required List<RcStudent> students,
  required Map<String, List<RcTarget>> targets,
  required Map<String, RcStatus> statuses,
  required RcContext ctx,
}) {
  haptics.lightClick();
  final byId = {for (final s in students) s.id: s};
  final queue = [
    for (final s in students)
      for (final t in targets[s.id] ?? const <RcTarget>[])
        if (t.valid) t,
  ];
  return showAppSheet<void>(
    context,
    title: 'WhatsApp report cards',
    subtitle: '${queue.length} contact${queue.length == 1 ? '' : 's'} · ${students.length} student${students.length == 1 ? '' : 's'} · ${reportMonthLabel(ctx.month)}',
    builder: (_) => _WhatsAppQueue(queue: queue, students: byId, ctx: ctx, missing: students.where((s) => (targets[s.id] ?? const []).where((t) => t.valid).isEmpty).length),
  );
}

class _WhatsAppQueue extends HookConsumerWidget {
  final List<RcTarget> queue;
  final Map<String, RcStudent> students;
  final RcContext ctx;
  final int missing;
  const _WhatsAppQueue({required this.queue, required this.students, required this.ctx, required this.missing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final note = useState('');
    final done = useState<Set<String>>({for (final t in queue) if (t.sent) t.key});
    final busy = useState<String?>(null);
    final next = queue.where((t) => !done.value.contains(t.key)).firstOrNull;

    Future<void> send(RcTarget t) async {
      if (busy.value != null) return;
      final s = students[t.studentId];
      if (s == null) return;
      busy.value = t.key;
      try {
        final ok = await sendReportWhatsApp(t, s, ctx, note: note.value);
        if (!context.mounted) return;
        if (ok) {
          done.value = {...done.value, t.key};
        } else {
          toast.error('Could not open WhatsApp', 'Check the number ${t.phone}.');
        }
      } catch (e) {
        if (context.mounted) toast.error('Could not prepare ${s.name}', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    final sent = done.value.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(Radii.sm),
          child: LinearProgressIndicator(value: queue.isEmpty ? 1 : sent / queue.length, minHeight: 8, color: green, backgroundColor: c.muted),
        ),
        AppText('$sent of ${queue.length} sent${missing > 0 ? ' · $missing student${missing == 1 ? '' : 's'} without a valid number' : ''}', variant: TextVariant.caption, tone: TextTone.muted, style: _tabular),
        AppInput(
          label: 'Note for every message (optional)',
          placeholder: 'e.g. PTM on Saturday 10 AM',
          value: note.value,
          onChanged: (v) => note.value = v,
          maxLength: 140,
          textCapitalization: TextCapitalization.sentences,
        ),
        AppButton(
          title: next == null ? 'All sent' : 'Send next: ${next.contactName} (${students[next.studentId]?.name ?? ''})',
          variant: ButtonVariant.success,
          icon: const Icon(LucideIcons.send, size: 18),
          fullWidth: true,
          loading: busy.value != null,
          disabled: next == null,
          onPressed: next == null ? null : () => send(next),
        ),
        const AppText('Each tap opens WhatsApp with the message ready — press send there, then come back for the next one.', variant: TextVariant.small, tone: TextTone.muted),
        for (final t in queue)
          ListRow(
            title: students[t.studentId]?.name ?? 'Student',
            subtitle: '${t.contactName} · ${t.relation} · ${t.phone}',
            badge: done.value.contains(t.key) ? AppBadge(label: 'Sent', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: green)) : null,
            right: busy.value == t.key
                ? const SizedBox(width: kTouchTarget, height: kTouchTarget, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
                : AppIconButton(
                    label: 'Send to ${t.contactName}',
                    icon: Icon(done.value.contains(t.key) ? LucideIcons.rotateCcw : LucideIcons.send, size: 18, color: green),
                    onPressed: busy.value == null ? () => send(t) : null,
                  ),
            chevron: false,
          ),
      ],
    );
  }
}

/// Download the selected students' PDFs (3 at a time) and hand them to the share sheet in one go
/// (Gmail / Drive / WhatsApp), or save them to a folder.
Future<void> shareReportPdfs(BuildContext context, WidgetRef ref, {required List<RcStudent> students, required RcContext ctx}) async {
  if (students.isEmpty) return;
  final toast = ref.read(toastProvider);
  final progress = ValueNotifier<int>(0);
  final abort = AbortController();
  var cancelled = false;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dctx) => AlertDialog(
      title: const Text('Preparing PDFs'),
      content: ValueListenableBuilder<int>(
        valueListenable: progress,
        builder: (_, n, _) => Column(mainAxisSize: MainAxisSize.min, spacing: 12, children: [
          LinearProgressIndicator(value: n / students.length),
          Text('$n of ${students.length} ready'),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () {
            cancelled = true;
            abort.abort();
            Navigator.of(dctx).pop();
          },
          child: const Text('Cancel'),
        ),
      ],
    ),
  ));

  final results = await runPool<RcStudent, File>(students, 3, (s, _) async {
    final bytes = await fetchReportPdf(s, ctx);
    final f = await pdfTempFile(bytes, ctx.fileName(s));
    progress.value++;
    return f;
  }, abort);
  if (!cancelled && context.mounted) Navigator.of(context, rootNavigator: true).pop();
  progress.dispose();
  if (cancelled || !context.mounted) return;

  final files = [for (final r in results) if (r is Fulfilled<File>) r.value];
  final failed = students.length - files.length;
  for (final r in results) {
    if (r is Rejected<File>) captureException(r.reason, stack: r.stack, context: {'report_cards': {'op': 'bulk-pdf'}});
  }
  if (files.isEmpty) {
    toast.error('Could not prepare the PDFs', 'Check the connection and try again.');
    return;
  }
  if (failed > 0) toast.info('$failed PDF${failed == 1 ? '' : 's'} could not be prepared', 'Sharing the other ${files.length}.');

  final choice = await showModalBottomSheet<String>(
    context: context,
    builder: (sctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(LucideIcons.share2),
          title: Text('Share ${files.length} PDF${files.length == 1 ? '' : 's'}'),
          subtitle: const Text('Gmail, WhatsApp, Drive…'),
          onTap: () => Navigator.of(sctx).pop('share'),
        ),
        ListTile(
          leading: const Icon(LucideIcons.folderDown),
          title: const Text('Save to a folder'),
          onTap: () => Navigator.of(sctx).pop('save'),
        ),
      ]),
    ),
  );
  if (choice == 'share') {
    await SharePlus.instance.share(ShareParams(
      files: [for (final f in files) XFile(f.path, mimeType: 'application/pdf')],
      subject: 'Report cards - ${reportMonthLabel(ctx.month)}',
      text: 'SVR Tuition report cards for ${reportMonthLabel(ctx.month)}',
    ));
  } else if (choice == 'save') {
    final dir = await getSaveDirectory();
    final n = await saveToDevice(files, dir);
    if (n > 0) {
      toast.success('Saved $n PDF${n == 1 ? '' : 's'}', dir?.path.split(Platform.pathSeparator).last ?? '');
    } else {
      toast.info('Not saved', dir == null ? 'No folder chosen. Use Share to keep a copy.' : 'Choose another folder and try again.');
    }
  }
}
