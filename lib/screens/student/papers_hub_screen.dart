import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'question_papers/illustrations.dart';

// RN reads `.data ?? []` on every query (a failed query counts as empty, never throws).
Future<List<Map<String, dynamic>>> _safe(Future<List<Map<String, dynamic>>> f) => f.catchError((_) => <Map<String, dynamic>>[]);

Future<int> _loadPendingCount(String uid) async {
  final enr = await _safe(supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true));
  final batchIds = [for (final e in enr) e['batch_id']].whereType<String>().toList();
  final results = await Future.wait<List<Map<String, dynamic>>>([
    _safe(supabase.from('test_papers').select('id, test_type').eq('student_id', uid)),
    batchIds.isNotEmpty ? _safe(supabase.from('test_papers').select('id, test_type').inFilter('batch_id', batchIds)) : Future.value(const []),
    _safe(supabase.from('test_submissions').select('test_paper_id').eq('student_id', uid)),
  ]);
  final submitted = {for (final s in results[2]) s['test_paper_id'] as String};
  final seen = <String, String?>{};
  for (final p in [...results[0], ...results[1]]) {
    seen[p['id'] as String] = p['test_type'] as String?;
  }
  var pending = 0;
  seen.forEach((id, type) {
    if (type != 'tuition' && !submitted.contains(id)) pending++;
  });
  return pending;
}

class StudentPapersHubScreen extends HookConsumerWidget {
  const StudentPapersHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final uid = ref.watch(profileProvider)!.id;
    final pendingData = useAsyncData<int>(
      () => _loadPendingCount(uid),
      cacheKey: 'student-papers-pending:$uid',
      keys: [uid],
      decode: (j) => (j as num).toInt(),
    );
    final pending = pendingData.data;
    final indigo = Palette.indigo[isDark ? 400 : 600]!;

