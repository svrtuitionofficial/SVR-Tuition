import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/retry.dart';
import '../../../lib/document_scanner.dart';
import '../../../lib/file_validation.dart';
import '../../../lib/upload.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'homework_shared.dart';

/// Upload + submit callback. [onProgress] receives the byte fraction (0..1) from `uploadFile`.
typedef SubmitHomework = Future<void> Function(PickedFile file, void Function(double fraction) onProgress);

/// "Submit Homework" bottom sheet (RN `<Sheet title="Submit Homework">` in HomeworkScreen + HomeworkViewScreen).
/// [onConfirm] uploads + submits; the sheet closes on success and toasts on failure (staying open).
/// While uploading the sheet cannot be closed (RN `onClose={() => !busy && ...}`): back / barrier are blocked
/// by PopScope and the header close button is rendered here so it can be disabled too.
Future<void> showSubmitHomeworkSheet(
  BuildContext context, {
  required String title,
  required String? batchName,
  required SubmitHomework onConfirm,
}) =>
    showAppSheet<void>(
      context,
      enableDrag: false,
      header: const SizedBox.shrink(),
      builder: (_) => _SubmitBody(title: title, batchName: batchName, onConfirm: onConfirm),
    );

class _SubmitBody extends HookConsumerWidget {
  final String title;
  final String? batchName;
  final SubmitHomework onConfirm;
  const _SubmitBody({required this.title, required this.batchName, required this.onConfirm});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final file = useState<PickedFile?>(null);
    final busy = useState(false);
    final progress = useState(0.0);

    Future<void> pick() async {
      final f = await pickAttachment(context, documentExtensions: kHomeworkAccept);
      if (f == null) return;
      final v = validateFile(f, FileEntityType.homeworkSubmission);
      if (!v.valid) {
        toast.error(v.error ?? 'Invalid file');
        return;
      }
      file.value = f;
    }

    Future<void> scan() async {
      if (busy.value) return;
      try {
        final scanned = await scanAnswerScriptPdf();
        if (scanned == null) return;
        final v = validateFile(scanned, FileEntityType.homeworkSubmission);
        if (!v.valid) {
          toast.error(v.error ?? 'Scanned PDF exceeds upload limit');
          return;
        }
        file.value = scanned;
      } catch (_) {
        toast.error('Camera permission is needed to scan answer scripts.');
      }
    }

    Future<void> confirm() async {
      final f = file.value;
      if (f == null || busy.value) return;
      busy.value = true;
      progress.value = 0;
      try {
        await onConfirm(f, (p) {
          if (context.mounted) progress.value = p;
        });
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        final msg = errorMessage(e, 'Failed to submit homework');
        toast.error(RegExp(r'google drive is required', caseSensitive: false).hasMatch(msg) ? 'Google Drive is not configured. Please contact admin.' : msg);
      } finally {
        // The sheet may have been drag-dismissed mid-upload; never touch disposed hook state.
        if (context.mounted) busy.value = false;
      }
    }

    final f = file.value;
    return PopScope(
      canPop: !busy.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sheet header (title / subtitle / close) — rendered here so Close respects `busy`.
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.sm),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const AppText('Submit Homework', variant: TextVariant.heading),
                      AppText('$title • ${batchName ?? ''}', variant: TextVariant.caption, tone: TextTone.muted),
                    ],
                  ),
                ),
                AppIconButton(
                  label: 'Close',
                  size: 40,
                  onPressed: busy.value ? null : () => Navigator.of(context).pop(),
                  icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: f == null ? 'Choose solution file' : 'Change solution file',
            child: GestureDetector(
              onTap: busy.value ? null : pick,
              child: DashedBorderBox(
                color: f != null ? const Color(0xFFF59E0B) : c.inputBorder,
                fill: isDark ? const Color.fromRGBO(255, 255, 255, 0.03) : Palette.slate[50],
                width: 2,
                radius: Radii.xl,
                padding: const EdgeInsets.all(Spacing.lg),
                constraints: const BoxConstraints(minHeight: 120),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 6,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      margin: const EdgeInsets.only(bottom: 2),
                      decoration: BoxDecoration(color: f != null ? const Color.fromRGBO(245, 158, 11, 0.15) : c.surface, shape: BoxShape.circle),
                      child: Icon(LucideIcons.upload, size: 22, color: f != null ? const Color(0xFFD97706) : c.mutedForeground),
                    ),
                    if (f != null) ...[
                      AppText(f.name, fontSize: 13, fontWeight: FontWeight.w700, color: c.foreground, textAlign: TextAlign.center, maxLines: 2),
                      AppText(
                        busy.value ? 'Uploading… ${(progress.value * 100).round()}%' : '${((f.size ?? 0) / (1024 * 1024)).toStringAsFixed(2)} MB • Ready to submit',
                        fontSize: 11,
                        color: c.mutedForeground,
                      ),
                    ] else ...[
                      AppText('Tap to choose solution file', fontSize: 13.5, fontWeight: FontWeight.w700, color: c.foreground),
                      AppText('Allowed: PDF, DOC, DOCX, JPG, JPEG, PNG (max 10MB)', fontSize: 11, color: c.mutedForeground, textAlign: TextAlign.center),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.sm),
            child: AppButton(
              title: 'Scan Answer Script (PDF)',
              variant: ButtonVariant.outline,
              fullWidth: true,
              disabled: busy.value,
              onPressed: scan,
              icon: Icon(LucideIcons.scanLine, size: 16, color: c.foreground),
            ),
          ),
          if (busy.value)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.sm),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress.value > 0 ? progress.value : null,
                  minHeight: 5,
                  color: const Color(0xFFF59E0B),
                  backgroundColor: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : const Color(0xFFF1F5F9),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: 8,
              children: [
                Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, disabled: busy.value, onPressed: () => Navigator.of(context).pop())),
                Expanded(
                  child: AppButton(
                    title: busy.value ? 'Uploading...' : 'Confirm Submit',
                    onPressed: confirm,
                    disabled: f == null,
                    loading: busy.value,
                    color: const Color(0xFFF59E0B),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
