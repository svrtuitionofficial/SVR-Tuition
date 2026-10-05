import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/pdf/pdf_viewer_screen.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../lib/my_batches.dart';
import '../../models/models.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'ai_common.dart';
import 'ai_logic.dart';
import 'ai_widgets.dart';
import 'paper_editor.dart';
import 'paper_pdf.dart';

const _migration = '20261006_ai.sql';
const _boards = ['CBSE', 'Tamil Nadu State Board', 'ICSE', 'Other State Board'];
const _difficultyPresets = {
  'easy': (label: 'Easy 50/35/15', easy: 50, medium: 35, hard: 15),
  'balanced': (label: 'Balanced 30/50/20', easy: 30, medium: 50, hard: 20),
  'hard': (label: 'Challenging 20/40/40', easy: 20, medium: 40, hard: 40),
};

typedef _Batch = ({String id, String name, String subject});

/// What the tutor asked for (kept with a saved paper so "Regenerate" knows the context).
class PaperSpec {
  final String batchId, subject, classLevel, board, notes, difficulty;
  final List<String> chapters;
  final int minutes;
  final List<MixRow> mix;
  final bool tamil;
  const PaperSpec({required this.batchId, required this.subject, required this.classLevel, required this.board, required this.chapters, required this.minutes, required this.mix, required this.difficulty, required this.tamil, this.notes = ''});

  Map<String, dynamic> toJson() => {
        'batchId': batchId,
        'subject': subject,
        'classLevel': classLevel,
        'board': board,
        'chapters': chapters,
        'minutes': minutes,
        'mix': [for (final m in mix) m.toJson()],
        'difficulty': difficulty,
        'tamil': tamil,
        'notes': notes,
      };

  factory PaperSpec.fromJson(Map<String, dynamic> j) => PaperSpec(
        batchId: '${j['batchId'] ?? ''}',
        subject: '${j['subject'] ?? ''}',
        classLevel: '${j['classLevel'] ?? ''}',
        board: '${j['board'] ?? 'CBSE'}',
        chapters: [for (final c in (j['chapters'] as List? ?? const [])) '$c'],
        minutes: (j['minutes'] as num?)?.toInt() ?? 60,
        mix: [for (final m in (j['mix'] as List? ?? const [])) MixRow.fromJson(Map<String, dynamic>.from(m as Map))],
        difficulty: '${j['difficulty'] ?? 'balanced'}',
        tamil: j['tamil'] == true,
        notes: '${j['notes'] ?? ''}',
      );

  Map<String, dynamic> requestBody() {
    final d = _difficultyPresets[difficulty] ?? _difficultyPresets['balanced']!;
    return {
      'subject': subject,
      'classLevel': classLevel,
      'board': board,
      'chapters': chapters,
      'minutes': minutes,
      'mix': [for (final m in mix) if (m.count > 0) m.toJson()],
      'difficulty': {'easy': d.easy, 'medium': d.medium, 'hard': d.hard},
      'tamil': tamil,
      'notes': notes,
    };
  }
}

class _Saved {
  final String id, title, createdAt;
  final Paper paper;
  final PaperSpec? spec;
  const _Saved(this.id, this.title, this.createdAt, this.paper, this.spec);
}

class _Data {
  final List<_Batch> batches;
  final List<String> chapterHints;
  final List<_Saved>? saved; // null = ai_generated_papers missing
  const _Data(this.batches, this.chapterHints, this.saved);
}

/// Best effort chapter suggestions from a `syllabus_chapters` table when one exists (any column naming).
Future<List<String>> _syllabusHints() async {
  try {
    final rows = await supabase.from('syllabus_chapters').select('*').limit(400);
    return [
      for (final r in rows)
        () {
          final name = r['name'] ?? r['title'] ?? r['chapter'] ?? r['chapter_name'];
          final subject = r['subject'] ?? r['subject_name'] ?? '';
          return name == null ? '' : '$subject|$name';
        }(),
    ].where((s) => s.isNotEmpty).toList();
  } catch (_) {
    return const [];
  }
}

