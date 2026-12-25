import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/storage.dart';
import '../../core/supabase.dart';
import '../../lib/confirm.dart';
import '../../lib/work_done.dart';
import '../../models/work_done_entry.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'privacy_field_toggles.dart';

class WorkDoneBatchOption {
  final String id;
  final String name;
  final String subject;
  const WorkDoneBatchOption({required this.id, required this.name, required this.subject});
}

class WorkDonePersonOption {
  final String id;
  final String name;
  final String? email;
  const WorkDonePersonOption({required this.id, required this.name, this.email});
}

class WorkDoneSaveResult {
  final Map<String, dynamic> row;
  final WorkDoneBulkMode bulkMode;
  final List<int> selectedWeekdays;
  final String? existingId;
  const WorkDoneSaveResult({
    required this.row,
    required this.bulkMode,
    required this.selectedWeekdays,
    this.existingId,
  });
}

const _weekdayItems = <(int, String)>[
  (1, 'Mon'),
  (2, 'Tue'),
  (3, 'Wed'),
  (4, 'Thu'),
  (5, 'Fri'),
  (6, 'Sat'),
  (0, 'Sun'),
];

class WorkDoneEntrySheet extends HookConsumerWidget {
  final String initialDate;
  final String initialScope;
  final String? initialBatchId;
  final String? initialStudentId;
  final String currentUserId;
  final List<WorkDoneBatchOption> batches;
  final List<WorkDonePersonOption> students;
  final List<WorkDonePersonOption> tutors;
  final List<String> recentSubjects;
  final WorkDoneEntry? existingEntry;
  final Future<void> Function(WorkDoneSaveResult result) onSave;
  final Future<void> Function(String id)? onDelete;

