import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../auth/auth_provider.dart';
import '../../components/files/save_offline_button.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/my_batches.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/files.dart';
import '../../lib/images.dart';
import '../../lib/offline_files.dart';
import '../../lib/offline_queue.dart';
import '../../lib/upload.dart';
import '../../models/models.dart' hide FileEntityType;
import '../../lib/device_profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../shared/doubts_screen.dart' show AskDoubtButton;
import 'homework/homework_item.dart';
import 'homework/homework_shared.dart';
import 'homework/submit_homework_sheet.dart';

class _ViewError implements Exception {
  final String message;
  const _ViewError(this.message);
  @override
  String toString() => message;
}

class _HomeworkViewData {
  final Homework homework;
  final BatchLite? batch;
  final Submission? submission;
  final String? materialUrl;
  const _HomeworkViewData({required this.homework, this.batch, this.submission, this.materialUrl});

  Map<String, dynamic> toJson() => {'homework': homework.toJson(), 'batch': batch?.toJson(), 'submission': submission?.toJson(), 'materialUrl': materialUrl};
  factory _HomeworkViewData.fromJson(Map<String, dynamic> j) => _HomeworkViewData(
        homework: Homework.fromJson(Map<String, dynamic>.from(j['homework'] as Map)),
        batch: j['batch'] is Map ? BatchLite.fromJson(Map<String, dynamic>.from(j['batch'] as Map)) : null,
        submission: j['submission'] is Map ? Submission.fromJson(Map<String, dynamic>.from(j['submission'] as Map)) : null,
        materialUrl: j['materialUrl'] as String?,
      );
}

final _imageExt = RegExp(r'\.(png|jpe?g|webp|gif|svg)$', caseSensitive: false);
final _fmtSubmittedAt = DateFormat('MMM d, y, hh:mm a');

bool _isImageFile(String? url) {
  if (url == null || url.isEmpty) return false;
  final clean = url.split('?')[0].toLowerCase();
  return _imageExt.hasMatch(clean);
}

Future<_HomeworkViewData> _loadHomeworkView(String id, String uid) async {
  // The student's own submission only needs the ids, so it starts with the homework read instead of after the
  // access check; it is only used once that check passes.
  final submissionF = supabase
      .from('homework_submissions')
      .select('id, file_url, submitted_at, grade, feedback')
      .eq('student_id', uid)
      .eq('homework_id', id)
      .order('submitted_at', ascending: false)
      .maybeSingle()
      .then<Map<String, dynamic>?>((r) => r, onError: (_) => null);
  Map<String, dynamic> hw;
  try {
    hw = await supabase.from('homework').select('id, title, description, batch_id, student_id, due_date, file_url, homework_type').eq('id', id).single();
  } catch (e) {
    if (isNetworkError(e)) rethrow;
    throw const _ViewError('Assignment not found.');
  }
  final homework = Homework.fromJson(hw);
  if (homework.studentId != null && homework.studentId != uid) {
    throw const _ViewError('You are not authorized to view this assignment.');
  }
  if (homework.studentId == null) {
    // Same active-enrollment rows the Homework list just loaded (shared + memoised), not a fresh query.
    List<Map<String, dynamic>> enr;
    try {
      enr = await studentEnrollmentRows(uid);
    } catch (e) {
      if (isNetworkError(e)) rethrow;
      enr = const [];
    }
    if (!enr.any((e) => e['batch_id'] == homework.batchId)) throw const _ViewError('You are not authorized to view this assignment.');
  }

  // The material link resolves alongside the batch read instead of after it.
  final materialF = homework.fileUrl != null && homework.fileUrl!.isNotEmpty
      ? resolveFileUrl('/api/student/homework/$id/material').then<String?>((u) => u, onError: (_) => null)
      : Future<String?>.value(null);
  final results = await Future.wait<Map<String, dynamic>?>([
    supabase.from('batches').select('id, name, subject').eq('id', homework.batchId).maybeSingle().then((r) => r, onError: (_) => null),
    submissionF,
  ]);

  final materialUrl = await materialF;

  return _HomeworkViewData(
    homework: homework,
    batch: results[0] != null ? BatchLite.fromJson(results[0]!) : null,
    submission: results[1] != null ? Submission.fromJson({...results[1]!, 'homework_id': id}) : null,
    materialUrl: materialUrl,
  );
}

