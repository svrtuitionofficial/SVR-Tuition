import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart';
import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_row_cache.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/confirm.dart';
import '../../lib/isolates.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../lib/quiz_parse.dart';
import '../../lib/share.dart';
import '../../models/models.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/my_batches.dart';
import 'components/question_bank_sheet.dart';
import 'notify.dart';

enum _Tab { create, tests }

enum _Target { batch, students }

enum _Status { done, timedOut, expired, inProgress, pending }

// Scoped per user: on a shared staff device the next tutor must not inherit the previous tutor's draft.
String _draftKeyFor(String userId) => 'svr-quiz-builder-draft-v2:$userId';
const _placeholder = 'Paste questions & answers here…';

final _rng = Random();
String _newId() => '${DateTime.now().millisecondsSinceEpoch}-${_rng.nextInt(1 << 30).toRadixString(36).padLeft(5, '0').substring(0, 5)}';

String _fmtDate(String s) => formatDisplayDateIST(s, 'd MMM');
String _fmtTime(String s) => formatDisplayDateIST(s, 'h:mm a');

int _ms(String? iso) => iso == null ? 0 : (DateTime.tryParse(iso)?.millisecondsSinceEpoch ?? 0);

/// Top-level so the closure sent to the isolate captures only `text`, not the screen's build scope.
Future<ParseQuizResult> _parseQuizOffThread(String text) => runHeavy(() => parseQuizText(text), size: text.length);

/// ParsedQuestion + editor id (RN `Q`).
class _Q {
  final String id;
  final String prompt;
  final List<String> options;
  final int correctIndex;
  final int points;
  final String? explanation;
  const _Q({required this.id, required this.prompt, required this.options, required this.correctIndex, required this.points, this.explanation});

  factory _Q.blank() => _Q(id: _newId(), prompt: '', options: const ['', '', '', ''], correctIndex: -1, points: 1);

  factory _Q.fromParsed(ParsedQuestion p) => _Q.sanitized(id: _newId(), prompt: p.prompt, options: p.options, correctIndex: p.correctIndex, points: p.points, explanation: p.explanation);

  /// Options capped at [kMaxQuizOptions] (min 2) and an out-of-range answer dropped, so a bad or old draft can
  /// never crash the editor on reopen.
  factory _Q.sanitized({required String id, required String prompt, required List<String> options, required int correctIndex, required int points, String? explanation}) {
    final opts = capQuizOptions(options);
    return _Q(id: id, prompt: prompt, options: opts, correctIndex: correctIndex >= 0 && correctIndex < opts.length ? correctIndex : -1, points: points < 1 ? 1 : points, explanation: explanation);
  }

  _Q copyWith({String? prompt, List<String>? options, int? correctIndex, int? points, String? explanation}) =>
      _Q(id: id, prompt: prompt ?? this.prompt, options: options ?? this.options, correctIndex: correctIndex ?? this.correctIndex, points: points ?? this.points, explanation: explanation ?? this.explanation);

  Map<String, dynamic> toJson() => {'id': id, 'prompt': prompt, 'options': options, 'correctIndex': correctIndex, 'points': points, if (explanation != null) 'explanation': explanation};

  factory _Q.fromJson(Map<String, dynamic> j) => _Q.sanitized(
        id: j['id'] is String ? j['id'] as String : _newId(),
        prompt: j['prompt'] is String ? j['prompt'] as String : '',
        options: [for (final o in (j['options'] is List ? j['options'] as List : const [])) '${o ?? ''}'],
        correctIndex: j['correctIndex'] is num ? (j['correctIndex'] as num).toInt() : -1,
        points: j['points'] is num ? (j['points'] as num).toInt() : 1,
        explanation: j['explanation'] is String ? j['explanation'] as String : null,
      );
}

class _BatchLite {
  final String id;
  final String name;
  final String subject;
  const _BatchLite({required this.id, required this.name, required this.subject});
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject};
  factory _BatchLite.fromJson(Map<String, dynamic> j) => _BatchLite(id: (j['id'] as String?) ?? '', name: (j['name'] as String?) ?? '', subject: (j['subject'] as String?) ?? '');
}

class _Published {
  final String id;
  final String title;
  final String batchId;
  final int maxScore;
  final String createdAt;
  final int durationMinutes;
  final List<String>? studentIds;
  /// Who created it: RLS only lets the owner delete, so a co-tutor must not be offered the button.
  final String? createdBy;
  const _Published({required this.id, required this.title, required this.batchId, required this.maxScore, required this.createdAt, required this.durationMinutes, this.studentIds, this.createdBy});
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'batch_id': batchId, 'max_score': maxScore, 'created_at': createdAt, 'duration_minutes': durationMinutes, 'student_ids': studentIds, 'created_by': createdBy};
  factory _Published.fromJson(Map<String, dynamic> j) => _Published(
        id: (j['id'] as String?) ?? '',
        title: (j['title'] as String?) ?? '',
        batchId: (j['batch_id'] as String?) ?? '',
        maxScore: asInt(j['max_score']) ?? 0,
        createdAt: (j['created_at'] as String?) ?? '',
        durationMinutes: asInt(j['duration_minutes']) ?? 0,
        studentIds: asStringList(j['student_ids']),
        createdBy: j['created_by'] as String?,
      );
}