/// T1 AI Paper Generator (tutor + admin): spec form -> AI paper -> editable preview -> PDFs / online quiz / save.
class AiPaperGeneratorScreen extends HookConsumerWidget {
  const AiPaperGeneratorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final isAdmin = ref.watch(roleProvider) == UserRole.admin;
    final perf = ref.watch(perfProvider);

    // ---- spec form ----
    final batchId = useState('');
    final subject = useTextEditingController();
    final classLevel = useTextEditingController(text: 'Class 10');
    final board = useState(_boards.first);
    final chapterInput = useTextEditingController();
    final chapters = useState<List<String>>(const []);
    final minutes = useTextEditingController(text: '90');
    final mix = useState<List<MixRow>>(defaultMix);
    final difficulty = useState('balanced');
    final tamil = useState(false);
    final notes = useTextEditingController();
    useValueListenable(subject);

    // ---- generated paper ----
    final paper = useState<Paper?>(null);
    final spec = useState<PaperSpec?>(null);
    final target = useState(0.0);
    final savedId = useState<String?>(null);
    final busy = useState<String?>(null); // 'generate' | 'save' | 'quiz' | 'pdf' | 'q:<si>:<qi>'
    final unavailable = useState(false);

    final data = useAsyncData<_Data>(
      () async {
        final List<Map<String, dynamic>> batches;
        if (isAdmin) {
          batches = await supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name').limit(500);
        } else {
          final ids = [for (final l in await tutorBatchLinkRows(uid)) '${l['batch_id']}'];
          batches = ids.isEmpty ? const [] : await supabase.from('batches').select('id, name, subject').inFilter('id', ids).eq('is_active', true).order('name');
        }
        List<_Saved>? saved;
        try {
          final rows = await supabase.from('ai_generated_papers').select('id, title, paper, created_at').eq('created_by', uid).order('created_at', ascending: false).limit(20);
          saved = [
            for (final r in rows)
              () {
                final p = Map<String, dynamic>.from(r['paper'] as Map? ?? const {});
                return _Saved('${r['id']}', '${r['title'] ?? ''}', '${r['created_at'] ?? ''}', Paper.fromJson(p), p['spec'] is Map ? PaperSpec.fromJson(Map<String, dynamic>.from(p['spec'] as Map)) : null);
              }(),
          ];
        } catch (e) {
          if (!isMissingSchema(e)) rethrow;
        }
        return _Data([for (final b in batches) (id: '${b['id']}', name: '${b['name'] ?? ''}', subject: '${b['subject'] ?? ''}')], await _syllabusHints(), saved);
      },
      keys: [uid, isAdmin],
    );
    final d = data.data;

    useEffect(() {
      final first = d?.batches.firstOrNull;
      if (batchId.value.isEmpty && first != null) {
        batchId.value = first.id;
        if (subject.text.isEmpty) subject.text = first.subject;
        final cls = RegExp(r'\b(?:class|std|grade)\s*(\d{1,2})\b', caseSensitive: false).firstMatch(first.name)?.group(1);
        if (cls != null) classLevel.text = 'Class $cls';
      }
      return null;
    }, [d]);

    final hints = useMemoized(() {
      final s = subject.text.trim().toLowerCase();
      return [
        for (final h in d?.chapterHints ?? const <String>[])
          if (s.isEmpty || h.split('|').first.toLowerCase().contains(s) || s.contains(h.split('|').first.toLowerCase())) h.split('|').last,
      ].where((h) => !chapters.value.contains(h)).toSet().take(12).toList();
    }, [d, subject.text, chapters.value]);

    void addChapter([String? value]) {
      final v = (value ?? chapterInput.text).trim();
      if (v.isEmpty || chapters.value.contains(v)) return;
      if (chapters.value.length >= 15) return toast.error('Up to 15 chapters per paper');
      chapters.value = [...chapters.value, v];
      chapterInput.clear();
    }

    String batchName(String id) => d?.batches.where((b) => b.id == id).firstOrNull?.name ?? '';