class StudentHomeworkViewScreen extends HookConsumerWidget {
  final String id;
  const StudentHomeworkViewScreen({super.key, required this.id});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final insets = MediaQuery.paddingOf(context);
    final topPad = math.max(insets.top, 12.0);

    // Cached: an assignment opened once reads offline (instructions, due date, submission status).
    final data = useAsyncData<_HomeworkViewData>(
      () => _loadHomeworkView(id, uid),
      cacheKey: 'student-homework-view:$uid:$id',
      keys: [id, uid],
      encode: (v) => v.toJson(),
      decode: (j) => _HomeworkViewData.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    final materialRoute = '/api/student/homework/$id/material';

    Future<void> openMaterial() async {
      try {
        await openFile(materialRoute);
      } catch (e) {
        toast.error(errorMessage(e, 'Unable to open file'));
      }
    }

    Future<void> openSubmission(String subId) async {
      try {
        await openFile('/api/student/homework/submissions/$subId/view');
      } catch (e) {
        toast.error(errorMessage(e, 'Unable to open submission'));
      }
    }

    void openSubmitSheet() {
      final d = data.data;
      showSubmitHomeworkSheet(
        context,
        title: d?.homework.title ?? '',
        batchName: d?.batch?.name,
        onConfirm: (file, onProgress) async {
          // A dropped connection mid-upload is tried once more before the student has to.
          final up = await withRetry(() => uploadFile(file, UploadEntityType.homeworkSubmission, subPath: uid, options: UploadFileOptions(onProgress: (f, _, _) => onProgress(f))), retries: 1);
          final res = await sendOrQueue<dynamic>(
            '/api/student/homework/submit',
            {'homeworkId': id, 'fileUrl': up.url},
            QueueMeta(kind: 'homework-submit', clientId: id, label: 'Homework: ${d?.homework.title ?? 'Assignment'} submission'),
          );
          if (res.queued) {
            toast.info('You are offline. Submission queued for sync.');
          } else {
            toast.success('Homework submitted successfully!');
          }
          // RN closes the sheet first, then awaits refetch; refetch reports errors via its own state.
          unawaited(data.refetch());
        },
      );
    }

    Widget backBtn() => Semantics(
          button: true,
          label: 'Back to Homework',
          child: Tap(
            // Deep links land here with no history: fall back to the Homework tab (RN navigation.goBack()).
            onTap: () => context.canPop() ? context.pop() : context.go('/student/homework'),
            child: SizedBox(width: 36, height: 36, child: Center(child: Icon(LucideIcons.arrowLeft, size: 18, color: c.foreground))),
          ),
        );

    Widget plainHeader(String title) => Container(
          padding: EdgeInsets.only(top: topPad, left: 12, right: 12, bottom: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.cardBorder, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
          child: Row(
            spacing: 8,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              backBtn(),
              Expanded(child: AppText(title, fontSize: 15.5, fontWeight: FontWeight.w800, color: c.foreground, textAlign: TextAlign.center, style: const TextStyle(letterSpacing: -0.2))),
              const SizedBox(width: 36),
            ],
          ),
        );

    if (data.loading && data.data == null) {
      return Scaffold(
        backgroundColor: c.background,
        body: AppScreen(
          scroll: false,
          padded: false,
          child: Column(
            children: [
              plainHeader('Loading...'),
              const LoadingState(label: 'Loading assignment material...'),
            ],
          ),
        ),
      );
    }

    final d = data.data;
    if (data.error != null || d == null) {
      return Scaffold(
        backgroundColor: c.background,
        body: AppScreen(
          scroll: false,
          padded: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              plainHeader('Assignment'),
              Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(title: 'Unable to open assignment', error: data.error, onRetry: data.refetch)),
            ],
          ),
        ),
      );
    }

    final homework = d.homework;
    final batch = d.batch;
    final submission = d.submission;
    final materialUrl = d.materialUrl;
    final write = homework.homeworkType == HomeworkType.write;
    final due = getDueStatus(homework.dueDate);
    final subTheme = getSubjectTheme(batch?.subject, isDark);
    final isImage = _isImageFile(materialUrl ?? homework.fileUrl);
    final hasFile = homework.fileUrl != null && homework.fileUrl!.isNotEmpty;

    final actionBg = isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!;
    final actionBorder = isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!;

    Widget topActionBtn({required VoidCallback onTap, required IconData icon, required double size, required String label}) => Semantics(
          button: true,
          label: label,
          child: Tap(
            onTap: onTap,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: actionBg, shape: BoxShape.circle, border: Border.all(color: actionBorder)),
              child: Icon(icon, size: size, color: c.foreground),
            ),
          ),
        );

    void openLightbox() {
      showAppSheet<void>(
        context,
        title: homework.title,
        subtitle: 'Assignment Image Material',
        maxHeightFraction: 0.9,
        builder: (_) => materialUrl != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(Radii.lg),
                child: SizedBox(
                  width: double.infinity,
                  height: 420,
                  // Pinch-to-zoom on the full-screen image (same 420px frame as RN).
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    // Decode at most at screen width × dpr; a 12 MP photo would otherwise take ~50 MB of a 2 GB phone's heap.
                    child: CachedNetworkImage(imageUrl: materialUrl, cacheKey: 'hw-material-$id', fadeInDuration: imageFade(), fit: BoxFit.contain, memCacheWidth: cacheWidthFor(context, MediaQuery.sizeOf(context).width)),
                  ),
                ),
              )
            : const SizedBox.shrink(),
      );
    }

    // Shown when there is no inline preview, and by the document viewer when the page fails to load.
    Widget documentReady() => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          spacing: 6,
          children: [
            Icon(LucideIcons.fileText, size: 28, color: Palette.indigo[500]),
            AppText('Document Ready', fontSize: 14.5, fontWeight: FontWeight.w800, color: c.foreground),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: AppText(
                "Tap below to open or download the assignment file in your device's viewer.",
                fontSize: 11.5,
                color: c.mutedForeground,
                textAlign: TextAlign.center,
                style: const TextStyle(height: 16 / 11.5),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: AppButton(
                title: 'Open Document in Fullscreen',
                variant: ButtonVariant.outline,
                onPressed: openMaterial,
                icon: Icon(LucideIcons.maximize2, size: 14, color: c.foreground),
              ),
            ),
          ],
        ),
        );

    return Scaffold(
      backgroundColor: c.background,
      body: AppScreen(
        scroll: false,
        padded: false,
        child: Column(
          children: [
            // 1. Immersive top navigation bar
            Container(
              padding: EdgeInsets.only(top: topPad, left: 12, right: 12, bottom: 10),
              decoration: BoxDecoration(color: c.card, border: Border(bottom: BorderSide(color: c.cardBorder, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
              child: Row(
                spacing: 8,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  backBtn(),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        AppText(homework.title, fontSize: 15.5, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 1, textAlign: TextAlign.center, style: const TextStyle(letterSpacing: -0.2)),
                        AppText('${batch?.name ?? 'Tuition Batch'}${batch?.subject != null && batch!.subject!.isNotEmpty ? ' • ${batch.subject}' : ''}', fontSize: 11, fontWeight: FontWeight.w500, color: c.mutedForeground, maxLines: 1, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                  Row(
                    spacing: 6,
                    children: [
                      if (hasFile) topActionBtn(onTap: openMaterial, icon: LucideIcons.download, size: 15, label: 'Download material'),
                      if (hasFile)
                        SaveOfflineButton(
                          item: OfflineItem(url: materialRoute, name: offlineFileName(url: homework.fileUrl!, title: homework.title), title: homework.title, kind: OfflineKind.homework),
                          size: 34,
                          iconSize: 15,
                          color: actionBg,
                        ),
                      topActionBtn(onTap: data.refetch, icon: LucideIcons.refreshCw, size: 14, label: 'Refresh'),
                    ],
                  ),
                ],
              ),
            ),

            // 2. Scrollable body
            Expanded(
              child: RefreshIndicator(
                onRefresh: data.refresh,
                color: c.primary,
                backgroundColor: c.card,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(Spacing.md).copyWith(bottom: 60),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.md,
                    children: [
                      // Assignment details card
                      Reveal(
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.cardBorder), boxShadow: shadows ? Shadows.card : null),
                          child: Stack(
                            children: [
                              AmbientOrb(top: -20, right: -20, size: 80, color: write ? const Color(0xFFF59E0B) : const Color(0xFF6366F1), opacity: isDark ? 0.12 : 0.06),
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 10,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        if (batch?.subject != null && batch!.subject!.isNotEmpty)
                                          SubjectTag(subject: batch.subject!, theme: subTheme, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3)),
                                        TypePill(
                                          write: write,
                                          isDark: isDark,
                                          label: write ? 'WRITTEN TASK' : 'SELF-STUDY',
                                          iconSize: 11,
                                          fontSize: 10,
                                          padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
                                        ),
                                        if (homework.dueDate != null && homework.dueDate!.isNotEmpty)
                                          DueBadge(
                                            icon: LucideIcons.clock,
                                            label: 'Due: ${fmtHomeworkDate(homework.dueDate!)}',
                                            colors: dueBadgeColors(due, isDark, c.mutedForeground),
                                            padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 3),
                                            gap: 4.5,
                                          ),
                                      ],
                                    ),
                                    AppText(homework.title, fontSize: 19, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.4, height: 24 / 19)),
                                    if (homework.description != null && homework.description!.isNotEmpty)
                                      Container(
                                        width: double.infinity,
                                        margin: const EdgeInsets.only(top: 2),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: isDark ? const Color.fromRGBO(255, 255, 255, 0.03) : Palette.slate[50],
                                          borderRadius: BorderRadius.circular(Radii.lg),
                                          border: Border.all(color: c.cardBorder),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          spacing: 5,
                                          children: [
                                            AppText('INSTRUCTIONS & NOTES', fontSize: 9.5, fontWeight: FontWeight.w800, color: c.mutedForeground, style: const TextStyle(letterSpacing: 0.6)),
                                            AppText(homework.description!, fontSize: 13, color: c.foreground, style: const TextStyle(height: 19 / 13)),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Stuck? Ask the tutor, with this assignment already named in the doubt.
                      Align(
                        alignment: Alignment.centerLeft,
                        child: AskDoubtButton(
                          variant: ButtonVariant.outline,
                          subject: batch?.subject,
                          reference: "Homework '${homework.title}'${homework.dueDate != null && homework.dueDate!.isNotEmpty ? ' (due ${fmtHomeworkDate(homework.dueDate!)})' : ''}",
                        ),
                      ),

                      // 3. Submission status OR trigger
                      Reveal(
                        delay: 60,
                        child: submission != null
                            ? _SubmissionReceipt(submission: submission, isDark: isDark, onView: () => openSubmission(submission.id), onResubmit: openSubmitSheet)
                            : write
                                ? Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: c.card,
                                      borderRadius: BorderRadius.circular(Radii.xl),
                                      border: Border.all(color: due.isOverdue ? const Color.fromRGBO(244, 63, 94, 0.35) : const Color(0xFFFED7AA)),
                                      boxShadow: shadows ? Shadows.card : null,
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.stretch,
                                      spacing: 12,
                                      children: [
                                        Row(
                                          spacing: 10,
                                          children: [
                                            Container(
                                              width: 38,
                                              height: 38,
                                              decoration: BoxDecoration(color: const Color(0xFFFFFBEB), borderRadius: BorderRadius.circular(12)),
                                              child: const Icon(LucideIcons.upload, size: 20, color: Color(0xFFD97706)),
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  AppText('Ready to submit your solution?', fontSize: 13.5, fontWeight: FontWeight.w800, color: c.foreground),
                                                  Padding(
                                                    padding: const EdgeInsets.only(top: 1),
                                                    child: AppText('Upload your written homework as PDF, DOC, or photo.', fontSize: 11, color: c.mutedForeground),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                        Tap(
                                          onTap: openSubmitSheet,
                                          scale: 1,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 16),
                                            decoration: BoxDecoration(color: const Color(0xFFF59E0B), borderRadius: BorderRadius.circular(Radii.lg)),
                                            child: const Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              spacing: 6,
                                              children: [
                                                Icon(LucideIcons.upload, size: 14, color: Palette.white),
                                                AppText('Upload & Submit Solution', fontSize: 12.5, fontWeight: FontWeight.w800, color: Palette.white),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                      ),

                      // 4. Assignment document / material viewer
                      Reveal(
                        delay: 100,
                        child: Container(
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.cardBorder), boxShadow: shadows ? Shadows.card : null),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: isDark ? c.cardBorder : Palette.slate[100]!))),
                                child: Row(
                                  spacing: 8,
                                  children: [
                                    Expanded(
                                      child: Row(
                                        spacing: 7,
                                        children: [
                                          Icon(LucideIcons.fileText, size: 16, color: Palette.indigo[500]),
                                          Flexible(child: AppText('Assignment Material', fontSize: 13, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 1)),
                                        ],
                                      ),
                                    ),
                                    if (hasFile)
                                      SmallActionButton(
                                        onTap: openMaterial,
                                        bg: actionBg,
                                        border: actionBorder,
                                        icon: Icon(LucideIcons.maximize2, size: 12, color: c.foreground),
                                        label: 'Fullscreen',
                                        labelColor: c.foreground,
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        fontSize: 11,
                                      ),
                                  ],
                                ),
                              ),
                              if (!hasFile)
                                Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    spacing: 6,
                                    children: [
                                      Container(
                                        width: 46,
                                        height: 46,
                                        margin: const EdgeInsets.only(bottom: 2),
                                        decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.05) : Palette.slate[100], shape: BoxShape.circle),
                                        child: Icon(LucideIcons.fileText, size: 24, color: c.mutedForeground),
                                      ),
                                      AppText('No Attachment Attached', fontSize: 14, fontWeight: FontWeight.w800, color: c.foreground),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 280),
                                        child: AppText(
                                          'This assignment has no file attached. Please follow the instructions and notes given above.',
                                          fontSize: 11.5,
                                          color: c.mutedForeground,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(height: 16 / 11.5),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else if (isImage && materialUrl != null)
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    spacing: 6,
                                    children: [
                                      Semantics(
                                        button: true,
                                        label: 'View image full screen',
                                        child: GestureDetector(
                                          onTap: openLightbox,
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(Radii.lg),
                                            child: CachedNetworkImage(
                                              imageUrl: materialUrl,
                                              cacheKey: 'hw-material-$id',
                                              fadeInDuration: imageFade(),
                                              width: double.infinity,
                                              height: 340,
                                              fit: BoxFit.contain,
                                              memCacheWidth: cacheWidthFor(context, MediaQuery.sizeOf(context).width),
                                              placeholder: (_, _) => const Skeleton(height: 340, radius: Radii.lg),
                                              // Offline and never opened before: say so instead of an empty frame.
                                              errorWidget: (_, _, _) => Center(child: AppText('Image unavailable offline — tap Download once you are back online.', fontSize: 12, color: c.mutedForeground, textAlign: TextAlign.center)),
                                            ),
                                          ),
                                        ),
                                      ),
                                      AppText('Tap image to view full screen', fontSize: 11, fontWeight: FontWeight.w500, color: c.mutedForeground),
                                    ],
                                  ),
                                )
                              else if (materialUrl != null && !isImage)
                                _DocumentViewer(
                                  key: ValueKey(materialUrl),
                                  url: 'https://docs.google.com/gview?embedded=true&url=${Uri.encodeComponent(materialUrl)}',
                                  fallback: documentReady(),
                                )
                              else
                                documentReady(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The embedded document (Google viewer in a WebView). Its own widget: page start / finish / error repaint
/// this box, not the screen, and leaving the screen stops the page — the renderer of a 40-page PDF must not
/// outlive it on a 2 GB phone.
class _DocumentViewer extends HookConsumerWidget {
  final String url;
  final Widget fallback;
  const _DocumentViewer({super.key, required this.url, required this.fallback});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final loading = useState(true);
    final failed = useState(false);
    final controller = useMemoized(() {
      return WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(c.surface)
        ..setNavigationDelegate(NavigationDelegate(
          onPageStarted: (_) {
            if (context.mounted) loading.value = true;
          },
          onPageFinished: (_) {
            if (context.mounted) loading.value = false;
          },
          onWebResourceError: (e) {
            if (context.mounted && (e.isForMainFrame ?? true)) failed.value = true;
          },
        ))
        ..loadRequest(Uri.parse(url));
    }, [url]);
    useEffect(() {
      return () {
        // The controller has no dispose(): drop the callbacks and unload the document so its memory goes now.
        controller.setNavigationDelegate(NavigationDelegate()).then((_) => controller.loadRequest(Uri.parse('about:blank'))).catchError((_) {});
      };
    }, [controller]);

    if (failed.value) return fallback;
    return SizedBox(
      height: 480,
      child: Stack(
        children: [
          ColoredBox(color: c.surface, child: WebViewWidget(controller: controller)),
          if (loading.value)
            Positioned.fill(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 6,
                children: [
                  const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF5B4DF0))),
                  AppText('Rendering document...', fontSize: 12, fontWeight: FontWeight.w600, color: c.mutedForeground),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SubmissionReceipt extends ConsumerWidget {
  final Submission submission;
  final bool isDark;
  final VoidCallback onView, onResubmit;
  const _SubmissionReceipt({required this.submission, required this.isDark, required this.onView, required this.onResubmit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final at = DateTime.tryParse(submission.submittedAt);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(Radii.xl),
        border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0)),
        boxShadow: shadows ? Shadows.card : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 7,
                children: [
                  const Icon(LucideIcons.circleCheck, size: 18, color: Color(0xFF059669)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText('Assignment Submitted', fontSize: 13.5, fontWeight: FontWeight.w800, color: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857)),
                      AppText(
                        at == null ? submission.submittedAt : _fmtSubmittedAt.format(at.toLocal()),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? const Color(0xFFA7F3D0) : const Color(0xFF065F46),
                      ),
                    ],
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (submission.id.isNotEmpty)
                    SmallActionButton(
                      onTap: onView,
                      bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.white,
                      border: isDark ? const Color.fromRGBO(255, 255, 255, 0.15) : const Color(0xFFD1FAE5),
                      icon: Icon(LucideIcons.eye, size: 12, color: c.foreground),
                      label: 'View Sheet',
                      labelColor: c.foreground,
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                      fontSize: 11,
                    ),
                  if (submission.grade == null || submission.grade!.isEmpty)
                    SmallActionButton(
                      onTap: onResubmit,
                      bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : const Color(0xFFFFFBEB),
                      border: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color(0xFFFDE68A),
                      label: 'Resubmit',
                      labelColor: const Color(0xFFD97706),
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
                      fontSize: 11,
                    ),
                ],
              ),
            ],
          ),
          if (submission.grade != null && submission.grade!.isNotEmpty)
            GradedBlock(
              grade: submission.grade!,
              feedback: submission.feedback,
              isDark: isDark,
              remarkLabel: 'Tutor Evaluation Remark:',
              paddingTop: 8,
              badgeFont: 11,
              quoteFont: 12,
              quotePadding: 8.5,
            ),
        ],
      ),
    );
  }
}
