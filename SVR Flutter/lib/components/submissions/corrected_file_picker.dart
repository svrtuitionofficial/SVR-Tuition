import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../ui/features/submissions/view_models/submission_correction_view_model.dart';

/// Shared tutor/admin picker for attaching a corrected PDF, text note, image,
/// or any non-executable file to a homework or test submission.
class CorrectedFilePicker extends ConsumerWidget {
  final SubmissionCorrectionViewModel viewModel;
  final String submissionId;
  final String studentId;
  final String? savedUrl;
  final String? viewEndpoint;
  final VoidCallback? onOpenSaved;

  const CorrectedFilePicker({
    super.key,
    required this.viewModel,
    required this.submissionId,
    required this.studentId,
    this.savedUrl,
    this.viewEndpoint,
    this.onOpenSaved,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);

    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final attachment = viewModel.attachmentFor(submissionId);
        final uploading = viewModel.isUploading(submissionId);
        final hasSavedFile = savedUrl != null && savedUrl!.isNotEmpty && attachment.url == savedUrl;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.xs,
          children: [
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AppButton(
                  title: uploading
                      ? 'Uploading...'
                      : attachment.hasFile
                          ? 'Replace Corrected File'
                          : 'Attach Corrected File (PDF / Any)',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  loading: uploading,
                  onPressed: () async {
                    final res = await viewModel.pickAndUploadCorrectedFile(
                      context,
                      submissionId: submissionId,
                      studentId: studentId,
                    );
                    if (res.ok) {
                      toast.success('Corrected file uploaded. Tap Save to send.');
                    } else if (res.error != null) {
                      toast.error(res.error!);
                    }
                  },
                  icon: Icon(LucideIcons.paperclip, size: 14, color: c.foreground),
                ),
                if (hasSavedFile && onOpenSaved != null)
                  AppButton(
                    title: 'View Corrected',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.ghost,
                    onPressed: onOpenSaved,
                    icon: Icon(LucideIcons.eye, size: 14, color: c.primary),
                  ),
              ],
            ),
            if (attachment.hasFile)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(16, 185, 129, 0.14) : const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(
                    color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0),
                  ),
                ),
                child: Row(
                  spacing: Spacing.xs,
                  children: [
                    const Icon(LucideIcons.fileCheck, size: 14, color: Color(0xFF059669)),
                    Expanded(
                      child: AppText(
                        attachment.name ?? 'Corrected file',
                        variant: TextVariant.small,
                        fontWeight: FontWeight.w700,
                        maxLines: 1,
                      ),
                    ),
                    Semantics(
                      button: true,
                      label: 'Remove corrected file',
                      child: Tap(
                        onTap: () => viewModel.removeAttachment(submissionId),
                        child: Icon(LucideIcons.trash2, size: 14, color: Palette.rose[600]),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