class _Data {
  final bool ready;
  final String? warning;
  final List<_BatchLite> batches;
  final List<_Published> quizzes;
  final List<TutorQuizOverviewRow> rows;
  const _Data({required this.ready, this.warning, required this.batches, required this.quizzes, required this.rows});
  Map<String, dynamic> toJson() => {
        'ready': ready,
        'warning': warning,
        'batches': [for (final b in batches) b.toJson()],
        'quizzes': [for (final q in quizzes) q.toJson()],
        'rows': [for (final r in rows) r.toJson()],
      };
  factory _Data.fromJson(Map<String, dynamic> j) => _Data(
        ready: (j['ready'] as bool?) ?? true,
        warning: j['warning'] as String?,
        batches: [for (final b in (j['batches'] as List? ?? const [])) _BatchLite.fromJson(Map<String, dynamic>.from(b as Map))],
        quizzes: [for (final q in (j['quizzes'] as List? ?? const [])) _Published.fromJson(Map<String, dynamic>.from(q as Map))],
        rows: [for (final r in (j['rows'] as List? ?? const [])) TutorQuizOverviewRow.fromJson(Map<String, dynamic>.from(r as Map))],
      );
}

class _RosterStudent {
  final String id;
  final String name;
  const _RosterStudent(this.id, this.name);
}

_Status _statusOf(TutorQuizOverviewRow r, _Published q, int now) => r.submittedAt != null
    ? (r.timedOut ? _Status.timedOut : _Status.done)
    : r.startedAt != null
        ? (_ms(r.startedAt) + q.durationMinutes * 60000 < now ? _Status.expired : _Status.inProgress)
        : _Status.pending;

class _Summary {
  final int total, done, timedOut, inProgress, pending;
  final int? avg;
  const _Summary({required this.total, required this.done, required this.timedOut, required this.inProgress, required this.pending, required this.avg});
}

_Summary _summary(List<TutorQuizOverviewRow> rows, _Published q, int now) {
  final st = rows.map((r) => _statusOf(r, q, now)).toList();
  final done = rows.where((r) => r.submittedAt != null).toList();
  final avg = done.isNotEmpty && q.maxScore != 0 ? ((done.fold<double>(0, (s, r) => s + (r.score ?? 0)) / done.length / q.maxScore) * 100).round() : null;
  return _Summary(
    total: rows.length,
    done: done.length,
    timedOut: st.where((s) => s == _Status.timedOut || s == _Status.expired).length,
    inProgress: st.where((s) => s == _Status.inProgress).length,
    pending: st.where((s) => s == _Status.pending).length,
    avg: avg,
  );
}

class TutorQuizBuilderScreen extends HookConsumerWidget {
  const TutorQuizBuilderScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final profile = ref.watch(profileProvider)!;
    final uid = profile.id;
    final tab = useState(_Tab.create);
    final draftKey = _draftKeyFor(uid);

    // ---------- Create ----------
    final title = useState('');
    final description = useState('');
    final duration = useState('15');
    final rawText = useState('');
    final questions = useState<List<_Q>>(const []);
    final showPaste = useState(true);
    final hydrated = useRef(false);

    useEffect(() {
      Storage.getJSON<Map<String, dynamic>?>(draftKey, null).then((d) {
        if (!context.mounted) return;
        if (d != null) {
          title.value = (d['title'] as String?) ?? '';
          description.value = (d['description'] as String?) ?? '';
          duration.value = (d['duration'] as String?) ?? '15';
          rawText.value = (d['rawText'] as String?) ?? '';
          final qs = d['questions'];
          if (qs is List && qs.isNotEmpty) {
            final restored = [for (final q in qs) if (q is Map) _Q.fromJson(Map<String, dynamic>.from(q))];
            if (restored.isNotEmpty) {
              questions.value = restored;
              showPaste.value = false;
            }
          }
        }
        hydrated.value = true;
      });
      return null;
    }, const []);
    // Draft autosave, debounced: encoding every question on each keystroke stutters on Go phones. Flushed on unmount.
    final pendingDraft = useRef<Map<String, dynamic>?>(null);
    final draftTimer = useRef<Timer?>(null);
    useEffect(() {
      if (hydrated.value) {
        pendingDraft.value = {'title': title.value, 'description': description.value, 'duration': duration.value, 'rawText': rawText.value, 'questions': [for (final q in questions.value) q.toJson()]};
        draftTimer.value?.cancel();
        draftTimer.value = Timer(const Duration(milliseconds: 400), () {
          final d = pendingDraft.value;
          pendingDraft.value = null;
          if (d != null) Storage.setJSON(draftKey, d);
        });
      }
      return null;
    }, [title.value, description.value, duration.value, rawText.value, questions.value]);
    useEffect(() => () {
          draftTimer.value?.cancel();
          final d = pendingDraft.value;
          if (d != null) Storage.setJSON(draftKey, d);
        }, const []);
    final editorCache = useRowCache();

    final maxScore = useMemoized(() => questions.value.fold<int>(0, (s, q) => s + (q.points == 0 ? 1 : q.points)), [questions.value]);
    final missingAnswer = useMemoized(() => questions.value.where((q) => q.correctIndex < 0 || q.correctIndex >= q.options.length || q.options[q.correctIndex].trim().isEmpty).length, [questions.value]);
    void update(String id, _Q Function(_Q q) fn) => questions.value = [for (final q in questions.value) q.id == id ? fn(q) : q];

    Future<void> clearAllQuestions() async {
      if (questions.value.isEmpty) return;
      final ok = await confirm(context, 'Delete all ${questions.value.length} questions?', destructive: true, confirmLabel: 'Delete all');
      if (!ok) return;
      questions.value = const [];
      showPaste.value = true;
      haptics.lightClick();
      toast.success('All questions deleted');
    }

    Future<void> autoFormat() async {
      final result = await _parseQuizOffThread(rawText.value);
      final parsed = result.questions;
      if (!context.mounted) return;
      if (parsed.isEmpty) {
        toast.error('No questions found');
        return;
      }
      questions.value = [...questions.value, ...parsed.map(_Q.fromParsed)];
      rawText.value = '';
      showPaste.value = false;
      haptics.successPattern();
      final needKey = parsed.where((p) => p.correctIndex < 0).length;
      toast.success('${parsed.length} questions formatted${needKey > 0 ? ' · $needKey missing answers' : ''}');
      if (result.trimmed > 0) toast.info('Max $kMaxQuizOptions options per question', '${result.trimmed} question${result.trimmed == 1 ? '' : 's'} had extra options removed — check the answers.');
    }