    Widget chip(IconData icon, Color iconColor, String label) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Icon(icon, size: 12, color: iconColor),
              AppText(label, fontSize: 10, fontWeight: FontWeight.w700, color: isDark ? Palette.slate[300] : Palette.slate[600]),
            ],
          ),
        );

    Widget badge({required Color bg, required Color border, required Color fg, required String text, bool dot = false}) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.full), border: Border.all(color: border)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (dot) Container(width: 5, height: 5, decoration: const BoxDecoration(color: Palette.white, shape: BoxShape.circle)),
              Flexible(child: AppText(text, fontSize: 9, fontWeight: FontWeight.w800, color: fg, maxLines: 1, style: const TextStyle(letterSpacing: 0.5))),
            ],
          ),
        );

    Widget actionCard({
      required String semanticsLabel,
      required VoidCallback onTap,
      required Color glow,
      required Widget illustration,
      required String title,
      required Widget titleBadge,
      required String subtitle,
      required List<Widget> chips,
      required Color arrowBg,
      required Color arrowFg,
    }) =>
        Tap(
          onTap: onTap,
          semanticsLabel: semanticsLabel,
          child: GlowCard(
            color: c.card,
            borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
            margin: const EdgeInsets.only(bottom: Spacing.md),
            orbs: [AmbientOrb(color: glow, opacity: isDark ? 0.14 : 0.08, size: 130, top: -20, right: -20)],
            child: Row(
              spacing: Spacing.md,
              children: [
                illustration,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        spacing: Spacing.xs,
                        children: [
                          Flexible(child: AppText(title, fontSize: 15, fontWeight: FontWeight.w900, color: c.foreground, maxLines: 1, style: const TextStyle(letterSpacing: -0.2))),
                          Flexible(child: titleBadge),
                        ],
                      ),
                      AppText(subtitle, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                      Padding(padding: const EdgeInsets.only(top: 2), child: Wrap(spacing: 6, runSpacing: 6, children: chips)),
                    ],
                  ),
                ),
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: arrowBg, borderRadius: BorderRadius.circular(Radii.lg)),
                  child: Icon(LucideIcons.arrowRight, size: 18, color: arrowFg),
                ),
              ],
            ),
          ),
        );

    Widget illustrationBox({required Color bg, required Color border, required Widget child}) => Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: border), boxShadow: Shadows.card),
          alignment: Alignment.center,
          child: child,
        );

    return AppScreen(
      onRefresh: pendingData.refresh,
      refreshing: pendingData.refreshing,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Futuristic Glowing Hero Header Card
          Reveal(
            delay: 0,
            child: GlowCard(
              color: isDark ? const Color.fromRGBO(30, 27, 75, 0.45) : const Color(0xfff5f7ff),
              borderColor: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!,
              padding: const EdgeInsets.all(Spacing.lg),
              margin: const EdgeInsets.only(bottom: Spacing.md),
              orbs: [
                AmbientOrb(color: Palette.indigo[500]!, opacity: isDark ? 0.18 : 0.12, size: 150, top: -40, right: -40),
                AmbientOrb(color: Palette.pink[500]!, opacity: isDark ? 0.14 : 0.08, size: 130, bottom: -30, left: -30),
              ],
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: isDark ? const Color.fromRGBO(99, 102, 241, 0.22) : Palette.white,
                            borderRadius: BorderRadius.circular(Radii.full),
                            border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.4) : Palette.indigo[200]!),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              Icon(LucideIcons.sparkles, size: 13, color: indigo),
                              AppText('ACADEMIC HUB', fontSize: 10, fontWeight: FontWeight.w800, color: indigo, style: const TextStyle(letterSpacing: 1)),
                            ],
                          ),
                        ),
                        AppText('Academic Papers', fontSize: 22, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.4)),
                        const AppText('Access question banks and submit test answer sheets.', variant: TextVariant.caption, tone: TextTone.muted, style: TextStyle(height: 18 / 14)),
                      ],
                    ),
                  ),
                  // 3D Floating Realistic Paper Stack Icon
                  Container(
                    width: 68,
                    height: 68,
                    margin: const EdgeInsets.only(left: Spacing.sm),
                    decoration: BoxDecoration(
                      color: Palette.indigo[600],
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [BoxShadow(color: Palette.indigo[600]!.withValues(alpha: 0.12), blurRadius: 20, offset: const Offset(0, 8))],
                    ),
                    alignment: Alignment.center,
                    child: paperStackSvg(),
                  ),
                ],
              ),
            ),
          ),

          // 2. Question Papers Action Card
          Reveal(
            delay: 80,
            child: actionCard(
              semanticsLabel: 'Question Papers, Question Bank',
              onTap: () => context.push('/student/question-papers'),
              glow: Palette.blue[500]!,
              illustration: illustrationBox(
                bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.14) : const Color(0xffeff6ff),
                border: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!,
                child: folderBadgeSvg(),
              ),
              title: 'Question Papers',
              titleBadge: badge(
                bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.18) : Palette.blue[50]!,
                border: isDark ? const Color.fromRGBO(59, 130, 246, 0.35) : Palette.blue[200]!,
                fg: Palette.blue[isDark ? 300 : 700]!,
                text: 'QUESTION BANK',
              ),
              subtitle: 'Model question papers & study materials',
              chips: [chip(LucideIcons.bookOpen, Palette.blue[500]!, 'Model Sets'), chip(LucideIcons.download, Palette.cyan[500]!, 'Drive Files')],
              arrowBg: isDark ? const Color.fromRGBO(59, 130, 246, 0.16) : Palette.blue[50]!,
              arrowFg: Palette.blue[isDark ? 300 : 600]!,
            ),
          ),

          // 3. Exam & Test Papers Action Card
          Reveal(
            delay: 160,
            child: actionCard(
              semanticsLabel: 'Exam and Test Papers, ${pending != null && pending > 0 ? '$pending Pending' : 'Submissions'}',
              onTap: () => context.push('/student/test-papers'),
              glow: Palette.purple[500]!,
              illustration: illustrationBox(
                bg: isDark ? const Color.fromRGBO(147, 51, 234, 0.14) : const Color(0xfffaf5ff),
                border: isDark ? const Color.fromRGBO(147, 51, 234, 0.3) : Palette.purple[200]!,
                child: clipboardSvg(38),
              ),
              title: 'Exam & Test Papers',
              titleBadge: pending != null && pending > 0
                  ? badge(bg: Palette.amber[500]!, border: Palette.amber[600]!, fg: Palette.white, text: '$pending Pending', dot: true)
                  : badge(
                      bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50]!,
                      border: isDark ? const Color.fromRGBO(16, 185, 129, 0.35) : Palette.emerald[200]!,
                      fg: Palette.emerald[isDark ? 400 : 700]!,
                      text: 'SUBMISSIONS',
                    ),
              subtitle: 'Download papers, upload answer sheets & check grades',
              chips: [chip(LucideIcons.download, Palette.purple[500]!, 'Question Papers'), chip(LucideIcons.upload, Palette.emerald[500]!, 'Answer Sheets')],
              arrowBg: isDark ? const Color.fromRGBO(147, 51, 234, 0.16) : Palette.purple[50]!,
              arrowFg: Palette.purple[isDark ? 300 : 600]!,
            ),
          ),
        ],
      ),
    );
  }
}
