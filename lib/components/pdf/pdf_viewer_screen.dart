import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/api.dart';
import '../../lib/device_profile.dart';
import '../../lib/downloads.dart';
import '../../lib/haptics.dart';
import '../../lib/monitoring.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Extra action on the viewer's bottom bar (e.g. "Email", "WhatsApp").
class PdfAction {
  final String label;
  final IconData icon;
  final Future<void> Function(BuildContext context, Uint8List bytes) onTap;
  const PdfAction({required this.label, required this.icon, required this.onTap});
}

/// Full-screen in-app PDF viewer: renders the pages natively (no browser, no external link), with
/// Share (Gmail / WhatsApp / Drive via the system sheet), Print, Save to device and caller actions.
Future<void> openPdfViewer(
  BuildContext context, {
  required String title,
  String? subtitle,
  required String fileName,
  required Future<Uint8List> Function() load,
  List<PdfAction> actions = const [],
  String? shareText,
}) {
  haptics.lightClick();
  return Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => PdfViewerScreen(title: title, subtitle: subtitle, fileName: fileName, load: load, actions: actions, shareText: shareText),
  ));
}

/// `Report Card - Asha (Sep 2026).pdf` → `Report-Card-Asha-Sep-2026.pdf` (safe on every file system).
String pdfFileName(String raw) {
  final base = raw.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '').replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'), '').trim().replaceAll(RegExp(r'\s+'), '-');
  return '${base.isEmpty ? 'document' : base}.pdf';
}

/// Write [bytes] to a cache file named [fileName] (for sharing several PDFs at once).
Future<File> pdfTempFile(Uint8List bytes, String fileName) async {
  final dir = Directory('${(await downloadsDir()).path}${Platform.pathSeparator}pdf');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  final f = File('${dir.path}${Platform.pathSeparator}${pdfFileName(fileName)}');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

class PdfViewerScreen extends HookConsumerWidget {
  final String title;
  final String? subtitle;
  final String fileName;
  final Future<Uint8List> Function() load;
  final List<PdfAction> actions;
  final String? shareText;
  const PdfViewerScreen({super.key, required this.title, this.subtitle, required this.fileName, required this.load, this.actions = const [], this.shareText});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final attempt = useState(0);
    final future = useMemoized(load, [attempt.value]);
    final snap = useFuture(future);
    final busy = useState<String?>(null);
    final bytes = snap.data;
    final name = pdfFileName(fileName);

    Future<void> run(String key, Future<void> Function(Uint8List b) fn) async {
      if (bytes == null || busy.value != null) return;
      busy.value = key;
      try {
        await fn(bytes);
      } catch (e, st) {
        captureException(e, stack: st, context: {'pdf': {'action': key, 'file': name}});
        if (context.mounted) toast.error('Could not $key', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> share() => run('share', (b) async {
          haptics.lightClick();
          await Printing.sharePdf(bytes: b, filename: name, subject: title, body: shareText);
        });
    Future<void> print() => run('print', (b) async {
          haptics.lightClick();
          await Printing.layoutPdf(onLayout: (_) async => b, name: name, format: PdfPageFormat.a4);
        });
    Future<void> save() => run('save', (b) async {
          final f = await pdfTempFile(b, name);
          final dir = await getSaveDirectory();
          if (dir == null) {
            // iOS (Files › On My iPhone › SVR) or a cancelled picker: the cached copy is still kept.
            if (context.mounted) toast.info('Saved in the app', 'Use Share to send or keep a copy elsewhere.');
            return;
          }
          final n = await saveToDevice([f], dir);
          if (!context.mounted) return;
          if (n > 0) {
            haptics.successPattern();
            toast.success('Saved', '$name saved to ${dir.path.split(Platform.pathSeparator).last}.');
          } else {
            toast.error('Could not save', 'Choose another folder and try again.');
          }
        });

    Widget actionButton(String label, IconData icon, VoidCallback? onTap, {bool primary = false}) {
      final active = busy.value == label.toLowerCase();
      return Expanded(
        child: Tap(
          onTap: bytes == null || busy.value != null ? null : onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            decoration: BoxDecoration(
              color: primary ? c.primary : c.muted,
              borderRadius: BorderRadius.circular(Radii.md),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (active)
                  SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: primary ? c.primaryForeground : c.primary))
                else
                  Icon(icon, size: 20, color: primary ? c.primaryForeground : c.foreground),
                AppText(label, variant: TextVariant.small, color: primary ? c.primaryForeground : c.foreground, maxLines: 1),
              ],
            ),
          ),
        ),
      );
    }

    final Widget body;
    if (snap.hasError && bytes == null) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.xl),
          child: ErrorState(title: 'Could not open the PDF', error: snap.error, onRetry: () => attempt.value++),
        ),
      );
    } else if (bytes == null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, spacing: Spacing.md, children: [
          CircularProgressIndicator(color: c.primary),
          const AppText('Preparing PDF…', variant: TextVariant.caption, tone: TextTone.muted),
        ]),
      );
    } else {
      body = PdfPreview(
        build: (_) async => bytes,
        useActions: false,
        canChangeOrientation: false,
        canChangePageFormat: false,
        canDebug: false,
        pdfFileName: name,
        maxPageWidth: 820,
        scrollViewDecoration: BoxDecoration(color: c.background),
        pdfPreviewPageDecoration: BoxDecoration(color: Colors.white, boxShadow: ref.watch(perfProvider.select((p) => p.shadows)) ? Shadows.card : null),
        loadingWidget: Center(child: CircularProgressIndicator(color: c.primary)),
        onError: (_, e) => Center(child: ErrorState(title: 'Could not show the PDF', error: e, onRetry: () => attempt.value++)),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        backgroundColor: c.card,
        surfaceTintColor: Colors.transparent,
        foregroundColor: c.foreground,
        elevation: 0,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground)),
            if (subtitle != null) Text(subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.mutedForeground)),
          ],
        ),
        actions: [
          AppIconButton(label: 'Share PDF', icon: Icon(LucideIcons.share2, size: 20, color: c.foreground), onPressed: bytes == null ? null : share),
        ],
      ),
      body: body,
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.sm, Spacing.md, Spacing.sm),
          decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border))),
          child: Row(
            spacing: Spacing.sm,
            children: [
              for (final a in actions)
                actionButton(a.label, a.icon, () => run(a.label.toLowerCase(), (b) => a.onTap(context, b)), primary: a == actions.first),
              actionButton('Share', LucideIcons.share2, share, primary: actions.isEmpty),
              actionButton('Print', LucideIcons.printer, print),
              actionButton('Save', LucideIcons.download, save),
            ],
          ),
        ),
      ),
    );
  }
}