    bool validate() {
      if (title.value.trim().isEmpty) {
        toast.error('Enter test title');
        return false;
      }
      if (questions.value.isEmpty) {
        toast.error('Add questions');
        return false;
      }
      final minutes = int.tryParse(duration.value.trim());
      if (minutes == null || !(minutes >= 1 && minutes <= 180)) {
        toast.error('Time limit: 1–180 min');
        return false;
      }
      for (var i = 0; i < questions.value.length; i++) {
        final q = questions.value[i];
        if (q.prompt.trim().isEmpty) {
          toast.error('Q${i + 1}: question empty');
          return false;
        }
        if (q.options.where((o) => o.trim().isNotEmpty).length < 2) {
          toast.error('Q${i + 1}: needs 2+ options');
          return false;
        }
        if (q.correctIndex < 0 || q.correctIndex >= q.options.length || q.options[q.correctIndex].trim().isEmpty) {
          toast.error('Q${i + 1}: select answer');
          return false;
        }
      }
      return true;
    }

    // ---------- Assign ----------
    final assignBatch = useState('');

    final data = useAsyncData<_Data>(
      () async {
        final links = await tutorBatchLinkRows(uid);
        final ids = links.map((l) => l['batch_id'] as String).toList();
        if (ids.isEmpty) return const _Data(ready: true, batches: [], quizzes: [], rows: []);
        final batchesF = supabase.from('batches').select('id, name, subject').inFilter('id', ids).eq('is_active', true).order('name', ascending: true);
        List<Map<String, dynamic>>? quizzes;
        try {
          quizzes = await supabase.from('quizzes').select('id, title, batch_id, max_score, created_at, duration_minutes, student_ids, created_by').inFilter('batch_id', ids).order('created_at', ascending: false).limit(40);
        } catch (_) {
          quizzes = null;
        }
        final batches = (await batchesF).map(_BatchLite.fromJson).toList();
        if (quizzes == null) {
          return _Data(ready: false, warning: 'Online tests need the database update 20260914_quiz_assign_timer.sql. Ask the admin to apply it.', batches: batches, quizzes: const [], rows: const []);
        }
        final qIds = quizzes.map((q) => q['id'] as String).toList();
        var rows = <TutorQuizOverviewRow>[];
        var rErr = false;
        if (qIds.isNotEmpty) {
          try {
            final r = await supabase.rpc('tutor_quiz_overview', params: {'p_quiz_ids': qIds});
            rows = [for (final x in (r as List? ?? const [])) TutorQuizOverviewRow.fromJson(Map<String, dynamic>.from(x as Map))];
          } catch (_) {
            rErr = true;
          }
        }
        return _Data(
          ready: true,
          warning: rErr ? 'Attempt tracking needs the database update 20260914_quiz_assign_timer.sql.' : null,
          batches: batches,
          quizzes: quizzes.map(_Published.fromJson).toList(),
          rows: rows,
        );
      },
      cacheKey: 'tutor-quizzes-v2:$uid',
      keys: [uid],
      encode: (d) => d.toJson(),
      decode: (j) => _Data.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    useEffect(() {
      final first = data.data?.batches.firstOrNull;
      if (assignBatch.value.isEmpty && first != null) assignBatch.value = first.id;
      return null;
    }, [data.data, assignBatch.value]);

    String batchName(String id) => data.data?.batches.where((b) => b.id == id).firstOrNull?.name ?? 'Batch';

    Future<bool> createTest(_BatchLite batch, List<String>? ids) async {
      final minutes = int.parse(duration.value.trim());
      final who = ids != null ? '${ids.length} student${ids.length == 1 ? '' : 's'}' : batch.name;
      if (!await confirm(context, 'Assign "${title.value.trim()}" to $who?', title: 'Assign Test', confirmLabel: 'Assign')) return false;
      try {
        final payload = [
          for (final q in questions.value)
            () {
              final kept = [for (var i = 0; i < q.options.length; i++) (o: q.options[i].trim(), i: i)].where((x) => x.o.isNotEmpty).toList();
              final expl = q.explanation?.trim();
              return {
                'prompt': q.prompt.trim(),
                'options': kept.map((x) => x.o).toList(),
                'correctIndex': kept.indexWhere((x) => x.i == q.correctIndex),
                'points': q.points == 0 ? 1 : q.points,
                if (expl != null && expl.isNotEmpty) 'explanation': expl,
              };
            }(),
        ];
        final created = await supabase.from('quizzes').insert({
          'batch_id': batch.id,
          'title': title.value.trim(),
          'description': description.value.trim().isEmpty ? null : description.value.trim(),
          'questions': payload,
          'duration_minutes': minutes,
          'created_by': uid,
          'student_ids': ids,
        }).select('id').single();
        final body = {
          'title': 'New test: ${title.value.trim()}',
          'message': '${questions.value.length} Qs · $minutes min · $maxScore pts',
          'type': 'test',
          'priority': 'high',
          'relatedId': created['id'],
          'link': '/student/quizzes/${created['id']}',
        };
        // One bulk call (identical message): the route merges targets and rate-limits per call.
        try {
          if (ids != null) {
            await notifyStudents(ids, body);
          } else {
            await api<Object?>('/api/notifications/send', body: {...body, 'recipients': 'batch:${batch.id}'});
          }
        } catch (_) {
          // The test is created; a failed alert must not report the assign as failed.
        }
        haptics.successPattern();
        toast.success('Test assigned');
        title.value = '';
        description.value = '';
        rawText.value = '';
        questions.value = const [];
        showPaste.value = true;
        await Storage.remove(draftKey);
        tab.value = _Tab.tests;
        await data.refetch();
        return true;
      } catch (e) {
        final msg = errorMessage(e, '');
        toast.error(msg.isEmpty ? 'Could not create test' : msg);
        return false;
      }
    }

    Future<void> openAssignSheet() => showAppSheet<void>(
          context,
          title: 'Assign',
          subtitle: '${title.value.trim().isEmpty ? 'Untitled' : title.value.trim()} · ${questions.value.length} Qs · ${duration.value} min',
          scroll: false,
          builder: (_) => _AssignSheet(
            batches: data.data?.batches ?? const [],
            initialBatch: assignBatch.value,
            onBatchChanged: (v) => assignBatch.value = v,
            onCreate: createTest,
          ),
        );

    // ---------- Tests ----------
    final now = useMemoized(() => DateTime.now().millisecondsSinceEpoch, [data.data]);
    final rowsByQuiz = useMemoized(() {
      final m = <String, List<TutorQuizOverviewRow>>{};
      for (final r in data.data?.rows ?? const <TutorQuizOverviewRow>[]) {
        (m[r.quizId] ??= []).add(r);
      }
      return m;
    }, [data.data]);
    List<TutorQuizOverviewRow> rowsFor(_Published q) => rowsByQuiz[q.id] ?? const [];
    final quizRows = useWindowed(data.data?.quizzes ?? const <_Published>[]);

    /// Resolves true when deleted (the detail sheet closes only then, like RN's setDetail(null)).
    Future<bool> removeQuiz(_Published q) async {
      if (!await confirm(context, 'Delete "${q.title}"?', destructive: true, confirmLabel: 'Delete')) return false;
      try {
        // RLS filters rows the caller did not create, so a plain delete reports success while the quiz stays.
        final gone = await supabase.from('quizzes').delete().eq('id', q.id).select('id');
        if (gone.isEmpty) {
          toast.error('Only the tutor who created this test can delete it');
          return false;
        }
      } catch (e) {
        toast.error(errorMessage(e));
        return false;
      }
      toast.success('Test deleted');
      await data.refetch();
      return true;
    }

    Future<void> openQuestionBank() => showQuestionBankSheet(
          context,
          existingPrompts: [for (final q in questions.value) q.prompt],
          onAdd: (picked) {
            questions.value = [...questions.value, ...picked.map(_Q.fromParsed)];
            showPaste.value = false;
            haptics.successPattern();
            toast.success('${picked.length} question${picked.length == 1 ? '' : 's'} added from bank');
          },
        );

    Future<void> openDetailSheet(_Published q) => showAppSheet<void>(
          context,
          title: q.title,
          subtitle: '${batchName(q.batchId)} · ${q.durationMinutes}m · ${q.maxScore} pts',
          scroll: false,
          builder: (_) => _DetailSheet(quiz: q, rows: rowsFor(q), canDelete: q.createdBy == null || q.createdBy == uid, onDelete: () => removeQuiz(q)),
        );

    // ---------- UI ----------
    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, 'Quiz Builder'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            Container(
              padding: const EdgeInsets.all(Spacing.lg),
              decoration: BoxDecoration(
                color: isDark ? c.card : Palette.violet[50],
                border: Border.all(color: isDark ? c.cardBorder : Palette.violet[100]!),
                borderRadius: BorderRadius.circular(Radii.xxl),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                spacing: Spacing.sm,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        AppText('Quiz Builder', variant: TextVariant.title),
                        AppText('Create & assign timed tests', variant: TextVariant.caption, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(139, 92, 246, 0.2) : Palette.white, borderRadius: BorderRadius.circular(Radii.lg)),
                    child: Center(child: Icon(LucideIcons.listChecks, size: 20, color: Palette.violet[600])),
                  ),
                ],
              ),
            ),
            Segmented<_Tab>(
              value: tab.value,
              onChanged: (v) => tab.value = v,
              options: [const SegmentOption(value: _Tab.create, label: 'Create'), SegmentOption(value: _Tab.tests, label: 'My Tests', count: data.data?.quizzes.length)],
            ),
            if (tab.value == _Tab.create) ...[
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    const CardHeader(title: 'Details'),
                    AppInput(placeholder: 'Test title', value: title.value, onChanged: (v) => title.value = v),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: Spacing.sm,
                      children: [
                        Expanded(flex: 2, child: AppInput(placeholder: 'Notes (optional)', value: description.value, onChanged: (v) => description.value = v)),
                        Expanded(
                          child: AppInput(
                            placeholder: '15',
                            keyboardType: TextInputType.number,
                            value: duration.value,
                            onChanged: (v) => duration.value = v,
                            left: Icon(LucideIcons.timer, size: 16, color: c.mutedForeground),
                            right: const AppText('min', variant: TextVariant.small, tone: TextTone.muted),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.md,
                  children: [
                    CardHeader(
                      title: 'Questions',
                      subtitle: questions.value.isNotEmpty ? '${questions.value.length} Qs · $maxScore pts' : null,
                      // Icon buttons: two labelled buttons overflowed this header at 320 dp / 1.6x text.
                      right: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: Spacing.xs,
                        children: [
                          if (questions.value.isNotEmpty)
                            AppIconButton(label: 'Delete all questions', size: 40, onPressed: clearAllQuestions, icon: Icon(LucideIcons.trash2, size: 17, color: c.destructive)),
                          AppIconButton(
                            label: showPaste.value ? 'Hide paste box' : 'Paste questions',
                            size: 40,
                            onPressed: () => showPaste.value = !showPaste.value,
                            icon: Icon(showPaste.value ? LucideIcons.chevronUp : LucideIcons.clipboardPaste, size: 17, color: Palette.violet[600]),
                          ),
                        ],
                      ),
                    ),
                    if (showPaste.value || questions.value.isEmpty)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.sm,
                        children: [
                          AppInput(placeholder: _placeholder, value: rawText.value, onChanged: (v) => rawText.value = v, multiline: true, minLines: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: Spacing.sm,
                            children: [
                              Expanded(
                                child: AppButton(title: 'Format', onPressed: autoFormat, disabled: rawText.value.trim().isEmpty, icon: const Icon(LucideIcons.wandSparkles, size: 16, color: Palette.white), color: Palette.violet[600]),
                              ),
                              if (rawText.value.trim().isNotEmpty)
                                AppButton(title: 'Clear', variant: ButtonVariant.outline, onPressed: () => rawText.value = '', icon: Icon(LucideIcons.x, size: 15, color: c.foreground)),
                            ],
                          ),
                        ],
                      ),
                    if (missingAnswer > 0)
                      Container(
                        padding: const EdgeInsets.all(Spacing.sm),
                        decoration: BoxDecoration(
                          color: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : Palette.amber[50],
                          border: Border.all(color: Palette.amber[300]!),
                          borderRadius: BorderRadius.circular(Radii.md),
                        ),
                        child: Row(
                          spacing: Spacing.sm,
                          children: [
                            Icon(LucideIcons.triangleAlert, size: 15, color: Palette.amber[600]),
                            Expanded(child: AppText('$missingAnswer question${missingAnswer == 1 ? '' : 's'} missing answer', variant: TextVariant.small, color: isDark ? Palette.amber[300] : Palette.amber[700])),
                          ],
                        ),
                      ),
                    for (var i = 0; i < questions.value.length; i++)
                      // Identity-cached: typing in one question leaves the other editors untouched. Capture the id, not the
                      // index — a cached closure must still point at the right question after a removal above it.
                      editorCache(questions.value[i].id, [i, questions.value[i]], () {
                        final id = questions.value[i].id;
                        return _QuestionEditor(
                          key: ValueKey(id),
                          index: i,
                          q: questions.value[i],
                          onUpdate: (fn) => update(id, fn),
                          onRemove: () => questions.value = questions.value.where((x) => x.id != id).toList(),
                        );
                      }),
                    AppButton(
                      title: 'Add question',
                      variant: ButtonVariant.outline,
                      onPressed: () {
                        questions.value = [...questions.value, _Q.blank()];
                        showPaste.value = false;
                      },
                      icon: Icon(LucideIcons.plus, size: 16, color: c.foreground),
                    ),
                    // Bank reads the quizzes table: hidden until it exists (same gate as publishing).
                    if (data.data?.ready ?? false)
                      AppButton(
                        title: 'Add from question bank',
                        variant: ButtonVariant.outline,
                        onPressed: openQuestionBank,
                        icon: Icon(LucideIcons.libraryBig, size: 16, color: c.foreground),
                      ),
                  ],
                ),
              ),
              AppButton(
                title: 'Create Test',
                size: ButtonSize.lg,
                onPressed: () {
                  if (validate()) openAssignSheet();
                },
                disabled: questions.value.isEmpty || !(data.data?.ready ?? false) || (data.data?.batches.isEmpty ?? true),
                icon: const Icon(LucideIcons.send, size: 18, color: Palette.white),
                color: Palette.violet[600],
              ),
              if (data.data?.warning case final w?) AppText(w, variant: TextVariant.small, color: Palette.amber[600], textAlign: TextAlign.center),
              if (data.data != null && (data.data?.batches ?? const []).isEmpty) const AppText('No active batches found', variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
            ] else ...[
              if (data.data?.warning case final w?) AppText(w, variant: TextVariant.small, color: Palette.amber[600]),
              if (data.loading && data.data == null)
                const SkeletonList(count: 3)
              else if (data.data == null || (data.data?.quizzes ?? const []).isEmpty)
                EmptyState(title: 'No tests yet', description: 'Created tests will appear here.', icon: Icon(LucideIcons.listChecks, size: 26, color: c.mutedForeground))
              else ...[
                for (final q in quizRows.visible)
                  Builder(
                    key: ValueKey(q.id),
                    builder: (context) {
                      final s = _summary(rowsFor(q), q, now);
                      return RepaintBoundary(
                        child: Tap(
                        onTap: () => openDetailSheet(q),
                        child: Container(
                          padding: const EdgeInsets.all(Spacing.md),
                          decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.xl)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: Spacing.sm,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                spacing: Spacing.sm,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      spacing: 3,
                                      children: [
                                        AppText(q.title, variant: TextVariant.subheading, maxLines: 1),
                                        AppText('${batchName(q.batchId)} · ${_fmtDate(q.createdAt)} · ${q.durationMinutes}m · ${q.maxScore} pts', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text.rich(TextSpan(children: [
                                        TextSpan(text: '${s.done}', style: textStyleFor(TextVariant.heading, c).copyWith(color: Palette.violet[600])),
                                        TextSpan(text: '/${s.total}', style: textStyleFor(TextVariant.caption, c, TextTone.muted)),
                                      ])),
                                      const AppText('done', variant: TextVariant.small, tone: TextTone.muted),
                                    ],
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (s.avg != null) AppBadge(label: 'Avg ${s.avg}%', tone: s.avg! >= 40 ? BadgeTone.success : BadgeTone.destructive),
                                  if (s.inProgress > 0) AppBadge(label: '${s.inProgress} active', tone: BadgeTone.warning, icon: Icon(LucideIcons.clock, size: 11, color: Palette.amber[600])),
                                  if (s.timedOut > 0) AppBadge(label: '${s.timedOut} time ended', tone: BadgeTone.destructive),
                                  if (s.pending > 0)
                                    AppBadge(label: '${s.pending} pending', tone: BadgeTone.neutral, icon: Icon(LucideIcons.users, size: 11, color: c.mutedForeground))
                                  else
                                    const AppBadge(label: 'Done', tone: BadgeTone.success),
                                ],
                              ),
                            ],
                          ),
                        ),
                        ),
                      );
                    },
                  ),
                ShowMore(remaining: quizRows.remaining, pageSize: quizRows.pageSize, onTap: quizRows.showMore),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _QuestionEditor extends ConsumerWidget {
  final int index;
  final _Q q;
  final void Function(_Q Function(_Q)) onUpdate;
  final VoidCallback onRemove;
  const _QuestionEditor({super.key, required this.index, required this.q, required this.onUpdate, required this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: q.correctIndex < 0 ? Palette.amber[400]! : c.border),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              AppText('Q${index + 1}', variant: TextVariant.label, color: Palette.violet[600]),
              Row(
                spacing: Spacing.sm,
                children: [
                  SizedBox(
                    width: 84,
                    child: AppInput(
                      keyboardType: TextInputType.number,
                      value: '${q.points}',
                      onChanged: (v) => onUpdate((x) => x.copyWith(points: max(1, int.tryParse(v) ?? 1))),
                      right: const AppText('pts', variant: TextVariant.small, tone: TextTone.muted),
                    ),
                  ),
                  AppIconButton(label: 'Remove', size: 36, onPressed: onRemove, icon: Icon(LucideIcons.trash2, size: 16, color: c.destructive)),
                ],
              ),
            ],
          ),
          AppInput(placeholder: 'Question', value: q.prompt, onChanged: (v) => onUpdate((x) => x.copyWith(prompt: v)), multiline: true),
          for (var oi = 0; oi < q.options.length; oi++)
            Builder(builder: (_) {
              final correct = q.correctIndex == oi;
              return Row(
                spacing: Spacing.sm,
                children: [
                  Tap(
                    semanticsLabel: 'Option ${optionLetter(oi)}',
                    onTap: () {
                      haptics.selection();
                      onUpdate((x) => x.copyWith(correctIndex: oi));
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: correct ? Palette.emerald[600] : c.card,
                        border: Border.all(color: correct ? Palette.emerald[600]! : c.inputBorder, width: 2),
                      ),
                      child: Center(child: correct ? const Icon(LucideIcons.circleCheck, size: 16, color: Palette.white) : AppText(optionLetter(oi), variant: TextVariant.label)),
                    ),
                  ),
                  Expanded(
                    child: AppInput(
                      placeholder: 'Option ${optionLetter(oi)}',
                      value: q.options[oi],
                      onChanged: (v) => onUpdate((x) => x.copyWith(options: [for (var k = 0; k < x.options.length; k++) k == oi ? v : x.options[k]])),
                    ),
                  ),
                  if (q.options.length > 2)
                    AppIconButton(
                      label: 'Remove',
                      size: 36,
                      onPressed: () => onUpdate((x) => x.copyWith(
                            options: [for (var k = 0; k < x.options.length; k++) if (k != oi) x.options[k]],
                            correctIndex: x.correctIndex == oi ? -1 : x.correctIndex > oi ? x.correctIndex - 1 : x.correctIndex,
                          )),
                      icon: Icon(LucideIcons.x, size: 14, color: c.mutedForeground),
                    ),
                ],
              );
            }),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              AppText(q.correctIndex >= 0 && q.correctIndex < q.options.length ? 'Ans: ${optionLetter(q.correctIndex)}' : 'Select answer', variant: TextVariant.small, tone: TextTone.muted),
              if (q.options.length < kMaxQuizOptions)
                AppButton(title: 'Add option', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => onUpdate((x) => x.options.length >= kMaxQuizOptions ? x : x.copyWith(options: [...x.options, ''])), icon: Icon(LucideIcons.plus, size: 14, color: c.foreground)),
            ],
          ),
          AppInput(placeholder: 'Explanation (optional)', value: q.explanation ?? '', onChanged: (v) => onUpdate((x) => x.copyWith(explanation: v))),
        ],
      ),
    );
  }
}

