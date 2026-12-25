'use client'

import React, { useEffect, useMemo, useState } from 'react'
import {
  Dialog,
  DialogContent,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import {
  BookOpen,
  CalendarRange,
  Check,
  Trash2,
  UserRound,
  Users,
} from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import type { WorkDoneEntry } from '@/types/database'
import {
  COMMON_SUBJECTS,
  DEFAULT_WORK_DONE_PRIVACY,
  privacyPresetStorageKey,
  validateWorkDoneDraft,
  type WorkDoneBulkMode,
  type WorkDoneDraft,
  type WorkDonePrivacyFlags,
  type WorkDoneScope,
} from '@/lib/work-done'
import { PrivacyFieldToggles } from './PrivacyFieldToggles'

export interface WorkDoneBatchOption {
  id: string
  name: string
  subject: string
}

export interface WorkDonePersonOption {
  id: string
  name: string
  email?: string
  batchIds?: string[]
}

const WEEKDAY_LABELS = [
  { day: 1, short: 'Mon' },
  { day: 2, short: 'Tue' },
  { day: 3, short: 'Wed' },
  { day: 4, short: 'Thu' },
  { day: 5, short: 'Fri' },
  { day: 6, short: 'Sat' },
  { day: 0, short: 'Sun' },
]

interface WorkDoneEntryDialogProps {
  isOpen: boolean
  onClose: () => void
  initialDate: string
  initialScope: WorkDoneScope
  initialBatchId: string | null
  initialStudentId: string | null
  currentUserId: string
  batches: WorkDoneBatchOption[]
  students: WorkDonePersonOption[]
  tutors: WorkDonePersonOption[]
  recentSubjects: string[]
  existingEntry?: WorkDoneEntry | null
  onSave: (
    draft: WorkDoneDraft,
    options: {
      bulkMode: WorkDoneBulkMode
      selectedWeekdays: number[]
      existingId?: string
      chapterId?: string | null
    }
  ) => Promise<void>
  onDelete?: (id: string) => Promise<void>
}

export function WorkDoneEntryDialog({
  isOpen,
  onClose,
  initialDate,
  initialScope,
  initialBatchId,
  initialStudentId,
  currentUserId,
  batches,
  students,
  tutors,
  recentSubjects,
  existingEntry,
  onSave,
  onDelete,
}: WorkDoneEntryDialogProps) {
  const [draft, setDraft] = useState<WorkDoneDraft>(() => ({
    scope_type: initialScope,
    batch_id: initialBatchId,
    student_id: initialStudentId,
    entry_date: initialDate,
    start_time: '',
    end_time: '',
    subject: '',
    topic: '',
    portions_completed: '',
    pages_completed: '',
    notes: '',
    tutor_id: currentUserId || null,
    ...DEFAULT_WORK_DONE_PRIVACY,
  }))
  const [studentQuery, setStudentQuery] = useState('')
  const [bulkMode, setBulkMode] = useState<WorkDoneBulkMode>('single')
  const [selectedWeekdays, setSelectedWeekdays] = useState<number[]>([1, 3, 5])
  const [errors, setErrors] = useState<Record<string, string>>({})
  const [saving, setSaving] = useState(false)
  const [deleting, setDeleting] = useState(false)

  useEffect(() => {
    if (!isOpen) return
    setErrors({})
    setStudentQuery('')
    setBulkMode('single')
    if (existingEntry) {
      setDraft({
        scope_type: existingEntry.scope_type,
        batch_id: existingEntry.batch_id,
        student_id: existingEntry.student_id,
        entry_date: existingEntry.entry_date,
        start_time: existingEntry.start_time || '',
        end_time: existingEntry.end_time || '',
        subject: existingEntry.subject,
        topic: existingEntry.topic || '',
        portions_completed: existingEntry.portions_completed || '',
        pages_completed: existingEntry.pages_completed || '',
        notes: existingEntry.notes || '',
        tutor_id: existingEntry.tutor_id || currentUserId || null,
        show_to_student: existingEntry.show_to_student,
        show_subject: existingEntry.show_subject,
        show_timing: existingEntry.show_timing,
        show_topic: existingEntry.show_topic,
        show_portions: existingEntry.show_portions,
        show_pages: existingEntry.show_pages,
        show_tutor: existingEntry.show_tutor,
        show_notes: existingEntry.show_notes,
      })
    } else {
      const dow = new Date(`${initialDate}T12:00:00Z`).getUTCDay()
      setSelectedWeekdays([dow])
      let savedPrivacy: WorkDonePrivacyFlags = DEFAULT_WORK_DONE_PRIVACY
      try {
        const key = privacyPresetStorageKey(initialScope, initialScope === 'batch' ? initialBatchId : initialStudentId)
        const raw = window.localStorage.getItem(key)
        if (raw) {
          const parsed = JSON.parse(raw) as Partial<WorkDonePrivacyFlags>
          savedPrivacy = { ...DEFAULT_WORK_DONE_PRIVACY, ...parsed, show_to_student: false }
        }
      } catch {
        /* ignore storage errors */
      }
      setDraft({
        scope_type: initialScope,
        batch_id: initialBatchId ?? batches[0]?.id ?? null,
        student_id: initialStudentId ?? students[0]?.id ?? null,
        entry_date: initialDate,
        start_time: '',
        end_time: '',
        subject: '',
        topic: '',
        portions_completed: '',
        pages_completed: '',
        notes: '',
        tutor_id: currentUserId || null,
        ...savedPrivacy,
      })
    }
  }, [isOpen, existingEntry, initialDate, initialScope, initialBatchId, initialStudentId, currentUserId, batches, students])

  // Load syllabus chapters for optional tagging when batch scope is active
  const [chapters, setChapters] = useState<{ id: string; title: string }[]>([])
  const [chapterId, setChapterId] = useState<string>('')
  const [timingSlots, setTimingSlots] = useState<{ label: string; start: string; end: string; subject?: string | null }[]>([])
  const [holidayNotice, setHolidayNotice] = useState<string | null>(null)
  useEffect(() => {
    if (!isOpen) return
    setChapterId(existingEntry?.chapter_id ?? '')
  }, [isOpen, existingEntry])
  useEffect(() => {
    if (!isOpen || existingEntry || draft.scope_type !== 'batch' || !draft.batch_id || !draft.entry_date) {
      setTimingSlots([])
      setHolidayNotice(null)
      return
    }
    let alive = true
    const sb = createClient()
    type TimingRow = {
      batch_id: string | null
      morning_active: boolean
      morning_start_time: string | null
      morning_end_time: string | null
      morning_subject: string | null
      evening_active: boolean
      evening_start_time: string | null
      evening_end_time: string | null
      evening_subject: string | null
      is_holiday: boolean
      holiday_reason: string | null
    }
    const hhmm = (t: string | null) => (t ? t.slice(0, 5) : '')
    void sb
      .from('tuition_timings')
      .select('batch_id, morning_active, morning_start_time, morning_end_time, morning_subject, evening_active, evening_start_time, evening_end_time, evening_subject, is_holiday, holiday_reason')
      .eq('date', draft.entry_date)
      .or(`batch_id.eq.${draft.batch_id},batch_id.is.null`)
      .then(({ data }: { data: TimingRow[] | null }) => {
        if (!alive) return
        const rows = data || []
        const picked = rows.find((r) => r.batch_id === draft.batch_id) ?? rows.find((r) => r.batch_id === null)
        if (!picked) {
          setTimingSlots([])
          setHolidayNotice(null)
          return
        }
        if (picked.is_holiday) {
          setTimingSlots([])
          setHolidayNotice(picked.holiday_reason ? `Holiday: ${picked.holiday_reason}` : 'Marked as a holiday in Timings')
          return
        }
        setHolidayNotice(null)
        const slots: { label: string; start: string; end: string; subject?: string | null }[] = []
        if (picked.morning_active && picked.morning_start_time && picked.morning_end_time) {
          const s = hhmm(picked.morning_start_time)
          const e = hhmm(picked.morning_end_time)
          slots.push({ label: `Morning ${s}–${e}`, start: s, end: e, subject: picked.morning_subject })
        }
        if (picked.evening_active && picked.evening_start_time && picked.evening_end_time) {
          const s = hhmm(picked.evening_start_time)
          const e = hhmm(picked.evening_end_time)
          slots.push({ label: `Evening ${s}–${e}`, start: s, end: e, subject: picked.evening_subject })
        }
        setTimingSlots(slots)
        if (slots.length === 1) {
          setDraft((prev) => {
            if (prev.start_time || prev.end_time) return prev
            return {
              ...prev,
              start_time: slots[0].start,
              end_time: slots[0].end,
              subject: prev.subject || slots[0].subject || '',
            }
          })
        }
      })
    return () => {
      alive = false
    }
  }, [isOpen, existingEntry, draft.scope_type, draft.batch_id, draft.entry_date])
  useEffect(() => {
    if (!isOpen || draft.scope_type !== 'batch' || !draft.batch_id) {
      setChapters([])
      return
    }
    let alive = true
    const sb = createClient()
    void sb
      .from('syllabus_chapters')
      .select('id, title')
      .eq('batch_id', draft.batch_id)
      .order('sort', { ascending: true })
      .then(({ data }: { data: { id: string; title: string }[] | null }) => {
        if (alive) setChapters(data || [])
      })
    return () => {
      alive = false
    }
  }, [isOpen, draft.scope_type, draft.batch_id])

  const filteredStudents = useMemo(() => {
    const term = studentQuery.trim().toLowerCase()
    if (!term) return students
    return students.filter(
      (s) => s.name.toLowerCase().includes(term) || (s.email || '').toLowerCase().includes(term)
    )
  }, [students, studentQuery])

  const subjectChips = useMemo(() => {
    const seen = new Set<string>()
    const out: string[] = []
    for (const s of [...recentSubjects, ...COMMON_SUBJECTS]) {
      const k = s.trim()
      if (!k || seen.has(k.toLowerCase())) continue
      seen.add(k.toLowerCase())
      out.push(k)
      if (out.length >= 10) break
    }
    return out
  }, [recentSubjects])

  const selectedTutorName = useMemo(() => {
    if (!draft.tutor_id) return null
    return tutors.find((t) => t.id === draft.tutor_id)?.name ?? existingEntry?.tutor_name_snapshot ?? null
  }, [draft.tutor_id, tutors, existingEntry])

  const updatePrivacy = (patch: Partial<WorkDonePrivacyFlags>) => {
    setDraft((prev) => ({ ...prev, ...patch }))
    setErrors((prev) => {
      if (!prev.privacy) return prev
      const next = { ...prev }
      delete next.privacy
      return next
    })
  }

  const toggleWeekday = (day: number) => {
    setSelectedWeekdays((prev) =>
      prev.includes(day) ? prev.filter((d) => d !== day) : [...prev, day]
    )
  }

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    const validation = validateWorkDoneDraft(draft)
    if (bulkMode === 'weekdays' && selectedWeekdays.length === 0) {
      validation.bulk = 'Select at least one weekday'
    }
    setErrors(validation)
    if (Object.keys(validation).length > 0) {
      toast.error(Object.values(validation)[0])
      return
    }

    setSaving(true)
    try {
      // Remember the tutor's field-level privacy preferences for future entries in this scope
      try {
        const key = privacyPresetStorageKey(draft.scope_type, draft.scope_type === 'batch' ? draft.batch_id : draft.student_id)
        window.localStorage.setItem(
          key,
          JSON.stringify({
            show_subject: draft.show_subject,
            show_timing: draft.show_timing,
            show_topic: draft.show_topic,
            show_portions: draft.show_portions,
            show_pages: draft.show_pages,
            show_tutor: draft.show_tutor,
            show_notes: draft.show_notes,
          })
        )
      } catch {
        /* ignore storage errors */
      }
      await onSave(
        {
          ...draft,
          topic: draft.topic || (chapterId ? chapters.find((ch) => ch.id === chapterId)?.title ?? '' : ''),
        },
        {
          bulkMode: existingEntry ? 'single' : bulkMode,
          selectedWeekdays,
          existingId: existingEntry?.id,
          chapterId: draft.scope_type === 'batch' ? chapterId || null : null,
        }
      )
      onClose()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to save entry')
    } finally {
      setSaving(false)
    }
  }

  const handleDelete = async () => {
    if (!existingEntry || !onDelete) return
    if (!window.confirm('Delete this schedule / work-done entry?')) return
    setDeleting(true)
    try {
      await onDelete(existingEntry.id)
      onClose()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to delete entry')
    } finally {
      setDeleting(false)
    }
  }

  return (
    <Dialog open={isOpen} onOpenChange={(open) => !open && !saving && !deleting && onClose()}>
      <DialogContent className="max-w-2xl max-h-[92vh] overflow-y-auto p-0 gap-0">
        <DialogHeader className="p-5 pb-4 border-b border-slate-200/80 dark:border-slate-800 bg-gradient-to-br from-sky-50/70 via-white to-indigo-50/40 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
          <DialogTitle className="flex items-center gap-2 text-lg font-bold">
            <BookOpen className="h-5 w-5 text-sky-600 dark:text-sky-400" />
            {existingEntry ? 'Edit Schedule / Work Done' : 'Add Schedule / Work Done'}
          </DialogTitle>
          <p className="text-xs text-muted-foreground">
            Log subject, timing, portions, and page numbers for any date. Share all or selected fields with students and parents.
          </p>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="p-5 space-y-5">
          {/* Scope Selector */}
          <div className="space-y-3 rounded-xl border border-slate-200 bg-slate-50/60 p-3.5 dark:border-slate-800 dark:bg-slate-900/40">
            <div className="grid grid-cols-2 gap-2">
              <button
                type="button"
                disabled={Boolean(existingEntry)}
                onClick={() => setDraft((prev) => ({ ...prev, scope_type: 'batch' }))}
                className={`flex items-center justify-center gap-2 rounded-lg border px-3 py-2 text-xs font-semibold transition-all ${
                  draft.scope_type === 'batch'
                    ? 'border-sky-500 bg-white text-sky-700 shadow-2xs dark:bg-slate-900 dark:text-sky-300'
                    : 'border-transparent text-slate-600 hover:bg-white/70 dark:text-slate-400'
                } ${existingEntry ? 'opacity-70 cursor-not-allowed' : ''}`}
              >
                <Users className="h-3.5 w-3.5" />
                Batch
              </button>
              <button
                type="button"
                disabled={Boolean(existingEntry)}
                onClick={() => setDraft((prev) => ({ ...prev, scope_type: 'student' }))}
                className={`flex items-center justify-center gap-2 rounded-lg border px-3 py-2 text-xs font-semibold transition-all ${
                  draft.scope_type === 'student'
                    ? 'border-indigo-500 bg-white text-indigo-700 shadow-2xs dark:bg-slate-900 dark:text-indigo-300'
                    : 'border-transparent text-slate-600 hover:bg-white/70 dark:text-slate-400'
                } ${existingEntry ? 'opacity-70 cursor-not-allowed' : ''}`}
              >
                <UserRound className="h-3.5 w-3.5" />
                Individual Student
              </button>
            </div>

            {draft.scope_type === 'batch' ? (
              <div className="space-y-1">
                <Label htmlFor="wd-batch" className="text-xs font-semibold">Batch *</Label>
                <select
                  id="wd-batch"
                  value={draft.batch_id || ''}
                  disabled={Boolean(existingEntry)}
                  onChange={(e) => setDraft((prev) => ({ ...prev, batch_id: e.target.value || null }))}
                  className="w-full h-9 rounded-lg border border-slate-300 bg-white px-3 text-sm dark:border-slate-700 dark:bg-slate-900"
                >
                  <option value="">Select batch...</option>
                  {batches.map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name} ({b.subject})
                    </option>
                  ))}
                </select>
                {errors.batch_id && <p className="text-xs text-red-600">{errors.batch_id}</p>}
              </div>
            ) : (
              <div className="space-y-2">
                <Label htmlFor="wd-student" className="text-xs font-semibold">Student *</Label>
                {!existingEntry && students.length > 8 && (
                  <Input
                    value={studentQuery}
                    onChange={(e) => setStudentQuery(e.target.value)}
                    placeholder="Filter students by name or email..."
                    className="h-8 text-xs"
                  />
                )}
                <select
                  id="wd-student"
                  value={draft.student_id || ''}
                  disabled={Boolean(existingEntry)}
                  onChange={(e) => setDraft((prev) => ({ ...prev, student_id: e.target.value || null }))}
                  className="w-full h-9 rounded-lg border border-slate-300 bg-white px-3 text-sm dark:border-slate-700 dark:bg-slate-900"
                >
                  <option value="">Select student...</option>
                  {filteredStudents.map((s) => (
                    <option key={s.id} value={s.id}>
                      {s.name}
                    </option>
                  ))}
                </select>
                {errors.student_id && <p className="text-xs text-red-600">{errors.student_id}</p>}
              </div>
            )}
          </div>

          {/* Date & Time */}
          <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
            <div className="space-y-1">
              <Label htmlFor="wd-date" className="text-xs font-semibold">Date *</Label>
              <Input
                id="wd-date"
                type="date"
                value={draft.entry_date}
                onChange={(e) => setDraft((prev) => ({ ...prev, entry_date: e.target.value }))}
                required
              />
              {errors.entry_date && <p className="text-xs text-red-600">{errors.entry_date}</p>}
            </div>
            <div className="space-y-1">
              <Label htmlFor="wd-start" className="text-xs font-semibold">Start Time (Optional)</Label>
              <Input
                id="wd-start"
                type="time"
                value={draft.start_time}
                onChange={(e) => setDraft((prev) => ({ ...prev, start_time: e.target.value }))}
              />
              {errors.start_time && <p className="text-xs text-red-600">{errors.start_time}</p>}
            </div>
            <div className="space-y-1">
              <Label htmlFor="wd-end" className="text-xs font-semibold">End Time (Optional)</Label>
              <Input
                id="wd-end"
                type="time"
                value={draft.end_time}
                onChange={(e) => setDraft((prev) => ({ ...prev, end_time: e.target.value }))}
              />
              {errors.end_time && <p className="text-xs text-red-600">{errors.end_time}</p>}
            </div>
          </div>

          {holidayNotice && (
            <div className="rounded-lg border border-amber-200 bg-amber-50/70 px-3 py-1.5 text-xs text-amber-900 dark:border-amber-900/50 dark:bg-amber-950/30 dark:text-amber-200">
              {holidayNotice}
            </div>
          )}
          {timingSlots.length > 0 && (
            <div className="flex flex-wrap items-center gap-1.5 text-[11px] text-muted-foreground">
              <span>From Timings:</span>
              {timingSlots.map((slot) => (
                <button
                  key={slot.label}
                  type="button"
                  onClick={() =>
                    setDraft((prev) => ({
                      ...prev,
                      start_time: slot.start,
                      end_time: slot.end,
                      subject: prev.subject || slot.subject || '',
                    }))
                  }
                  className="rounded-full border border-sky-200 bg-sky-50 px-2.5 py-0.5 font-medium text-sky-700 hover:bg-sky-100 dark:border-sky-800 dark:bg-sky-950/40 dark:text-sky-300"
                >
                  {slot.label}
                </button>
              ))}
            </div>
          )}

          {/* Subject & Quick Chips */}
          <div className="space-y-2">
            <Label htmlFor="wd-subject" className="text-xs font-semibold">Subject *</Label>
            <Input
              id="wd-subject"
              maxLength={120}
              value={draft.subject}
              onChange={(e) => setDraft((prev) => ({ ...prev, subject: e.target.value }))}
              placeholder="e.g., Science, Mathematics, Physics"
              required
            />
            {errors.subject && <p className="text-xs text-red-600">{errors.subject}</p>}
            <div className="flex flex-wrap gap-1.5">
              {subjectChips.map((chip) => {
                const active = draft.subject.trim().toLowerCase() === chip.toLowerCase()
                return (
                  <button
                    key={chip}
                    type="button"
                    onClick={() => setDraft((prev) => ({ ...prev, subject: chip }))}
                    className={`rounded-full px-2.5 py-0.5 text-[11px] font-medium transition-colors ${
                      active
                        ? 'bg-sky-600 text-white'
                        : 'bg-slate-100 text-slate-700 hover:bg-slate-200 dark:bg-slate-800 dark:text-slate-300'
                    }`}
                  >
                    {chip}
                  </button>
                )
              })}
            </div>
          </div>

          {/* Topic, Pages & Tutor */}
          {draft.scope_type === 'batch' && chapters.length > 0 && (
            <div className="space-y-1">
              <Label htmlFor="wd-chapter" className="text-xs font-semibold">Link Syllabus Chapter (Optional)</Label>
              <select
                id="wd-chapter"
                value={chapterId}
                onChange={(e) => {
                  const id = e.target.value
                  setChapterId(id)
                  const ch = chapters.find((x) => x.id === id)
                  if (ch && !draft.topic.trim()) {
                    setDraft((prev) => ({ ...prev, topic: ch.title }))
                  }
                }}
                className="w-full h-9 rounded-lg border border-slate-300 bg-white px-3 text-sm dark:border-slate-700 dark:bg-slate-900"
              >
                <option value="">None</option>
                {chapters.map((ch) => (
                  <option key={ch.id} value={ch.id}>
                    {ch.title}
                  </option>
                ))}
              </select>
            </div>
          )}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div className="space-y-1">
              <Label htmlFor="wd-topic" className="text-xs font-semibold">Topic / Chapter</Label>
              <Input
                id="wd-topic"
                maxLength={240}
                value={draft.topic}
                onChange={(e) => setDraft((prev) => ({ ...prev, topic: e.target.value }))}
                placeholder="e.g., Ch 4: Light & Reflection"
              />
            </div>
            <div className="space-y-1">
              <Label htmlFor="wd-pages" className="text-xs font-semibold">Page Numbers Completed</Label>
              <Input
                id="wd-pages"
                maxLength={120}
                value={draft.pages_completed}
                onChange={(e) => setDraft((prev) => ({ ...prev, pages_completed: e.target.value }))}
                placeholder="e.g., 45–52, Ex 4.2"
              />
            </div>
          </div>

          <div className="space-y-1">
            <Label htmlFor="wd-portions" className="text-xs font-semibold">Portions Completed</Label>
            <textarea
              id="wd-portions"
              maxLength={2000}
              rows={2}
              value={draft.portions_completed}
              onChange={(e) => setDraft((prev) => ({ ...prev, portions_completed: e.target.value }))}
              placeholder="What was taught or completed in this session..."
              className="w-full rounded-xl border border-slate-300 bg-background px-3 py-2 text-sm focus:border-sky-500 focus:outline-none dark:border-slate-700"
            />
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
            <div className="space-y-1">
              <Label htmlFor="wd-tutor" className="text-xs font-semibold">Tutor</Label>
              <select
                id="wd-tutor"
                value={draft.tutor_id || ''}
                onChange={(e) => setDraft((prev) => ({ ...prev, tutor_id: e.target.value || null }))}
                className="w-full h-9 rounded-lg border border-slate-300 bg-white px-3 text-sm dark:border-slate-700 dark:bg-slate-900"
              >
                <option value="">Default (Current user)</option>
                {tutors.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
            </div>
            <div className="space-y-1">
              <Label htmlFor="wd-notes" className="text-xs font-semibold">
                Notes / Remarks <span className="font-normal text-muted-foreground">(private unless checked)</span>
              </Label>
              <Input
                id="wd-notes"
                maxLength={2000}
                value={draft.notes}
                onChange={(e) => setDraft((prev) => ({ ...prev, notes: e.target.value }))}
                placeholder="Homework tip or internal note..."
              />
            </div>
          </div>

          {/* Privacy Controls */}
          <PrivacyFieldToggles
            draft={draft}
            tutorName={selectedTutorName}
            error={errors.privacy}
            onChange={updatePrivacy}
          />

          {/* Repeat / Bulk Apply (Create mode only) */}
          {!existingEntry && (
            <div className="space-y-2.5 rounded-xl border border-slate-200 bg-slate-50/60 p-3.5 dark:border-slate-800 dark:bg-slate-900/40">
              <div className="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-slate-600 dark:text-slate-300">
                <CalendarRange className="h-3.5 w-3.5 text-sky-600 dark:text-sky-400" />
                Repeat / Plan for Month
              </div>
              <div className="grid grid-cols-2 sm:grid-cols-5 gap-1.5">
                {(
                  [
                    { value: 'single', label: 'Only this day' },
                    { value: 'weekdays', label: 'Pick days' },
                    { value: 'mon-fri', label: 'Mon–Fri' },
                    { value: 'saturdays', label: 'Saturdays' },
                    { value: 'all-month', label: 'All month' },
                  ] as const
                ).map((opt) => (
                  <button
                    key={opt.value}
                    type="button"
                    onClick={() => setBulkMode(opt.value)}
                    className={`rounded-lg border px-2 py-1.5 text-xs font-medium transition-all ${
                      bulkMode === opt.value
                        ? 'border-sky-500 bg-sky-50 text-sky-800 dark:bg-sky-950/60 dark:text-sky-200'
                        : 'border-slate-200 bg-white text-slate-600 hover:bg-slate-50 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-300'
                    }`}
                  >
                    {opt.label}
                  </button>
                ))}
              </div>
              {bulkMode === 'weekdays' && (
                <div className="flex flex-wrap gap-1.5 pt-1">
                  {WEEKDAY_LABELS.map((wd) => {
                    const active = selectedWeekdays.includes(wd.day)
                    return (
                      <button
                        key={wd.day}
                        type="button"
                        onClick={() => toggleWeekday(wd.day)}
                        className={`rounded-md border px-2.5 py-1 text-xs font-medium ${
                          active
                            ? 'border-sky-600 bg-sky-600 text-white'
                            : 'border-slate-200 bg-white text-slate-700 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-300'
                        }`}
                      >
                        {wd.short}
                      </button>
                    )
                  })}
                </div>
              )}
              {errors.bulk && <p className="text-xs text-red-600">{errors.bulk}</p>}
            </div>
          )}

          <DialogFooter className="flex flex-col-reverse sm:flex-row items-center justify-between gap-2 pt-3 border-t border-slate-200 dark:border-slate-800">
            {existingEntry && onDelete ? (
              <Button
                type="button"
                variant="destructive"
                size="sm"
                onClick={handleDelete}
                disabled={saving || deleting}
                className="w-full sm:w-auto gap-1.5"
              >
                <Trash2 className="h-3.5 w-3.5" />
                {deleting ? 'Deleting...' : 'Delete'}
              </Button>
            ) : (
              <div />
            )}
            <div className="flex items-center gap-2 w-full sm:w-auto justify-end">
              <Button type="button" variant="outline" size="sm" onClick={onClose} disabled={saving || deleting}>
                Cancel
              </Button>
              <Button type="submit" size="sm" disabled={saving || deleting} className="gap-1.5 bg-sky-600 hover:bg-sky-700 text-white">
                <Check className="h-4 w-4" />
                {saving ? 'Saving...' : existingEntry ? 'Update Entry' : 'Save Entry'}
              </Button>
            </div>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