    Future<void> generate() async {
      if (subject.text.trim().isEmpty) return toast.error('Enter the subject');
      if (chapterInput.text.trim().isNotEmpty) addChapter();
      if (chapters.value.isEmpty) return toast.error('Add at least one chapter or topic');
      final mins = int.tryParse(minutes.text.trim());
      if (mins == null || mins < 10 || mins > 240) return toast.error('Time must be 10 to 240 minutes');
      if (mixCount(mix.value) == 0) return toast.error('Add at least one question');
      if (mixCount(mix.value) > 60) return toast.error('At most 60 questions per paper');
      final s = PaperSpec(
        batchId: batchId.value,
        subject: subject.text.trim(),
        classLevel: classLevel.text.trim().isEmpty ? 'Class 10' : classLevel.text.trim(),
        board: board.value,
        chapters: chapters.value,
        minutes: mins,
        mix: mix.value.where((m) => m.count > 0).toList(),
        difficulty: difficulty.value,
        tamil: tamil.value,
        notes: notes.text.trim(),
      );
      FocusScope.of(context).unfocus();
      busy.value = 'generate';
      unavailable.value = false;
      try {
        final res = await aiPost('/api/ai/generate-paper', s.requestBody());
        if (!context.mounted) return;
        paper.value = Paper.fromJson(Map<String, dynamic>.from(res['paper'] as Map));
        spec.value = s;
        target.value = (res['totalMarks'] as num?)?.toDouble() ?? mixTotal(s.mix);
        savedId.value = null;
        haptics.successPattern();
        toast.success('Paper ready', 'Review and edit the questions before sharing.');
      } catch (e) {
        if (!context.mounted) return;
        unavailable.value = isAiUnavailable(e);
        toast.error(aiErrorText(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> regenerate(int si, int qi) async {
      final p = paper.value, s = spec.value;
      if (p == null || s == null) return;
      final q = p.sections[si].questions[qi];
      busy.value = 'q:$si:$qi';
      try {
        final res = await aiPost('/api/ai/generate-paper', {
          'mode': 'question',
          'subject': s.subject,
          'classLevel': s.classLevel,
          'board': s.board,
          'chapters': s.chapters,
          'type': q.type,
          'marks': q.marks,
          'difficulty': q.difficulty,
          'tamil': s.tamil,
          'avoid': [for (final sec in p.sections) for (final x in sec.questions) x.q.length > 200 ? x.q.substring(0, 200) : x.q],
        });
        if (!context.mounted || paper.value == null) return;
        paper.value = replaceQuestion(paper.value!, si, qi, PaperQuestion.fromJson(Map<String, dynamic>.from(res['question'] as Map)));
        toast.success('Question replaced');
      } catch (e) {
        if (context.mounted) toast.error(aiErrorText(e));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> edit(int si, int qi) async {
      final next = await showEditQuestionSheet(context, paper.value!.sections[si].questions[qi]);
      if (next != null && paper.value != null) paper.value = replaceQuestion(paper.value!, si, qi, next);
    }

    Future<void> delete(int si, int qi) async {
      if (!await confirm(context, 'Remove question ${qi + 1} of ${paper.value!.sections[si].title}?', title: 'Delete question', confirmLabel: 'Delete', destructive: true)) return;
      if (paper.value != null) paper.value = removeQuestion(paper.value!, si, qi);
    }

    Future<void> rename() async {
      final ctl = TextEditingController(text: paper.value?.title ?? '');
      final v = await showAppSheet<String>(
        context,
        title: 'Paper title',
        builder: (ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppInput(controller: ctl, autofocus: true, maxLength: 160),
            AppButton(title: 'Save', onPressed: () => Navigator.of(ctx).pop(ctl.text.trim())),
          ],
        ),
      );
      ctl.dispose();
      if (v != null && v.isNotEmpty && paper.value != null) paper.value = paper.value!.withTitle(v);
    }

    PaperMeta meta() {
      final s = spec.value;
      return PaperMeta(subject: s?.subject ?? '', classLevel: s?.classLevel ?? '', board: s?.board ?? '', minutes: s?.minutes ?? 60, batchName: batchName(s?.batchId ?? ''));
    }

    void openPdf({required bool answerKey}) {
      final p = paper.value;
      if (p == null || p.questionCount == 0) return;
      final m = meta();
      unawaited(openPdfViewer(
        context,
        title: answerKey ? 'Answer key' : 'Question paper',
        subtitle: p.title,
        fileName: pdfFileName('${p.title}${answerKey ? ' answer key' : ''}'),
        load: () => paperPdfBytes(p, m, answerKey: answerKey).timeout(const Duration(seconds: 90)),
        shareText: '${p.title}${answerKey ? ' (answer key)' : ''} · SVR Tuition',
      ));
    }

    Future<void> save() async {
      final p = paper.value, s = spec.value;
      if (p == null) return;
      busy.value = 'save';
      try {
        final row = {
          'title': p.title.isEmpty ? '${s?.subject ?? 'AI'} paper' : p.title,
          'subject': s?.subject,
          'class_level': s?.classLevel,
          'total_marks': p.total.round().clamp(1, 500),
          'batch_id': (s?.batchId.isEmpty ?? true) ? null : s!.batchId,
          'paper': {...p.toJson(), 'spec': ?s?.toJson()},
        };
        if (savedId.value != null) {
          await supabase.from('ai_generated_papers').update(row).eq('id', savedId.value!);
        } else {
          final created = await supabase.from('ai_generated_papers').insert({...row, 'created_by': uid}).select('id').single();
          savedId.value = '${created['id']}';
        }
        toast.success('Paper saved', 'Find it under Saved papers to reuse later.');
        unawaited(data.refetch());
      } catch (e) {
        toast.error(isMissingSchema(e) ? 'Saving papers needs the $_migration database update. Ask the admin.' : errorMessage(e, 'Could not save the paper'));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> createQuiz() async {
      final p = paper.value;
      if (p == null) return;
      final payload = quizPayload(p);
      if (payload.isEmpty) return toast.error('This paper has no complete MCQs');
      final batches = d?.batches ?? const <_Batch>[];
      if (batches.isEmpty) return toast.error('No active batch to assign the quiz to');
      final picked = await showAppSheet<({String batchId, String title, int minutes})>(
        context,
        title: 'Create online quiz',
        subtitle: '${payload.length} MCQs · auto-graded',
        builder: (_) => _QuizSheet(batches: batches, initialBatch: spec.value?.batchId ?? batches.first.id, title: p.title, count: payload.length),
      );
      if (picked == null || !context.mounted) return;
      if (!await confirm(context, 'Assign "${picked.title}" (${payload.length} questions, ${picked.minutes} min) to ${batchName(picked.batchId)}? Students are notified now.', title: 'Assign quiz', confirmLabel: 'Assign')) return;
      busy.value = 'quiz';
      try {
        final created = await supabase.from('quizzes').insert({
          'batch_id': picked.batchId,
          'title': picked.title,
          'description': 'AI-generated from ${p.title}',
          'questions': payload,
          'duration_minutes': picked.minutes,
          'created_by': uid,
          'student_ids': null,
        }).select('id').single();
        final points = payload.fold<int>(0, (s, q) => s + ((q['points'] as num?)?.toInt() ?? 1));
        try {
          await api<Object?>('/api/notifications/send', body: {
            'title': 'New test: ${picked.title}',
            'message': '${payload.length} Qs · ${picked.minutes} min · $points pts',
            'type': 'test',
            'priority': 'high',
            'relatedId': created['id'],
            'link': '/student/quizzes/${created['id']}',
            'recipients': 'batch:${picked.batchId}',
          });
        } catch (_) {
          // The quiz exists; a failed alert must not report the assign as failed.
        }
        haptics.successPattern();
        toast.success('Online quiz assigned', '${payload.length} MCQs to ${batchName(picked.batchId)}. Students also see it in My Tests.');
      } catch (e) {
        toast.error(isMissingSchema(e) ? 'Online quizzes need the 20260914_quiz_assign_timer.sql update.' : errorMessage(e, 'Could not create the quiz'));
      } finally {
        if (context.mounted) busy.value = null;
      }
    }

    Future<void> deleteSaved(_Saved s) async {
      if (!await confirm(context, 'Delete the saved paper "${s.title}"?', title: 'Delete paper', confirmLabel: 'Delete', destructive: true)) return;
      try {
        await supabase.from('ai_generated_papers').delete().eq('id', s.id);
        if (savedId.value == s.id) savedId.value = null;
        toast.success('Paper deleted');
        await data.refetch();
      } catch (e) {
        toast.error(errorMessage(e, 'Could not delete the paper'));
      }
    }

    void openSaved(_Saved s) {
      paper.value = s.paper;
      spec.value = s.spec;
      target.value = s.spec != null ? mixTotal(s.spec!.mix) : s.paper.total;
      savedId.value = s.id;
    }

    final p = paper.value;
    final title = 'AI Paper Generator';

    // ---------------- preview ----------------
    if (p != null) {
      final warn = totalsWarning(p, target.value);
      final entries = <Widget Function()>[];
      entries.add(() => AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [
                    Expanded(child: AppText(p.title.isEmpty ? 'Untitled paper' : p.title, variant: TextVariant.heading)),
                    AppIconButton(label: 'Rename paper', size: 36, onPressed: rename, icon: Icon(LucideIcons.pencil, size: 16, color: c.foreground)),
                  ],
                ),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  AppBadge(label: '${fmtMarks(p.total)} marks', tone: warn == null ? BadgeTone.success : BadgeTone.warning),
                  AppBadge(label: '${p.questionCount} questions'),
                  if (spec.value != null) AppBadge(label: '${spec.value!.minutes} min'),
                  if (savedId.value != null) const AppBadge(label: 'Saved', tone: BadgeTone.info),
                ]),
                if (warn != null) AppText(warn, variant: TextVariant.small, color: Palette.amber[700]),
                const AiDisclaimer('AI-written questions. Check every question and answer before you print or assign.'),
              ],
            ),
          ));
      for (var si = 0; si < p.sections.length; si++) {
        final sec = p.sections[si];
        final start = p.sections.take(si).fold<int>(0, (a, s) => a + s.questions.length);
        final sectionIndex = si;
        entries.add(() => SectionHeader(
              title: '${sectionLetter(sectionIndex)}. ${sec.title}',
              subtitle: '${sec.questions.length} questions · ${fmtMarks(sec.questions.fold<double>(0, (a, q) => a + q.marks))} marks',
            ));
        if (sec.questions.isEmpty) entries.add(() => const AppText('No questions left in this section.', variant: TextVariant.caption, tone: TextTone.muted));
        for (var qi = 0; qi < sec.questions.length; qi++) {
          final qIndex = qi;
          entries.add(() => PaperQuestionTile(
                key: ValueKey('q-$sectionIndex-$qIndex-${sec.questions[qIndex].q.hashCode}'),
                number: start + qIndex + 1,
                q: sec.questions[qIndex],
                busy: busy.value == 'q:$sectionIndex:$qIndex',
                first: qIndex == 0,
                last: qIndex == sec.questions.length - 1,
                onUp: () => paper.value = moveQuestion(paper.value!, sectionIndex, qIndex, qIndex - 1),
                onDown: () => paper.value = moveQuestion(paper.value!, sectionIndex, qIndex, qIndex + 1),
                onEdit: () => edit(sectionIndex, qIndex),
                onRegenerate: busy.value != null || spec.value == null ? null : () => regenerate(sectionIndex, qIndex),
                onDelete: () => delete(sectionIndex, qIndex),
              ));
        }
      }
      final mcqs = p.mcqs.length;
      final working = busy.value != null;
      final actions = Wrap(
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          AppButton(title: 'Question paper PDF', onPressed: working ? null : () => openPdf(answerKey: false), icon: const Icon(LucideIcons.fileText, size: 16, color: Palette.white)),
          AppButton(title: 'Answer key PDF', variant: ButtonVariant.secondary, onPressed: working ? null : () => openPdf(answerKey: true), icon: Icon(LucideIcons.keyRound, size: 16, color: c.foreground)),
          AppButton(
            title: mcqs == 0 ? 'No MCQs for a quiz' : 'Create online quiz ($mcqs)',
            variant: ButtonVariant.outline,
            loading: busy.value == 'quiz',
            onPressed: working || mcqs == 0 ? null : createQuiz,
            icon: Icon(LucideIcons.listChecks, size: 16, color: c.foreground),
          ),
          AppButton(
            title: savedId.value == null ? 'Save paper' : 'Save changes',
            variant: ButtonVariant.outline,
            loading: busy.value == 'save',
            onPressed: working ? null : save,
            icon: Icon(LucideIcons.save, size: 16, color: c.foreground),
          ),
          AppButton(
            title: 'New paper',
            variant: ButtonVariant.ghost,
            onPressed: working
                ? null
                : () async {
                    if (savedId.value == null && !await confirm(context, 'Leave this paper? Unsaved edits are lost.', title: 'New paper', confirmLabel: 'Leave', destructive: true)) return;
                    paper.value = null;
                    savedId.value = null;
                  },
            icon: Icon(LucideIcons.plus, size: 16, color: c.foreground),
          ),
        ],
      );
      entries.add(() => Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: actions));
      // Back (app bar or system) returns to the form, not out of the screen.
      Future<void> leave() async {
        if (savedId.value == null && !await confirm(context, 'Leave this paper? Unsaved edits are lost.', title: 'Leave', confirmLabel: 'Leave', destructive: true)) return;
        paper.value = null;
      }

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && busy.value == null) leave();
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground)),
            backgroundColor: c.card,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            foregroundColor: c.foreground,
            leading: BackButton(color: c.foreground, onPressed: busy.value == null ? leave : null),
          ),
          body: AppScreen(
            scroll: false,
            padded: false,
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxl + MediaQuery.paddingOf(context).bottom),
              scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
              addAutomaticKeepAlives: false,
              itemCount: entries.length,
              itemBuilder: (_, i) => Padding(padding: const EdgeInsets.only(bottom: Spacing.md), child: entries[i]()),
            ),
          ),
        ),
      );
    }

    // ---------------- spec form ----------------
    final total = mixTotal(mix.value);
    final generating = busy.value == 'generate';
    return Scaffold(
      appBar: stackAppBar(context, ref, title),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            if (unavailable.value) AiUnavailableState(onRetry: () => unavailable.value = false),
            if (d == null && data.loading)
              const SkeletonCard()
            else if (d == null && data.error != null)
              ErrorState(error: data.error, onRetry: data.refetch)
            else
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    const CardHeader(title: 'Paper details', subtitle: 'The AI writes the questions, answers and marking scheme.'),
                    if ((d?.batches ?? const []).isNotEmpty)
                      AppSelect<String>(
                        label: 'Batch',
                        value: batchId.value.isEmpty ? null : batchId.value,
                        options: [for (final b in d!.batches) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')],
                        searchable: d.batches.length > 8,
                        onChanged: (v) {
                          batchId.value = v;
                          final b = d.batches.firstWhere((x) => x.id == v);
                          if (b.subject.isNotEmpty) subject.text = b.subject;
                        },
                      ),
                    AppInput(label: 'Subject', controller: subject, required: true, placeholder: 'e.g. Science'),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.md,
                      children: [
                        Expanded(child: AppInput(label: 'Class', controller: classLevel, placeholder: 'Class 10')),
                        Expanded(
                          child: AppInput(
                            label: 'Time (min)',
                            controller: minutes,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                          ),
                        ),
                      ],
                    ),
                    AppSelect<String>(label: 'Board', value: board.value, options: [for (final b in _boards) SelectOption(value: b, label: b)], onChanged: (v) => board.value = v),
                    AppInput(
                      label: 'Chapters / topics',
                      controller: chapterInput,
                      placeholder: 'Type a chapter and tap +',
                      textInputAction: TextInputAction.done,
                      onSubmitted: addChapter,
                      right: AppIconButton(label: 'Add chapter', size: 36, onPressed: addChapter, icon: Icon(LucideIcons.plus, size: 18, color: c.primary)),
                    ),
                    if (chapters.value.isNotEmpty)
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final ch in chapters.value) AppChip(label: ch, selected: true, icon: LucideIcons.x, onTap: () => chapters.value = [...chapters.value]..remove(ch)),
                      ]),
                    if (hints.isNotEmpty) ...[
                      const AppText('Suggestions from the syllabus', variant: TextVariant.small, tone: TextTone.muted),
                      Wrap(spacing: 6, runSpacing: 6, children: [for (final h in hints) AppChip(label: h, selected: false, outline: true, icon: LucideIcons.plus, onTap: () => addChapter(h))]),
                    ],
                  ],
                ),
              ),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  CardHeader(title: 'Question mix', subtitle: '${mixCount(mix.value)} questions', right: AppBadge(label: '${fmtMarks(total)} marks', tone: BadgeTone.primary)),
                  for (var i = 0; i < mix.value.length; i++)
                    MixRowEditor(
                      key: ValueKey(mix.value[i].type),
                      row: mix.value[i],
                      onChanged: (r) => mix.value = [for (var k = 0; k < mix.value.length; k++) k == i ? r : mix.value[k]],
                    ),
                  const FieldLabel('Difficulty (easy / medium / hard %)'),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final e in _difficultyPresets.entries) AppChip(label: e.value.label, selected: difficulty.value == e.key, onTap: () => difficulty.value = e.key),
                  ]),
                  Segmented<bool>(
                    value: tamil.value,
                    onChanged: (v) => tamil.value = v,
                    options: const [SegmentOption(value: false, label: 'English'), SegmentOption(value: true, label: 'English + Tamil')],
                  ),
                  AppInput(label: 'Notes for the AI (optional)', controller: notes, multiline: true, placeholder: 'e.g. include 2 diagram-based questions, avoid numericals'),
                  AppButton(
                    title: generating ? 'Writing the paper… (up to a minute)' : 'Generate paper',
                    loading: generating,
                    fullWidth: true,
                    onPressed: busy.value != null ? null : generate,
                    icon: const Icon(LucideIcons.sparkles, size: 16, color: Palette.white),
                  ),
                ],
              ),
            ),
            const SectionHeader(title: 'Saved papers'),
            if (d != null && d.saved == null)
              SetupNeededState(migration: _migration, feature: 'Saved papers', onRetry: data.refetch)
            else if ((d?.saved ?? const []).isEmpty)
              EmptyState(title: 'No saved papers', description: 'Papers you save appear here to reuse, print or turn into a quiz.', icon: Icon(LucideIcons.fileStack, size: 26, color: c.mutedForeground))
            else
              AppCard(
                padded: false,
                child: Column(children: [
                  for (final s in d!.saved!)
                    ListRow(
                      key: ValueKey(s.id),
                      title: s.title,
                      subtitle: '${fmtMarks(s.paper.total)} marks · ${s.paper.questionCount} Qs · ${formatRelativeTime(s.createdAt)}',
                      onTap: () => openSaved(s),
                      right: AppIconButton(label: 'Delete saved paper', size: 36, onPressed: () => deleteSaved(s), icon: Icon(LucideIcons.trash2, size: 16, color: c.mutedForeground)),
                    ),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuizSheet extends HookConsumerWidget {
  final List<_Batch> batches;
  final String initialBatch, title;
  final int count;
  const _QuizSheet({required this.batches, required this.initialBatch, required this.title, required this.count});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final batch = useState(batches.any((b) => b.id == initialBatch) ? initialBatch : batches.first.id);
    final name = useTextEditingController(text: title.length > 120 ? title.substring(0, 120) : title);
    final mins = useTextEditingController(text: '${(count * 1.5).ceil().clamp(5, 180)}');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppSelect<String>(label: 'Batch', value: batch.value, options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')], onChanged: (v) => batch.value = v),
        AppInput(label: 'Quiz title', controller: name),
        AppInput(label: 'Time limit (min)', controller: mins, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
        AppButton(
          title: 'Continue',
          onPressed: () {
            final m = int.tryParse(mins.text.trim());
            if (name.text.trim().isEmpty) return toast.error('Enter a quiz title');
            if (m == null || m < 1 || m > 180) return toast.error('Time limit: 1–180 min');
            Navigator.of(context).pop((batchId: batch.value, title: name.text.trim(), minutes: m));
          },
        ),
      ],
    );
  }
}