/// Assign sheet: batch / all-or-selected students + roster (RN `quiz-roster:<batch>` cache).
class _AssignSheet extends HookConsumerWidget {
  final List<_BatchLite> batches;
  final String initialBatch;
  final ValueChanged<String> onBatchChanged;
  final Future<bool> Function(_BatchLite batch, List<String>? ids) onCreate;
  const _AssignSheet({required this.batches, required this.initialBatch, required this.onBatchChanged, required this.onCreate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final target = useState(_Target.batch);
    final assignBatch = useState(initialBatch);
    final selected = useState<List<String>>(const []);
    final creating = useState(false);

    useEffect(() {
      selected.value = const [];
      return null;
    }, [assignBatch.value]);

    final roster = useAsyncData<List<_RosterStudent>>(
      () async {
        final enr = await supabase.from('enrollments').select('student_id').eq('batch_id', assignBatch.value).eq('is_active', true);
        final ids = enr.map((e) => e['student_id'] as String).toList();
        if (ids.isEmpty) return [];
        final profs = await supabase.from('profiles').select('id, full_name, email').inFilter('id', ids).order('full_name', ascending: true);
        return [for (final p in profs) _RosterStudent(p['id'] as String, (p['full_name'] as String?) ?? (p['email'] as String?) ?? '')];
      },
      cacheKey: 'quiz-roster:${assignBatch.value}',
      refetchOnFocus: false,
      keys: [assignBatch.value],
      enabled: assignBatch.value.isNotEmpty,
      encode: (l) => [for (final s in l) {'id': s.id, 'name': s.name}],
      decode: (j) => [for (final s in (j as List)) _RosterStudent((s as Map)['id'] as String, (s['name'] as String?) ?? '')],
    );

    Future<void> create() async {
      final batch = batches.where((b) => b.id == assignBatch.value).firstOrNull;
      if (batch == null) {
        toast.error('Select batch');
        return;
      }
      final ids = target.value == _Target.students ? selected.value : null;
      if (ids != null && ids.isEmpty) {
        toast.error('Pick students');
        return;
      }
      creating.value = true;
      try {
        final ok = await onCreate(batch, ids);
        if (ok && context.mounted) Navigator.of(context).pop();
      } finally {
        if (context.mounted) creating.value = false;
      }
    }

    final rosterList = roster.data;
    final rowCache = useRowCache();

    return PopScope(
      canPop: !creating.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  AppSelect<String>(
                    label: 'Batch',
                    value: assignBatch.value,
                    options: [for (final b in batches) SelectOption(value: b.id, label: '${b.name} · ${b.subject}')],
                    onChanged: (v) {
                      assignBatch.value = v;
                      onBatchChanged(v);
                    },
                  ),
                  Segmented<_Target>(
                    value: target.value,
                    onChanged: (v) => target.value = v,
                    options: [const SegmentOption(value: _Target.batch, label: 'All students'), SegmentOption(value: _Target.students, label: 'Selected', count: selected.value.isEmpty ? null : selected.value.length)],
                  ),
                  if (target.value == _Target.students)
                    if (roster.loading && rosterList == null)
                      const SkeletonList(count: 3)
                    else if (rosterList == null || rosterList.isEmpty)
                      const AppText('No students found.', variant: TextVariant.caption, tone: TextTone.muted)
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: Spacing.xs,
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: AppButton(
                              title: selected.value.length == rosterList.length ? 'Clear all' : 'Select all',
                              size: ButtonSize.sm,
                              variant: ButtonVariant.ghost,
                              onPressed: () => selected.value = selected.value.length == rosterList.length ? const [] : rosterList.map((s) => s.id).toList(),
                            ),
                          ),
                          for (final s in rosterList)
                            rowCache(s.id, [s, selected.value.contains(s.id), isDark, c], () {
                              final on = selected.value.contains(s.id);
                              return Semantics(
                                key: ValueKey(s.id),
                                checked: on,
                                child: Tap(
                                  onTap: () {
                                    haptics.selection();
                                    selected.value = on ? selected.value.where((x) => x != s.id).toList() : [...selected.value, s.id];
                                  },
                                  haptic: false,
                                  child: Container(
                                    constraints: const BoxConstraints(minHeight: 48),
                                    padding: const EdgeInsets.all(Spacing.sm),
                                    decoration: BoxDecoration(
                                      color: on ? (isDark ? const Color.fromRGBO(139, 92, 246, 0.18) : Palette.violet[50]) : c.surface,
                                      border: Border.all(color: on ? Palette.violet[500]! : c.border),
                                      borderRadius: BorderRadius.circular(Radii.md),
                                    ),
                                    child: Row(
                                      spacing: Spacing.sm,
                                      children: [
                                        Container(
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            color: on ? Palette.violet[600] : Colors.transparent,
                                            border: Border.all(color: on ? Palette.violet[600]! : c.inputBorder, width: 2),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: on ? const Icon(LucideIcons.circleCheck, size: 14, color: Palette.white) : null,
                                        ),
                                        Expanded(child: AppText(s.name, maxLines: 1)),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                        ],
                      ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: AppButton(
              title: creating.value ? 'Assigning…' : 'Assign',
              onPressed: create,
              loading: creating.value,
              disabled: creating.value,
              icon: const Icon(LucideIcons.send, size: 16, color: Palette.white),
              color: Palette.violet[600],
              fullWidth: true,
            ),
          ),
        ],
      ),
    );
  }
}

/// Results sheet with live countdowns (1s tick while open).
class _DetailSheet extends HookConsumerWidget {
  final _Published quiz;
  final List<TutorQuizOverviewRow> rows;
  final Future<bool> Function() onDelete;
  final bool canDelete;
  const _DetailSheet({required this.quiz, required this.rows, required this.canDelete, required this.onDelete});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final now = useState(DateTime.now().millisecondsSinceEpoch);
    // 1 Hz tick, but the sheet only rebuilds when a row's status actually flips (active → time ended);
    // the per-row "Xm left" badge keeps its own ticker.
    useEffect(() {
      final t = Timer.periodic(const Duration(seconds: 1), (_) {
        final n = DateTime.now().millisecondsSinceEpoch;
        if (rows.any((r) => _statusOf(r, quiz, n) != _statusOf(r, quiz, now.value))) now.value = n;
      });
      return t.cancel;
    }, [rows, quiz]);

    final detailRows = useMemoized(() => [for (final r in rows) (row: r, status: _statusOf(r, quiz, now.value))], [rows, quiz, now.value]);
    final s = _summary(rows, quiz, now.value);
    final done = detailRows.where((r) => r.status == _Status.done || r.status == _Status.timedOut).toList();
    final live = detailRows.where((r) => r.status == _Status.inProgress || r.status == _Status.expired).toList();
    final pending = detailRows.where((r) => r.status == _Status.pending).toList();

    Future<void> remindPending() async {
      if (pending.isEmpty) return;
      try {
        await notifyStudents([for (final r in pending) r.row.studentId], {
          'title': 'Reminder: ${quiz.title}',
          'message': 'Please attempt "${quiz.title}" · ${quiz.durationMinutes}m · ${quiz.maxScore} pts',
          'type': 'test',
          'priority': 'high',
          'relatedId': quiz.id,
          'link': '/student/quizzes/${quiz.id}',
        });
        toast.success('Reminded ${pending.length} student${pending.length == 1 ? '' : 's'}');
      } catch (e) {
        toast.error('Could not send reminders', errorMessage(e));
      }
    }

    Future<void> shareResults() async {
      const label = {_Status.done: 'Submitted', _Status.timedOut: 'Time ended', _Status.expired: 'Time ended', _Status.inProgress: 'In progress', _Status.pending: 'Not attempted'};
      final csv = toCsv(
        ['Student', 'Score', 'Max Score', 'Percentage', 'Status'],
        [
          for (final r in detailRows)
            [
              r.row.studentName,
              r.row.score ?? '',
              quiz.maxScore,
              r.row.score != null && quiz.maxScore != 0 ? '${((r.row.score! / quiz.maxScore) * 100).round()}%' : '',
              label[r.status]!,
            ],
        ],
      );
      await shareTextFile(csv, '${quiz.title}-results.csv', 'text/csv');
    }

    Widget? statusBadge(_Status st, TutorQuizOverviewRow r) {
      if (st == _Status.done || st == _Status.timedOut) return null;
      if (st == _Status.expired) return const AppBadge(label: 'Time ended', tone: BadgeTone.destructive);
      if (st == _Status.inProgress) return _MinutesLeft(endsAt: _ms(r.startedAt) + quiz.durationMinutes * 60000);
      return const AppBadge(label: 'Pending', tone: BadgeTone.neutral);
    }

    Widget sectionTitle(String label, int n, Color color) => Padding(
          padding: const EdgeInsets.only(top: Spacing.sm),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              AppText(label.toUpperCase(), variant: TextVariant.small, color: color, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1)),
              AppBadge(label: '$n', tone: BadgeTone.neutral),
            ],
          ),
        );