  const WorkDoneEntrySheet({
    super.key,
    required this.initialDate,
    required this.initialScope,
    required this.initialBatchId,
    required this.initialStudentId,
    required this.currentUserId,
    required this.batches,
    required this.students,
    required this.tutors,
    required this.recentSubjects,
    this.existingEntry,
    required this.onSave,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final existing = existingEntry;

    final scope = useState(existing?.scopeType ?? initialScope);
    final batchId = useState<String?>(existing?.batchId ?? initialBatchId ?? batches.firstOrNull?.id);
    final studentId = useState<String?>(existing?.studentId ?? initialStudentId ?? students.firstOrNull?.id);
    final entryDate = useState(existing?.entryDate ?? initialDate);
    final startTime = useState(existing?.startTime ?? '');
    final endTime = useState(existing?.endTime ?? '');
    final subjectCtrl = useTextEditingController(text: existing?.subject ?? '');
    final topicCtrl = useTextEditingController(text: existing?.topic ?? '');
    final portionsCtrl = useTextEditingController(text: existing?.portionsCompleted ?? '');
    final pagesCtrl = useTextEditingController(text: existing?.pagesCompleted ?? '');
    final notesCtrl = useTextEditingController(text: existing?.notes ?? '');
    final tutorId = useState<String?>(existing?.tutorId ?? (currentUserId.isEmpty ? null : currentUserId));
    final initialPrivacy = useMemoized(() {
      if (existing != null) return WorkDonePrivacyFlags.fromEntry(existing);
      final target = initialScope == 'batch' ? initialBatchId : initialStudentId;
      final saved = Storage.getJSONSync<Map<String, dynamic>>(privacyPresetStorageKey(initialScope, target), const {});
      if (saved.isEmpty) return defaultWorkDonePrivacy;
      return WorkDonePrivacyFlags(
        showToStudent: false,
        showSubject: saved['show_subject'] is bool ? saved['show_subject'] as bool : defaultWorkDonePrivacy.showSubject,
        showTiming: saved['show_timing'] is bool ? saved['show_timing'] as bool : defaultWorkDonePrivacy.showTiming,
        showTopic: saved['show_topic'] is bool ? saved['show_topic'] as bool : defaultWorkDonePrivacy.showTopic,
        showPortions: saved['show_portions'] is bool ? saved['show_portions'] as bool : defaultWorkDonePrivacy.showPortions,
        showPages: saved['show_pages'] is bool ? saved['show_pages'] as bool : defaultWorkDonePrivacy.showPages,
        showTutor: saved['show_tutor'] is bool ? saved['show_tutor'] as bool : defaultWorkDonePrivacy.showTutor,
        showNotes: saved['show_notes'] is bool ? saved['show_notes'] as bool : defaultWorkDonePrivacy.showNotes,
      );
    }, [existing?.id, initialScope, initialBatchId, initialStudentId]);
    final privacy = useState<WorkDonePrivacyFlags>(initialPrivacy);
    final chapters = useState<List<({String id, String title})>>(const []);
    final chapterId = useState<String?>(existing?.chapterId);
    final timingSlots = useState<List<({String label, String start, String end, String? subject})>>(const []);
    final holidayNotice = useState<String?>(null);

    useEffect(() {
      if (existing != null || scope.value != 'batch' || batchId.value == null || batchId.value!.isEmpty || entryDate.value.isEmpty) {
        timingSlots.value = const [];
        holidayNotice.value = null;
        return null;
      }
      var alive = true;
      String hhmm(Object? t) {
        final s = t is String ? t : '';
        return s.length >= 5 ? s.substring(0, 5) : s;
      }

      supabase
          .from('tuition_timings')
          .select('batch_id, morning_active, morning_start_time, morning_end_time, morning_subject, evening_active, evening_start_time, evening_end_time, evening_subject, is_holiday, holiday_reason')
          .eq('date', entryDate.value)
          .or('batch_id.eq.${batchId.value!},batch_id.is.null')
          .then((rows) {
        if (!alive || !context.mounted) return;
        Map<String, dynamic>? picked;
        for (final r in rows) {
          if (r['batch_id'] == batchId.value) {
            picked = r;
            break;
          }
          picked ??= r;
        }
        if (picked == null) {
          timingSlots.value = const [];
          holidayNotice.value = null;
          return;
        }
        if (picked['is_holiday'] == true) {
          timingSlots.value = const [];
          final reason = picked['holiday_reason'] as String?;
          holidayNotice.value = (reason != null && reason.isNotEmpty) ? 'Holiday: $reason' : 'Marked as a holiday in Timings';
          return;
        }
        holidayNotice.value = null;
        final slots = <({String label, String start, String end, String? subject})>[];
        if (picked['morning_active'] == true && picked['morning_start_time'] != null && picked['morning_end_time'] != null) {
          final s = hhmm(picked['morning_start_time']);
          final e = hhmm(picked['morning_end_time']);
          slots.add((label: 'Morning $s–$e', start: s, end: e, subject: picked['morning_subject'] as String?));
        }
        if (picked['evening_active'] == true && picked['evening_start_time'] != null && picked['evening_end_time'] != null) {
          final s = hhmm(picked['evening_start_time']);
          final e = hhmm(picked['evening_end_time']);
          slots.add((label: 'Evening $s–$e', start: s, end: e, subject: picked['evening_subject'] as String?));
        }
        timingSlots.value = slots;
        if (slots.length == 1 && startTime.value.isEmpty && endTime.value.isEmpty) {
          startTime.value = slots.first.start;
          endTime.value = slots.first.end;
          if (subjectCtrl.text.trim().isEmpty && (slots.first.subject?.trim().isNotEmpty ?? false)) {
            subjectCtrl.text = slots.first.subject!.trim();
          }
        }
      }).catchError((_) {
        if (alive && context.mounted) {
          timingSlots.value = const [];
          holidayNotice.value = null;
        }
      });
      return () => alive = false;
    }, [existing?.id, scope.value, batchId.value, entryDate.value]);

    useEffect(() {
      if (scope.value != 'batch' || batchId.value == null || batchId.value!.isEmpty) {
        chapters.value = const [];
        return null;
      }
      var alive = true;
      supabase
          .from('syllabus_chapters')
          .select('id, title')
          .eq('batch_id', batchId.value!)
          .order('sort', ascending: true)
          .then((rows) {
        if (!alive || !context.mounted) return;
        chapters.value = [
          for (final r in rows)
            if (r['id'] is String && r['title'] is String)
              (id: r['id'] as String, title: r['title'] as String),
        ];
      }).catchError((_) {
        if (alive && context.mounted) chapters.value = const [];
      });
      return () => alive = false;
    }, [scope.value, batchId.value]);

    final bulkMode = useState(WorkDoneBulkMode.single);
    final anchorDow = useMemoized(() => (DateTime.tryParse(initialDate)?.weekday ?? 1) % 7, [initialDate]);
    final selectedWeekdays = useState<Set<int>>({anchorDow});
    final errors = useState<Map<String, String>>(const {});
    final saving = useState(false);
    final deleting = useState(false);

    // Rebuild live preview as text changes.
    useListenable(subjectCtrl);
    useListenable(topicCtrl);
    useListenable(portionsCtrl);
    useListenable(pagesCtrl);
    useListenable(notesCtrl);

    final chips = useMemoized(() {
      final seen = <String>{};
      final out = <String>[];
      for (final s in [...recentSubjects, ...commonWorkDoneSubjects]) {
        final t = s.trim();
        if (t.isEmpty || !seen.add(t.toLowerCase())) continue;
        out.add(t);
        if (out.length >= 10) break;
      }
      return out;
    }, [recentSubjects]);

    final tutorName = useMemoized(() {
      final tid = tutorId.value;
      if (tid == null) return null;
      return tutors.where((t) => t.id == tid).firstOrNull?.name ?? existing?.tutorNameSnapshot;
    }, [tutorId.value, tutors, existing?.tutorNameSnapshot]);

    final preview = buildSharedWorkDonePreview(
      subject: subjectCtrl.text,
      startTime: startTime.value,
      endTime: endTime.value,
      topic: topicCtrl.text,
      portionsCompleted: portionsCtrl.text,
      pagesCompleted: pagesCtrl.text,
      notes: notesCtrl.text,
      privacy: privacy.value,
      tutorName: tutorName,
    );

    Future<void> submit() async {
      final errs = validateWorkDoneDraft(
        scopeType: scope.value,
        batchId: batchId.value,
        studentId: studentId.value,
        entryDate: entryDate.value,
        startTime: startTime.value,
        endTime: endTime.value,
        subject: subjectCtrl.text,
        privacy: privacy.value,
      );
      if (existing == null && bulkMode.value == WorkDoneBulkMode.weekdays && selectedWeekdays.value.isEmpty) {
        errs['bulk'] = 'Select at least one weekday';
      }
      errors.value = errs;
      if (errs.isNotEmpty) {
        toast.error(errs.values.first);
        return;
      }

      saving.value = true;
      try {
        // Remember field-level privacy preferences for future entries in this scope.
        final presetKey = privacyPresetStorageKey(scope.value, scope.value == 'batch' ? batchId.value : studentId.value);
        await Storage.setJSON(presetKey, {
          'show_subject': privacy.value.showSubject,
          'show_timing': privacy.value.showTiming,
          'show_topic': privacy.value.showTopic,
          'show_portions': privacy.value.showPortions,
          'show_pages': privacy.value.showPages,
          'show_tutor': privacy.value.showTutor,
          'show_notes': privacy.value.showNotes,
        });
        final linkedChapterTitle = chapterId.value == null
            ? null
            : chapters.value.where((ch) => ch.id == chapterId.value).firstOrNull?.title;
        final resolvedTopic = topicCtrl.text.trim().isNotEmpty ? topicCtrl.text.trim() : linkedChapterTitle;

        await onSave(WorkDoneSaveResult(
          existingId: existing?.id,
          bulkMode: existing == null ? bulkMode.value : WorkDoneBulkMode.single,
          selectedWeekdays: selectedWeekdays.value.toList(),
          row: {
            'scope_type': scope.value,
            'batch_id': scope.value == 'batch' ? batchId.value : null,
            'student_id': scope.value == 'student' ? studentId.value : null,
            'chapter_id': scope.value == 'batch' ? chapterId.value : null,
            'entry_date': entryDate.value,
            'start_time': startTime.value.trim().isEmpty ? null : startTime.value.trim(),
            'end_time': endTime.value.trim().isEmpty ? null : endTime.value.trim(),
            'subject': subjectCtrl.text.trim(),
            'topic': (resolvedTopic == null || resolvedTopic.isEmpty) ? null : resolvedTopic,
            'portions_completed': portionsCtrl.text.trim().isEmpty ? null : portionsCtrl.text.trim(),
            'pages_completed': pagesCtrl.text.trim().isEmpty ? null : pagesCtrl.text.trim(),
            'notes': notesCtrl.text.trim().isEmpty ? null : notesCtrl.text.trim(),
            'tutor_id': tutorId.value ?? (currentUserId.isEmpty ? null : currentUserId),
            'show_to_student': privacy.value.showToStudent,
            'show_subject': privacy.value.showSubject,
            'show_timing': privacy.value.showTiming,
            'show_topic': privacy.value.showTopic,
            'show_portions': privacy.value.showPortions,
            'show_pages': privacy.value.showPages,
            'show_tutor': privacy.value.showTutor,
            'show_notes': privacy.value.showNotes,
          },
        ));
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not save entry', e.toString());
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> remove() async {
      if (existing == null || onDelete == null) return;
      final ok = await confirm(
        context,
        'Delete this schedule / work-done entry?',
        title: 'Delete entry',
        confirmLabel: 'Delete',
        destructive: true,
      );
      if (!ok) return;
      deleting.value = true;
      try {
        await onDelete!(existing.id);
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not delete entry', e.toString());
      } finally {
        if (context.mounted) deleting.value = false;
      }
    }

    return PopScope(
      canPop: !saving.value && !deleting.value,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          if (existing == null)
            Segmented<String>(
              value: scope.value,
              onChanged: (v) => scope.value = v,
              options: const [
                SegmentOption(value: 'batch', label: 'Batch'),
                SegmentOption(value: 'student', label: 'Individual Student'),
              ],
            ),
          if (scope.value == 'batch')
            AppSelect<String>(
              label: 'Batch',
              value: batchId.value,
              placeholder: 'Select batch',
              options: [
                for (final b in batches) SelectOption(value: b.id, label: '${b.name} (${b.subject})'),
              ],
              onChanged: (v) {
                if (existing == null) {
                  batchId.value = v;
                  chapterId.value = null;
                }
              },
            )
          else
            AppSelect<String>(
              label: 'Student',
              value: studentId.value,
              placeholder: 'Select student',
              searchable: students.length > 8,
              options: [
                for (final s in students) SelectOption(value: s.id, label: s.name),
              ],
              onChanged: (v) {
                if (existing == null) studentId.value = v;
              },
            ),
          DateField(
            label: 'Date',
            value: entryDate.value,
            error: errors.value['entry_date'],
            onChanged: (v) => entryDate.value = v,
          ),
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: DateField(
                  label: 'Start time',
                  mode: DateFieldMode.time,
                  value: startTime.value,
                  placeholder: 'Optional',
                  error: errors.value['start_time'],
                  onChanged: (v) => startTime.value = v,
                ),
              ),
              Expanded(
                child: DateField(
                  label: 'End time',
                  mode: DateFieldMode.time,
                  value: endTime.value,
                  placeholder: 'Optional',
                  error: errors.value['end_time'],
                  onChanged: (v) => endTime.value = v,
                ),
              ),
            ],
          ),
          if (holidayNotice.value != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: Spacing.xs),
              decoration: BoxDecoration(
                color: Palette.amber[50],
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: Palette.amber[300]!),
              ),
              child: AppText(holidayNotice.value!, variant: TextVariant.small),
            ),
          if (timingSlots.value.isNotEmpty)
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const AppText('From Timings:', variant: TextVariant.caption, tone: TextTone.muted),
                for (final slot in timingSlots.value)
                  AppChip(
                    label: slot.label,
                    selected: startTime.value == slot.start && endTime.value == slot.end,
                    onTap: () {
                      startTime.value = slot.start;
                      endTime.value = slot.end;
                      if (subjectCtrl.text.trim().isEmpty && (slot.subject?.trim().isNotEmpty ?? false)) {
                        subjectCtrl.text = slot.subject!.trim();
                      }
                    },
                  ),
              ],
            ),
          AppInput(
            label: 'Subject',
            required: true,
            controller: subjectCtrl,
            placeholder: 'e.g., Science, Mathematics',
            error: errors.value['subject'],
          ),
          Wrap(
            spacing: Spacing.xs,
            runSpacing: Spacing.xs,
            children: [
              for (final chip in chips)
                AppChip(
                  label: chip,
                  selected: subjectCtrl.text.trim().toLowerCase() == chip.toLowerCase(),
                  onTap: () => subjectCtrl.text = chip,
                ),
            ],
          ),
          if (scope.value == 'batch' && chapters.value.isNotEmpty)
            AppSelect<String>(
              label: 'Link Syllabus Chapter (Optional)',
              value: chapterId.value ?? '',
              placeholder: 'None',
              options: [
                const SelectOption(value: '', label: 'None'),
                for (final ch in chapters.value) SelectOption(value: ch.id, label: ch.title),
              ],
              onChanged: (v) {
                final next = v.isEmpty ? null : v;
                chapterId.value = next;
                if (next != null && topicCtrl.text.trim().isEmpty) {
                  final ch = chapters.value.where((x) => x.id == next).firstOrNull;
                  if (ch != null) topicCtrl.text = ch.title;
                }
              },
            ),
          AppInput(
            label: 'Topic / Chapter',
            controller: topicCtrl,
            placeholder: 'e.g., Ch 4: Light & Reflection',
          ),
          AppInput(
            label: 'Portions Completed',
            controller: portionsCtrl,
            placeholder: 'What was taught or completed today...',
            multiline: true,
          ),
          AppInput(
            label: 'Page Numbers Completed',
            controller: pagesCtrl,
            placeholder: 'e.g., 45–52, Ex 4.2',
          ),
          if (tutors.isNotEmpty)
            AppSelect<String>(
              label: 'Tutor',
              value: tutorId.value,
              options: [for (final t in tutors) SelectOption(value: t.id, label: t.name)],
              onChanged: (v) => tutorId.value = v,
            ),
          AppInput(
            label: 'Notes / Remarks (private unless checked)',
            controller: notesCtrl,
            placeholder: 'Optional note or remark...',
            multiline: true,
          ),
          PrivacyFieldToggles(
            privacy: privacy.value,
            preview: preview,
            error: errors.value['privacy'],
            onChanged: (next) {
              privacy.value = next;
              if (errors.value.containsKey('privacy')) {
                errors.value = {...errors.value}..remove('privacy');
              }
            },
          ),
          if (existing == null) ...[
            const FieldLabel('Repeat / Plan for Month'),
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                AppChip(label: 'Only this day', selected: bulkMode.value == WorkDoneBulkMode.single, onTap: () => bulkMode.value = WorkDoneBulkMode.single),
                AppChip(label: 'Pick days', selected: bulkMode.value == WorkDoneBulkMode.weekdays, onTap: () => bulkMode.value = WorkDoneBulkMode.weekdays),
                AppChip(label: 'Mon–Fri', selected: bulkMode.value == WorkDoneBulkMode.monFri, onTap: () => bulkMode.value = WorkDoneBulkMode.monFri),
                AppChip(label: 'Saturdays', selected: bulkMode.value == WorkDoneBulkMode.saturdays, onTap: () => bulkMode.value = WorkDoneBulkMode.saturdays),
                AppChip(label: 'All month', selected: bulkMode.value == WorkDoneBulkMode.allMonth, onTap: () => bulkMode.value = WorkDoneBulkMode.allMonth),
              ],
            ),
            if (bulkMode.value == WorkDoneBulkMode.weekdays)
              Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  for (final (day, label) in _weekdayItems)
                    AppChip(
                      label: label,
                      selected: selectedWeekdays.value.contains(day),
                      onTap: () {
                        final next = {...selectedWeekdays.value};
                        if (!next.add(day)) next.remove(day);
                        selectedWeekdays.value = next;
                      },
                    ),
                ],
              ),
            if (errors.value['bulk'] != null)
              AppText(errors.value['bulk']!, variant: TextVariant.small, tone: TextTone.destructive),
          ],
          const SizedBox(height: Spacing.xs),
          Row(
            spacing: Spacing.sm,
            children: [
              if (existing != null && onDelete != null)
                AppButton(
                  title: 'Delete',
                  variant: ButtonVariant.destructive,
                  size: ButtonSize.sm,
                  loading: deleting.value,
                  onPressed: saving.value ? null : remove,
                  icon: const Icon(LucideIcons.trash2, size: 15, color: Palette.white),
                ),
              const Spacer(),
              AppButton(
                title: 'Cancel',
                variant: ButtonVariant.outline,
                size: ButtonSize.sm,
                onPressed: saving.value || deleting.value ? null : () => Navigator.of(context).pop(),
              ),
              AppButton(
                title: existing != null ? 'Update' : 'Save',
                size: ButtonSize.sm,
                loading: saving.value,
                onPressed: deleting.value ? null : submit,
                icon: Icon(LucideIcons.check, size: 16, color: c.primaryForeground),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