    Widget renderRow(({TutorQuizOverviewRow row, _Status status}) r) {
      final row = r.row;
      final pct = row.score != null && quiz.maxScore != 0 ? ((row.score! / quiz.maxScore) * 100).round() : null;
      return Container(
        key: ValueKey(row.studentId),
        padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  AppText(row.studentName, variant: TextVariant.label, maxLines: 1),
                  if (row.submittedAt != null)
                    AppText('${row.timedOut ? 'Time ended ' : 'Submitted '}${_fmtTime(row.submittedAt!)}', variant: TextVariant.small, tone: TextTone.muted)
                  else if (row.startedAt != null)
                    AppText('Started ${_fmtTime(row.startedAt!)}', variant: TextVariant.small, tone: TextTone.muted),
                ],
              ),
            ),
            if (row.submittedAt != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: 2,
                children: [
                  AppText('${_n(row.score)}/${quiz.maxScore}', variant: TextVariant.subheading, color: (pct ?? 0) >= 40 ? Palette.emerald[600] : Palette.rose[600]),
                  if (row.timedOut) const AppBadge(label: 'Time ended', tone: BadgeTone.destructive) else AppText('$pct%', variant: TextVariant.small, tone: TextTone.muted),
                ],
              )
            else
              ?statusBadge(r.status, row),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.xs,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: Row(
                    spacing: Spacing.xs,
                    children: [
                      for (final t in [(v: '${s.done}/${s.total}', l: 'Done'), (v: s.avg == null ? '—' : '${s.avg}%', l: 'Average'), (v: '${s.timedOut}', l: 'Timed out'), (v: '${s.pending}', l: 'Pending')])
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(Spacing.sm),
                            decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.border), borderRadius: BorderRadius.circular(Radii.md)),
                            child: Column(
                              children: [
                                FittedBox(fit: BoxFit.scaleDown, child: AppText(t.v, variant: TextVariant.heading, maxLines: 1)),
                                AppText(t.l, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (detailRows.isEmpty) const AppText('No students assigned.', variant: TextVariant.caption, tone: TextTone.muted),
                if (done.isNotEmpty) sectionTitle('Submitted', done.length, Palette.emerald[600]!),
                ...done.map(renderRow),
                if (live.isNotEmpty) sectionTitle('Active', live.length, Palette.amber[600]!),
                ...live.map(renderRow),
                if (pending.isNotEmpty) sectionTitle('Pending', pending.length, c.mutedForeground),
                ...pending.map(renderRow),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.md),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppButton(title: 'CSV', variant: ButtonVariant.outline, onPressed: shareResults, disabled: detailRows.isEmpty, icon: Icon(LucideIcons.download, size: 16, color: c.foreground))),
              Expanded(child: AppButton(title: 'Remind', variant: ButtonVariant.outline, onPressed: remindPending, disabled: pending.isEmpty, icon: Icon(LucideIcons.bellRing, size: 16, color: c.foreground))),
              if (canDelete)
                Expanded(
                  child: AppButton(
                    title: 'Delete',
                    variant: ButtonVariant.destructive,
                    onPressed: () async {
                      if (await onDelete() && context.mounted) Navigator.of(context).pop();
                    },
                    icon: const Icon(LucideIcons.trash2, size: 16, color: Palette.white),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Countdown badge for an in-progress attempt: rebuilds only itself, and only when the minute changes.
class _MinutesLeft extends HookWidget {
  final int endsAt;
  const _MinutesLeft({required this.endsAt});

  @override
  Widget build(BuildContext context) {
    int left() => max(0, ((endsAt - DateTime.now().millisecondsSinceEpoch) / 60000).ceil());
    final mins = useState(left());
    useEffect(() {
      final t = Timer.periodic(const Duration(seconds: 1), (_) {
        final m = left();
        if (m != mins.value) mins.value = m;
      });
      return t.cancel;
    }, [endsAt]);
    return AppBadge(label: '${mins.value}m left', tone: BadgeTone.warning);
  }
}

String _n(num? v) => v == null ? '' : (v == v.truncate() ? v.toInt().toString() : v.toString());
