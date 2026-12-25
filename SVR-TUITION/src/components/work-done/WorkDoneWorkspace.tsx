'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import {
  Bell,
  BookOpen,
  CalendarDays,
  ChevronLeft,
  ChevronRight,
  Copy,
  Download,
  Edit2,
  Eye,
  EyeOff,
  List,
  MessageCircle,
  Plus,
  RefreshCw,
  Trash2,
  UserRound,
  Users,
} from 'lucide-react'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Switch } from '@/components/ui/switch'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { downloadCSV } from '@/lib/csv-export'
import { getTodayIST } from '@/lib/date-utils'
import { toast } from 'sonner'
import type { WorkDoneEntry, WorkDoneEntryInsert } from '@/types/database'
import {
  buildSharedWorkDoneCsvRows,
  countVisibleFields,
  expandBulkDates,
  formatWorkDoneTimeRange,
  formatWorkDoneWhatsAppMessage,
  formatWorkDoneWhatsAppMonthlyMessage,
  previousDayIso,
  previousWeekMonday,
  TOTAL_PRIVACY_FIELDS,
  type WorkDoneBulkMode,
  type WorkDoneDraft,
  type WorkDoneScope,
} from '@/lib/work-done'
import {
  WorkDoneEntryDialog,
  type WorkDoneBatchOption,
  type WorkDonePersonOption,
} from './WorkDoneEntryDialog'

const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
]
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

type VisibilityFilter = 'all' | 'shared' | 'hidden'

interface WorkDoneWorkspaceProps {
  role: 'admin' | 'tutor'
  currentUserId: string
  batches: WorkDoneBatchOption[]
  students: WorkDonePersonOption[]
  tutors: WorkDonePersonOption[]
}

function monthBounds(year: number, month0: number) {
  const mm = String(month0 + 1).padStart(2, '0')
  const lastDay = new Date(Date.UTC(year, month0 + 1, 0)).getUTCDate()
  return {
    start: `${year}-${mm}-01`,
    end: `${year}-${mm}-${String(lastDay).padStart(2, '0')}`,
    totalDays: lastDay,
  }
}

export function WorkDoneWorkspace({
  role,
  currentUserId,
  batches,
  students,
  tutors,
}: WorkDoneWorkspaceProps) {
  const supabase = useMemo(() => createClient(), [])
  const searchParams = useSearchParams()
  const paramBatchId = searchParams.get('batchId')
  const paramStudentId = searchParams.get('studentId')
  const paramMonth = searchParams.get('month')

  const [scope, setScope] = useState<WorkDoneScope>(() =>
    paramStudentId && !paramBatchId ? 'student' : 'batch'
  )
  const [selectedBatchId, setSelectedBatchId] = useState<string | null>(() => {
    if (paramBatchId && batches.some((b) => b.id === paramBatchId)) return paramBatchId
    return batches[0]?.id ?? null
  })
  const [selectedStudentId, setSelectedStudentId] = useState<string | null>(() => {
    if (paramStudentId && students.some((s) => s.id === paramStudentId)) return paramStudentId
    return students[0]?.id ?? null
  })
  const [monthCursor, setMonthCursor] = useState(() => {
    if (paramMonth && /^\d{4}-(0[1-9]|1[0-2])$/.test(paramMonth)) {
      const [y, m] = paramMonth.split('-').map(Number)
      return { year: y, month0: m - 1 }
    }
    const today = getTodayIST()
    return { year: Number(today.slice(0, 4)), month0: Number(today.slice(5, 7)) - 1 }
  })
  const [viewMode, setViewMode] = useState<'calendar' | 'list'>('calendar')
  const [visibilityFilter, setVisibilityFilter] = useState<VisibilityFilter>('all')
  const [entries, setEntries] = useState<WorkDoneEntry[]>([])
  const [loading, setLoading] = useState(true)
  const [togglingId, setTogglingId] = useState<string | null>(null)
  const [copying, setCopying] = useState(false)
  const [notifying, setNotifying] = useState(false)
  const [absentees, setAbsentees] = useState<string[]>([])

  // Dialog states
  const [entryDialogOpen, setEntryDialogOpen] = useState(false)
  const [activeDate, setActiveDate] = useState(() => getTodayIST())
  const [editingEntry, setEditingEntry] = useState<WorkDoneEntry | null>(null)
  const [dayPanelDate, setDayPanelDate] = useState<string | null>(null)

  const todayIso = getTodayIST()
  const { start: monthStart, end: monthEnd, totalDays } = useMemo(
    () => monthBounds(monthCursor.year, monthCursor.month0),
    [monthCursor.year, monthCursor.month0]
  )

  const activeTargetId = scope === 'batch' ? selectedBatchId : selectedStudentId

  const fetchEntries = useCallback(async () => {
    if (!activeTargetId) {
      setEntries([])
      setLoading(false)
      return
    }
    setLoading(true)
    try {
      let query = supabase
        .from('work_done_entries')
        .select('*')
        .eq('scope_type', scope)
        .gte('entry_date', monthStart)
        .lte('entry_date', monthEnd)

      query =
        scope === 'batch'
          ? query.eq('batch_id', activeTargetId)
          : query.eq('student_id', activeTargetId)

      const { data, error } = await query
        .order('entry_date', { ascending: true })
        .order('start_time', { ascending: true, nullsFirst: false })
        .order('created_at', { ascending: true })

      if (error) throw error
      setEntries((data || []) as WorkDoneEntry[])
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Could not load schedule entries')
      setEntries([])
    } finally {
      setLoading(false)
    }
  }, [supabase, activeTargetId, scope, monthStart, monthEnd])

  useEffect(() => {
    void fetchEntries()
  }, [fetchEntries])

  useEffect(() => {
    if (!activeTargetId) return
    const channel = supabase
      .channel(`work-done-${scope}-${activeTargetId}`)
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'work_done_entries' },
        () => {
          void fetchEntries()
        }
      )
      .subscribe()
    return () => {
      void supabase.removeChannel(channel)
    }
  }, [supabase, scope, activeTargetId, fetchEntries])

  const filteredEntries = useMemo(() => {
    if (visibilityFilter === 'shared') return entries.filter((e) => e.show_to_student)
    if (visibilityFilter === 'hidden') return entries.filter((e) => !e.show_to_student)
    return entries
  }, [entries, visibilityFilter])

  const entriesByDate = useMemo(() => {
    const map = new Map<string, WorkDoneEntry[]>()
    for (const e of filteredEntries) {
      const list = map.get(e.entry_date) ?? []
      list.push(e)
      map.set(e.entry_date, list)
    }
    return map
  }, [filteredEntries])

  const recentSubjects = useMemo(() => {
    const set = new Set<string>()
    for (const e of entries) {
      if (e.subject.trim()) set.add(e.subject.trim())
    }
    return Array.from(set)
  }, [entries])

  const stats = useMemo(() => {
    let shared = 0
    for (const e of entries) {
      if (e.show_to_student) shared += 1
    }
    return {
      total: entries.length,
      shared,
      hidden: entries.length - shared,
      subjects: recentSubjects.length,
    }
  }, [entries, recentSubjects])

  const firstWeekdayOffset = useMemo(
    () => new Date(Date.UTC(monthCursor.year, monthCursor.month0, 1)).getUTCDay(),
    [monthCursor.year, monthCursor.month0]
  )

  const monthValue = `${monthCursor.year}-${String(monthCursor.month0 + 1).padStart(2, '0')}`

  const shiftMonth = (delta: number) => {
    setMonthCursor((prev) => {
      const d = new Date(Date.UTC(prev.year, prev.month0 + delta, 1))
      return { year: d.getUTCFullYear(), month0: d.getUTCMonth() }
    })
  }

  const openCreateModal = (dateStr: string) => {
    setEditingEntry(null)
    setActiveDate(dateStr)
    setEntryDialogOpen(true)
  }

  const openEditModal = (entry: WorkDoneEntry) => {
    setEditingEntry(entry)
    setActiveDate(entry.entry_date)
    setEntryDialogOpen(true)
  }

  const handleSave = async (
    draft: WorkDoneDraft,
    options: { bulkMode: WorkDoneBulkMode; selectedWeekdays: number[]; existingId?: string; chapterId?: string | null }
  ) => {
    const baseRow = {
      scope_type: draft.scope_type,
      batch_id: draft.scope_type === 'batch' ? draft.batch_id : null,
      student_id: draft.scope_type === 'student' ? draft.student_id : null,
      chapter_id: draft.scope_type === 'batch' ? options.chapterId ?? null : null,
      start_time: draft.start_time.trim() || null,
      end_time: draft.end_time.trim() || null,
      subject: draft.subject.trim(),
      topic: draft.topic.trim() || null,
      portions_completed: draft.portions_completed.trim() || null,
      pages_completed: draft.pages_completed.trim() || null,
      notes: draft.notes.trim() || null,
      tutor_id: draft.tutor_id || currentUserId || null,
      show_to_student: draft.show_to_student,
      show_subject: draft.show_subject,
      show_timing: draft.show_timing,
      show_topic: draft.show_topic,
      show_portions: draft.show_portions,
      show_pages: draft.show_pages,
      show_tutor: draft.show_tutor,
      show_notes: draft.show_notes,
    }

    if (options.existingId) {
      const { error } = await supabase
        .from('work_done_entries')
        .update({ ...baseRow, entry_date: draft.entry_date })
        .eq('id', options.existingId)
      if (error) throw error
      toast.success('Updated schedule entry')
    } else {
      const [anchorY, anchorM0] = draft.entry_date
        ? [Number(draft.entry_date.slice(0, 4)), Number(draft.entry_date.slice(5, 7)) - 1]
        : [monthCursor.year, monthCursor.month0]
      const dates = expandBulkDates(
        anchorY,
        anchorM0,
        draft.entry_date,
        options.bulkMode,
        options.selectedWeekdays
      )
      const rows: WorkDoneEntryInsert[] = dates.map((d) => ({
        ...baseRow,
        entry_date: d,
      }))
      const { error } = await supabase.from('work_done_entries').insert(rows)
      if (error) throw error
      toast.success(
        rows.length === 1
          ? `Saved entry for ${dates[0]}`
          : `Added ${rows.length} entries for ${MONTH_NAMES[anchorM0]} ${anchorY}`
      )
    }

    if (draft.scope_type !== scope) setScope(draft.scope_type)
    if (draft.scope_type === 'batch' && draft.batch_id && draft.batch_id !== selectedBatchId) {
      setSelectedBatchId(draft.batch_id)
    } else if (draft.scope_type === 'student' && draft.student_id && draft.student_id !== selectedStudentId) {
      setSelectedStudentId(draft.student_id)
    } else {
      await fetchEntries()
    }
  }

  const handleDelete = async (id: string) => {
    const { error } = await supabase.from('work_done_entries').delete().eq('id', id)
    if (error) throw error
    toast.success('Entry deleted')
    await fetchEntries()
  }

  const handleQuickToggleShare = async (entry: WorkDoneEntry, nextShow: boolean) => {
    setTogglingId(entry.id)
    // Optimistic update
    setEntries((prev) => prev.map((e) => (e.id === entry.id ? { ...e, show_to_student: nextShow } : e)))
    const { error } = await supabase
      .from('work_done_entries')
      .update({ show_to_student: nextShow })
      .eq('id', entry.id)
    setTogglingId(null)
    if (error) {
      setEntries((prev) => prev.map((e) => (e.id === entry.id ? { ...e, show_to_student: entry.show_to_student } : e)))
      toast.error(error.message || 'Could not update visibility')
      return
    }
    toast.success(nextShow ? 'Now visible to student/parent account' : 'Hidden from student/parent account')
  }

  const handleBulkVisibility = async (show: boolean) => {
    if (!activeTargetId || entries.length === 0) return
    const verb = show ? 'share all entries in this month with student/parent accounts (using each entry’s privacy checkboxes)' : 'hide all entries in this month from student/parent accounts'
    if (!window.confirm(`Are you sure you want to ${verb}?`)) return

    const ids = entries.map((e) => e.id)
    const { error } = await supabase
      .from('work_done_entries')
      .update({ show_to_student: show })
      .in('id', ids)
    if (error) {
      toast.error(error.message || 'Bulk update failed')
      return
    }
    toast.success(show ? `Shared ${ids.length} entries` : `Hid ${ids.length} entries`)
    await fetchEntries()
  }

  const handleCopyPreviousMonth = async () => {
    if (!activeTargetId) return
    const prevDate = new Date(Date.UTC(monthCursor.year, monthCursor.month0 - 1, 1))
    const fromLabel = `${MONTH_NAMES[prevDate.getUTCMonth()]} ${prevDate.getUTCFullYear()}`
    const toLabel = `${MONTH_NAMES[monthCursor.month0]} ${monthCursor.year}`
    if (
      !window.confirm(
        `Copy all entries from ${fromLabel} into ${toLabel} as hidden drafts? Portions and page numbers will be cleared so you can update them.`
      )
    ) {
      return
    }

    setCopying(true)
    try {
      const fromStart = `${prevDate.getUTCFullYear()}-${String(prevDate.getUTCMonth() + 1).padStart(2, '0')}-01`
      const { data, error } = await supabase.rpc('copy_work_done_month', {
        p_scope_type: scope,
        p_batch_id: scope === 'batch' ? activeTargetId : null,
        p_student_id: scope === 'student' ? activeTargetId : null,
        p_from_month: fromStart,
        p_to_month: monthStart,
      })
      if (error) throw error
      toast.success(`Copied ${data ?? 0} entr${Number(data) === 1 ? 'y' : 'ies'} as hidden drafts`)
      await fetchEntries()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to copy previous month')
    } finally {
      setCopying(false)
    }
  }

  const handleCopyLastWeekToMonth = async () => {
    if (!activeTargetId) return
    const srcMonday = previousWeekMonday(todayIso)
    const toLabel = `${MONTH_NAMES[monthCursor.month0]} ${monthCursor.year}`
    if (
      !window.confirm(
        `Copy the week starting ${srcMonday} onto every matching weekday in ${toLabel} as hidden drafts? Portions and page numbers will be cleared.`
      )
    ) {
      return
    }
    setCopying(true)
    try {
      const { data, error } = await supabase.rpc('copy_work_done_week_to_month', {
        p_scope_type: scope,
        p_batch_id: scope === 'batch' ? activeTargetId : null,
        p_student_id: scope === 'student' ? activeTargetId : null,
        p_source_week_start: srcMonday,
        p_target_month: monthStart,
      })
      if (error) throw error
      toast.success(`Copied ${data ?? 0} weekday-aligned entr${Number(data) === 1 ? 'y' : 'ies'} as hidden drafts`)
      await fetchEntries()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to copy last week')
    } finally {
      setCopying(false)
    }
  }

  const handleExportSharedCsv = () => {
    const rows = buildSharedWorkDoneCsvRows(entries, activeScopeLabel)
    if (rows.length === 0) {
      toast.info('No shared entries to export this month')
      return
    }
    const headers = Object.keys(rows[0])
    const csvEscape = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v)
    const csv = [
      headers.join(','),
      ...rows.map((r) => headers.map((h) => csvEscape(r[h] ?? '')).join(',')),
    ].join('\n')
    downloadCSV(csv, `work-done-${monthValue}.csv`)
    toast.success(`Exported ${rows.length} shared entries`)
  }

  const handleCopyWhatsApp = async (items: WorkDoneEntry[], dateLabel: string) => {
    const text = formatWorkDoneWhatsAppMessage(items, activeScopeLabel, dateLabel)
    if (!text) {
      toast.info('Share at least one entry first before copying for WhatsApp')
      return
    }
    try {
      await navigator.clipboard.writeText(text)
      toast.success('Copied student-safe summary for WhatsApp')
    } catch {
      toast.error('Could not copy to clipboard')
    }
  }

  const handleCopyMonthlyWhatsApp = async () => {
    const label = `${MONTH_NAMES[monthCursor.month0]} ${monthCursor.year}`
    const text = formatWorkDoneWhatsAppMonthlyMessage(entries, activeScopeLabel, label)
    if (!text) {
      toast.info('Share at least one entry this month first')
      return
    }
    try {
      await navigator.clipboard.writeText(text)
      toast.success('Copied monthly student-safe summary for WhatsApp')
    } catch {
      toast.error('Could not copy to clipboard')
    }
  }

  const handleCopyYesterdayToDay = async (targetDate: string) => {
    if (!activeTargetId || !targetDate) return
    const srcDate = previousDayIso(targetDate)
    setCopying(true)
    try {
      let query = supabase
        .from('work_done_entries')
        .select('scope_type, batch_id, student_id, chapter_id, start_time, end_time, subject, topic, tutor_id, show_subject, show_timing, show_topic, show_portions, show_pages, show_tutor, show_notes')
        .eq('scope_type', scope)
        .eq('entry_date', srcDate)
      query = scope === 'batch' ? query.eq('batch_id', activeTargetId) : query.eq('student_id', activeTargetId)
      const { data, error } = await query
      if (error) throw error
      const prevRows = (data || []) as Array<Record<string, unknown>>
      if (prevRows.length === 0) {
        toast.info(`No entries found on ${srcDate}`)
        return
      }
      const inserts = prevRows.map((row) => ({
        ...row,
        entry_date: targetDate,
        portions_completed: null,
        pages_completed: null,
        notes: null,
        show_to_student: false,
      }))
      const { error: insertError } = await supabase.from('work_done_entries').insert(inserts)
      if (insertError) throw insertError
      toast.success(`Copied ${inserts.length} draft${inserts.length === 1 ? '' : 's'} from ${srcDate}`)
      await fetchEntries()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to copy yesterday')
    } finally {
      setCopying(false)
    }
  }

  const handleNotifyShared = async (dateLabel: string) => {
    if (!activeTargetId) return
    const sharedCountForDay = dayPanelEntries.filter((e) => e.show_to_student).length
    if (sharedCountForDay === 0) {
      toast.info('Share at least one entry before notifying')
      return
    }
    setNotifying(true)
    try {
      const res = await fetch('/api/notifications/send', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          title: `Work Done Updated (${dateLabel})`,
          message: `${sharedCountForDay} class update${sharedCountForDay === 1 ? '' : 's'} shared for ${activeScopeLabel}.`,
          type: 'class',
          link: '/student/work-done',
          recipients: scope === 'batch' ? [`batch:${activeTargetId}`] : [activeTargetId],
        }),
      })
      if (!res.ok) {
        const body = await res.json().catch(() => ({}))
        throw new Error(body.error || 'Could not send notification')
      }
      toast.success('Notification sent to student/parent account')
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Notification failed')
    } finally {
      setNotifying(false)
    }
  }

  useEffect(() => {
    if (!dayPanelDate || scope !== 'batch' || !selectedBatchId) {
      setAbsentees([])
      return
    }
    let alive = true
    void (async () => {
      const { data } = await supabase
        .from('attendance')
        .select('student_id, profiles:student_id(full_name, email)')
        .eq('batch_id', selectedBatchId)
        .eq('date', dayPanelDate)
        .eq('status', 'absent')
      if (!alive) return
      const names = (data || [])
        .map((row: { profiles: unknown }) => {
          const p = (Array.isArray(row.profiles) ? row.profiles[0] : row.profiles) as { full_name?: string | null; email?: string } | null
          return p?.full_name || p?.email || null
        })
        .filter((n: string | null): n is string => Boolean(n))
      setAbsentees(names)
    })()
    return () => {
      alive = false
    }
  }, [supabase, dayPanelDate, scope, selectedBatchId])

  const activeScopeLabel = useMemo(() => {
    if (scope === 'batch') {
      return batches.find((b) => b.id === selectedBatchId)?.name ?? 'No batch selected'
    }
    return students.find((s) => s.id === selectedStudentId)?.name ?? 'No student selected'
  }, [scope, batches, students, selectedBatchId, selectedStudentId])

  const dayPanelEntries = dayPanelDate ? entriesByDate.get(dayPanelDate) ?? [] : []

  const sortedDatesForList = useMemo(
    () => Array.from(entriesByDate.keys()).sort(),
    [entriesByDate]
  )

  return (
    <div className="space-y-6 pb-12">
      {/* Header Banner */}
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/80 bg-gradient-to-br from-sky-50 via-white to-indigo-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-4">
          <div className="space-y-1.5">
            <div className="inline-flex items-center gap-2 rounded-full border border-sky-200 bg-white/80 px-3 py-1 text-xs font-semibold text-sky-800 dark:border-sky-800 dark:bg-slate-900/70 dark:text-sky-300">
              <BookOpen className="h-3.5 w-3.5" />
              {role === 'admin' ? 'Admin' : 'Tutor'} Schedule &amp; Work Done
            </div>
            <h1 className="text-2xl lg:text-3xl font-bold tracking-tight text-slate-900 dark:text-slate-100">
              Schedule &amp; Work Done Calendar
            </h1>
            <p className="max-w-2xl text-sm text-slate-600 dark:text-slate-300">
              Plan subjects, timings, portions, and page numbers for a batch or individual student — and choose exactly what students and parents see.
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <Button
              onClick={() => openCreateModal(todayIso)}
              disabled={!activeTargetId}
              className="gap-1.5 bg-sky-600 hover:bg-sky-700 text-white"
            >
              <Plus className="h-4 w-4" />
              Add Entry
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={() => void handleCopyLastWeekToMonth()}
              disabled={!activeTargetId || copying}
              className="gap-1.5"
            >
              <Copy className="h-3.5 w-3.5" />
              Copy Week → Month
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={() => void handleCopyPreviousMonth()}
              disabled={!activeTargetId || copying}
              className="gap-1.5"
            >
              <Copy className="h-3.5 w-3.5" />
              {copying ? 'Copying...' : 'Copy Prev. Month'}
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={() => void handleCopyMonthlyWhatsApp()}
              disabled={entries.length === 0}
              className="gap-1.5"
            >
              <MessageCircle className="h-3.5 w-3.5 text-emerald-600" />
              Monthly WhatsApp
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={handleExportSharedCsv}
              disabled={entries.length === 0}
              className="gap-1.5"
            >
              <Download className="h-3.5 w-3.5" />
              Export CSV
            </Button>
          </div>
        </div>
      </section>

      {/* Toolbar */}
      <div className="flex flex-col gap-3 rounded-2xl border border-slate-200/80 bg-white p-4 shadow-sm dark:border-slate-800 dark:bg-slate-900">
        <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-3">
          {/* Scope toggle + picker */}
          <div className="flex flex-wrap items-center gap-2">
            <div className="flex items-center rounded-xl border border-slate-200 bg-slate-100 p-0.5 dark:border-slate-700 dark:bg-slate-800">
              <button
                type="button"
                onClick={() => setScope('batch')}
                className={`flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-semibold transition-all ${
                  scope === 'batch'
                    ? 'bg-white text-slate-900 shadow-2xs dark:bg-slate-900 dark:text-white'
                    : 'text-slate-600 dark:text-slate-400'
                }`}
              >
                <Users className="h-3.5 w-3.5" />
                Batch
              </button>
              <button
                type="button"
                onClick={() => setScope('student')}
                className={`flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-semibold transition-all ${
                  scope === 'student'
                    ? 'bg-white text-slate-900 shadow-2xs dark:bg-slate-900 dark:text-white'
                    : 'text-slate-600 dark:text-slate-400'
                }`}
              >
                <UserRound className="h-3.5 w-3.5" />
                Student
              </button>
            </div>

            {scope === 'batch' ? (
              <select
                aria-label="Select batch"
                value={selectedBatchId || ''}
                onChange={(e) => setSelectedBatchId(e.target.value || null)}
                className="h-9 min-w-[200px] rounded-xl border border-slate-300 bg-slate-50 px-3 text-xs font-medium dark:border-slate-700 dark:bg-slate-800"
              >
                {batches.length === 0 && <option value="">No batches available</option>}
                {batches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name} — {b.subject}
                  </option>
                ))}
              </select>
            ) : (
              <select
                aria-label="Select student"
                value={selectedStudentId || ''}
                onChange={(e) => setSelectedStudentId(e.target.value || null)}
                className="h-9 min-w-[200px] rounded-xl border border-slate-300 bg-slate-50 px-3 text-xs font-medium dark:border-slate-700 dark:bg-slate-800"
              >
                {students.length === 0 && <option value="">No students available</option>}
                {students.map((s) => (
                  <option key={s.id} value={s.id}>
                    {s.name}
                  </option>
                ))}
              </select>
            )}
          </div>

          {/* Month nav */}
          <div className="flex flex-wrap items-center gap-2">
            <Button variant="outline" size="icon" className="h-9 w-9 rounded-xl" onClick={() => shiftMonth(-1)} aria-label="Previous month">
              <ChevronLeft className="h-4 w-4" />
            </Button>
            <input
              type="month"
              aria-label="Select month"
              value={monthValue}
              onChange={(e) => {
                if (/^\d{4}-(0[1-9]|1[0-2])$/.test(e.target.value)) {
                  const [y, m] = e.target.value.split('-').map(Number)
                  setMonthCursor({ year: y, month0: m - 1 })
                }
              }}
              className="h-9 rounded-xl border border-slate-300 bg-slate-50 px-2.5 text-xs font-semibold dark:border-slate-700 dark:bg-slate-800"
            />
            <Button variant="outline" size="icon" className="h-9 w-9 rounded-xl" onClick={() => shiftMonth(1)} aria-label="Next month">
              <ChevronRight className="h-4 w-4" />
            </Button>
            <Button
              variant="ghost"
              size="sm"
              className="h-9 text-xs text-sky-600 dark:text-sky-400"
              onClick={() =>
                setMonthCursor({
                  year: Number(todayIso.slice(0, 4)),
                  month0: Number(todayIso.slice(5, 7)) - 1,
                })
              }
            >
              Today
            </Button>
          </div>
        </div>

        {/* Second row: filter, view switch, bulk visibility */}
        <div className="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-slate-100 dark:border-slate-800">
          <div className="flex flex-wrap items-center gap-1.5">
            {(['all', 'shared', 'hidden'] as const).map((f) => (
              <button
                key={f}
                type="button"
                onClick={() => setVisibilityFilter(f)}
                className={`rounded-full px-3 py-1 text-xs font-medium transition-colors ${
                  visibilityFilter === f
                    ? 'bg-slate-900 text-white dark:bg-slate-100 dark:text-slate-900'
                    : 'bg-slate-100 text-slate-600 hover:bg-slate-200 dark:bg-slate-800 dark:text-slate-300'
                }`}
              >
                {f === 'all' ? `All (${stats.total})` : f === 'shared' ? `Shared (${stats.shared})` : `Hidden (${stats.hidden})`}
              </button>
            ))}
          </div>

          <div className="flex flex-wrap items-center gap-2">
            {entries.length > 0 && (
              <>
                <Button variant="outline" size="sm" className="h-8 text-xs gap-1" onClick={() => void handleBulkVisibility(true)}>
                  <Eye className="h-3.5 w-3.5 text-emerald-600" />
                  Share Month
                </Button>
                <Button variant="outline" size="sm" className="h-8 text-xs gap-1" onClick={() => void handleBulkVisibility(false)}>
                  <EyeOff className="h-3.5 w-3.5 text-amber-600" />
                  Hide Month
                </Button>
              </>
            )}
            <div className="flex items-center rounded-xl border border-slate-200 bg-slate-100 p-0.5 dark:border-slate-700 dark:bg-slate-800">
              <button
                type="button"
                onClick={() => setViewMode('calendar')}
                className={`flex items-center gap-1 rounded-lg px-2.5 py-1 text-xs font-medium ${
                  viewMode === 'calendar' ? 'bg-white shadow-2xs dark:bg-slate-900' : 'text-slate-600 dark:text-slate-400'
                }`}
              >
                <CalendarDays className="h-3.5 w-3.5" />
                Calendar
              </button>
              <button
                type="button"
                onClick={() => setViewMode('list')}
                className={`flex items-center gap-1 rounded-lg px-2.5 py-1 text-xs font-medium ${
                  viewMode === 'list' ? 'bg-white shadow-2xs dark:bg-slate-900' : 'text-slate-600 dark:text-slate-400'
                }`}
              >
                <List className="h-3.5 w-3.5" />
                List
              </button>
            </div>
            <Button variant="ghost" size="icon" className="h-8 w-8" onClick={() => void fetchEntries()} aria-label="Refresh">
              <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
            </Button>
          </div>
        </div>
      </div>

      {/* KPI Strip */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-3">
        {[
          { label: 'Sessions', value: stats.total, color: 'text-sky-600 dark:text-sky-400' },
          { label: 'Shared', value: stats.shared, color: 'text-emerald-600 dark:text-emerald-400' },
          { label: 'Hidden Drafts', value: stats.hidden, color: 'text-amber-600 dark:text-amber-400' },
          { label: 'Subjects', value: stats.subjects, color: 'text-indigo-600 dark:text-indigo-400' },
        ].map((kpi) => (
          <Card key={kpi.label} className="shadow-2xs">
            <CardContent className="p-4">
              <p className="text-xs font-medium text-muted-foreground">{kpi.label}</p>
              <p className={`mt-1 text-2xl font-bold ${kpi.color}`}>{kpi.value}</p>
            </CardContent>
          </Card>
        ))}
      </div>

      {/* Main Content */}
      {!activeTargetId ? (
        <Card>
          <CardContent className="py-12 text-center text-sm text-muted-foreground">
            {scope === 'batch' ? 'No batches assigned yet.' : 'No students available yet.'}
          </CardContent>
        </Card>
      ) : viewMode === 'calendar' ? (
        <Card className="overflow-hidden">
          <CardHeader className="p-4 pb-3 border-b bg-slate-50/70 dark:bg-slate-900/50 flex flex-row items-center justify-between">
            <CardTitle className="text-sm font-semibold">
              {activeScopeLabel} • {MONTH_NAMES[monthCursor.month0]} {monthCursor.year}
            </CardTitle>
            <span className="text-xs text-muted-foreground hidden sm:inline">
              Click a session to edit, or click any day to manage all sessions
            </span>
          </CardHeader>
          <CardContent className="p-2.5 sm:p-4">
            <div className="grid grid-cols-7 gap-1 sm:gap-2 mb-2 text-center">
              {WEEKDAYS.map((wd, i) => (
                <div
                  key={wd}
                  className={`py-1 rounded-lg text-[11px] font-bold ${
                    i === 0
                      ? 'text-rose-600 bg-rose-50/60 dark:bg-rose-950/20 dark:text-rose-400'
                      : 'text-slate-600 bg-slate-100/70 dark:bg-slate-800/60 dark:text-slate-300'
                  }`}
                >
                  {wd}
                </div>
              ))}
            </div>
            <div className="grid grid-cols-7 gap-1 sm:gap-2">
              {Array.from({ length: firstWeekdayOffset }).map((_, idx) => (
                <div
                  key={`pad-${idx}`}
                  className="min-h-[82px] sm:min-h-[112px] rounded-xl border border-dashed border-slate-200/50 bg-slate-50/30 dark:border-slate-800/40 dark:bg-slate-950/20"
                />
              ))}
              {Array.from({ length: totalDays }).map((_, idx) => {
                const day = idx + 1
                const dateStr = `${monthValue}-${String(day).padStart(2, '0')}`
                const dayEntries = entriesByDate.get(dateStr) ?? []
                const isToday = dateStr === todayIso

                return (
                  <div
                    key={dateStr}
                    onClick={() => (dayEntries.length > 0 ? setDayPanelDate(dateStr) : openCreateModal(dateStr))}
                    className={`group min-h-[82px] sm:min-h-[112px] rounded-xl border p-1.5 sm:p-2 cursor-pointer transition-all flex flex-col gap-1 ${
                      isToday
                        ? 'border-sky-500 bg-sky-50/40 ring-2 ring-sky-500/20 dark:bg-sky-950/20'
                        : dayEntries.length > 0
                          ? 'border-slate-200 bg-white hover:border-sky-300 dark:border-slate-800 dark:bg-slate-900'
                          : 'border-dashed border-slate-200 bg-slate-50/40 hover:bg-slate-100/60 dark:border-slate-800 dark:bg-slate-950/30'
                    }`}
                  >
                    <div className="flex items-center justify-between">
                      <span
                        className={`inline-flex h-5 w-5 sm:h-6 sm:w-6 items-center justify-center rounded-full text-[11px] font-bold ${
                          isToday ? 'bg-sky-600 text-white' : 'text-slate-700 dark:text-slate-200'
                        }`}
                      >
                        {day}
                      </span>
                      <button
                        type="button"
                        aria-label={`Add entry for ${dateStr}`}
                        onClick={(ev) => {
                          ev.stopPropagation()
                          openCreateModal(dateStr)
                        }}
                        className="rounded p-0.5 text-slate-400 opacity-70 sm:opacity-0 sm:group-hover:opacity-100 hover:bg-sky-100 hover:text-sky-700 dark:hover:bg-sky-950"
                      >
                        <Plus className="h-3.5 w-3.5" />
                      </button>
                    </div>

                    <div className="space-y-1 flex-1 overflow-hidden">
                      {dayEntries.slice(0, 3).map((e) => (
                        <button
                          key={e.id}
                          type="button"
                          onClick={(ev) => {
                            ev.stopPropagation()
                            openEditModal(e)
                          }}
                          className={`w-full text-left rounded-md px-1.5 py-0.5 text-[10px] leading-tight transition-colors flex items-center gap-1 ${
                            e.show_to_student
                              ? 'bg-emerald-100/90 text-emerald-900 hover:bg-emerald-200 dark:bg-emerald-950/70 dark:text-emerald-200'
                              : 'bg-amber-100/90 text-amber-900 hover:bg-amber-200 dark:bg-amber-950/70 dark:text-amber-200'
                          }`}
                        >
                          {e.show_to_student ? (
                            <Eye className="h-2.5 w-2.5 shrink-0" />
                          ) : (
                            <EyeOff className="h-2.5 w-2.5 shrink-0" />
                          )}
                          <span className="truncate font-semibold">{e.subject}</span>
                        </button>
                      ))}
                      {dayEntries.length > 3 && (
                        <p className="text-[10px] font-medium text-sky-600 dark:text-sky-400 px-1">
                          +{dayEntries.length - 3} more
                        </p>
                      )}
                    </div>
                  </div>
                )
              })}
            </div>
          </CardContent>
        </Card>
      ) : (
        <Card>
          <CardHeader className="p-4 border-b">
            <CardTitle className="text-sm font-semibold">
              {activeScopeLabel} • {MONTH_NAMES[monthCursor.month0]} {monthCursor.year}
            </CardTitle>
          </CardHeader>
          <CardContent className="p-4 space-y-4">
            {sortedDatesForList.length === 0 ? (
              <p className="py-10 text-center text-sm text-muted-foreground">
                No entries for this month yet. Click &ldquo;Add Entry&rdquo; to get started.
              </p>
            ) : (
              sortedDatesForList.map((dateStr) => {
                const dayEntries = entriesByDate.get(dateStr) ?? []
                return (
                  <div key={dateStr} className="space-y-2">
                    <div className="flex items-center justify-between border-b pb-1">
                      <span className="text-xs font-bold uppercase tracking-wide text-slate-600 dark:text-slate-300">
                        {dateStr}
                      </span>
                      <button
                        type="button"
                        onClick={() => openCreateModal(dateStr)}
                        className="text-xs font-medium text-sky-600 hover:underline"
                      >
                        + Add session
                      </button>
                    </div>
                    <div className="space-y-2">
                      {dayEntries.map((entry) => (
                        <EntryRowCard
                          key={entry.id}
                          entry={entry}
                          busy={togglingId === entry.id}
                          onToggleShare={(next) => void handleQuickToggleShare(entry, next)}
                          onEdit={() => openEditModal(entry)}
                          onDelete={() => {
                            if (window.confirm('Delete this entry?')) void handleDelete(entry.id)
                          }}
                        />
                      ))}
                    </div>
                  </div>
                )
              })
            )}
          </CardContent>
        </Card>
      )}

      {/* Day Panel Dialog */}
      <Dialog open={Boolean(dayPanelDate)} onOpenChange={(open) => !open && setDayPanelDate(null)}>
        <DialogContent className="max-w-lg max-h-[85vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center justify-between gap-2 pr-6">
              <span>{dayPanelDate}</span>
              <Button
                size="sm"
                className="h-8 gap-1 text-xs bg-sky-600 hover:bg-sky-700 text-white"
                onClick={() => {
                  const targetDate = dayPanelDate!
                  setDayPanelDate(null)
                  openCreateModal(targetDate)
                }}
              >
                <Plus className="h-3.5 w-3.5" />
                Add Session
              </Button>
            </DialogTitle>
          </DialogHeader>
          <div className="space-y-2.5 pt-2">
            <div className="flex flex-wrap gap-2">
              <Button
                type="button"
                variant="outline"
                size="sm"
                disabled={copying || !dayPanelDate}
                className="h-8 gap-1.5 text-xs"
                onClick={() => dayPanelDate && void handleCopyYesterdayToDay(dayPanelDate)}
              >
                <Copy className="h-3.5 w-3.5" />
                Copy Yesterday
              </Button>
              {dayPanelEntries.length > 0 && (
                <>
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    className="h-8 gap-1.5 text-xs"
                    onClick={() => void handleCopyWhatsApp(dayPanelEntries, dayPanelDate || '')}
                  >
                    <MessageCircle className="h-3.5 w-3.5 text-emerald-600" />
                    Copy for WhatsApp
                  </Button>
                  <Button
                    type="button"
                    variant="outline"
                    size="sm"
                    disabled={notifying}
                    className="h-8 gap-1.5 text-xs"
                    onClick={() => void handleNotifyShared(dayPanelDate || '')}
                  >
                    <Bell className="h-3.5 w-3.5 text-sky-600" />
                    {notifying ? 'Sending...' : 'Notify Shared'}
                  </Button>
                </>
              )}
            </div>
            {absentees.length > 0 && (
              <div className="rounded-lg border border-amber-200 bg-amber-50/70 px-3 py-2 text-xs text-amber-900 dark:border-amber-900/50 dark:bg-amber-950/30 dark:text-amber-200">
                <span className="font-semibold">Absent on this day ({absentees.length}): </span>
                {absentees.join(', ')}
              </div>
            )}
            {dayPanelEntries.length === 0 ? (
              <p className="py-6 text-center text-sm text-muted-foreground">No sessions on this day.</p>
            ) : (
              dayPanelEntries.map((entry) => (
                <EntryRowCard
                  key={entry.id}
                  entry={entry}
                  busy={togglingId === entry.id}
                  onToggleShare={(next) => void handleQuickToggleShare(entry, next)}
                  onEdit={() => {
                    setDayPanelDate(null)
                    openEditModal(entry)
                  }}
                  onDelete={() => {
                    if (window.confirm('Delete this entry?')) void handleDelete(entry.id)
                  }}
                />
              ))
            )}
          </div>
        </DialogContent>
      </Dialog>

      {/* Entry Create / Edit Dialog */}
      <WorkDoneEntryDialog
        isOpen={entryDialogOpen}
        onClose={() => setEntryDialogOpen(false)}
        initialDate={activeDate}
        initialScope={scope}
        initialBatchId={selectedBatchId}
        initialStudentId={selectedStudentId}
        currentUserId={currentUserId}
        batches={batches}
        students={students}
        tutors={tutors}
        recentSubjects={recentSubjects}
        existingEntry={editingEntry}
        onSave={handleSave}
        onDelete={handleDelete}
      />
    </div>
  )
}

function EntryRowCard({
  entry,
  busy,
  onToggleShare,
  onEdit,
  onDelete,
}: {
  entry: WorkDoneEntry
  busy: boolean
  onToggleShare: (next: boolean) => void
  onEdit: () => void
  onDelete: () => void
}) {
  const timeRange = formatWorkDoneTimeRange(entry.start_time, entry.end_time)
  const visibleCount = countVisibleFields(entry)

  return (
    <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-800 dark:bg-slate-900 space-y-2">
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <span className="font-semibold text-sm text-slate-900 dark:text-slate-100">
              {entry.subject}
            </span>
            {timeRange && (
              <span className="rounded-md bg-slate-100 px-1.5 py-0.5 text-[11px] font-medium text-slate-600 dark:bg-slate-800 dark:text-slate-300">
                {timeRange}
              </span>
            )}
            <span
              className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[10px] font-semibold ${
                entry.show_to_student
                  ? 'bg-emerald-100 text-emerald-800 dark:bg-emerald-950/70 dark:text-emerald-300'
                  : 'bg-amber-100 text-amber-800 dark:bg-amber-950/70 dark:text-amber-300'
              }`}
            >
              {entry.show_to_student ? <Eye className="h-2.5 w-2.5" /> : <EyeOff className="h-2.5 w-2.5" />}
              {entry.show_to_student ? `Shared · ${visibleCount}/${TOTAL_PRIVACY_FIELDS}` : 'Hidden'}
            </span>
          </div>
          {entry.topic && <p className="text-xs font-medium text-sky-700 dark:text-sky-400 mt-0.5">{entry.topic}</p>}
          {entry.portions_completed && (
            <p className="text-xs text-slate-600 dark:text-slate-300 mt-0.5">{entry.portions_completed}</p>
          )}
          <div className="flex flex-wrap gap-x-3 gap-y-0.5 text-[11px] text-muted-foreground mt-1">
            {entry.pages_completed && <span>Pages: {entry.pages_completed}</span>}
            {entry.tutor_name_snapshot && <span>Tutor: {entry.tutor_name_snapshot}</span>}
          </div>
          {entry.notes && (
            <p className="text-[11px] italic text-muted-foreground mt-1">Note: {entry.notes}</p>
          )}
          <p className="text-[10px] text-muted-foreground/80 mt-1">
            Updated {new Date(entry.updated_at).toLocaleString('en-IN', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' })}
          </p>
        </div>
        <div className="flex items-center gap-1 shrink-0">
          <Switch
            checked={entry.show_to_student}
            disabled={busy}
            onCheckedChange={onToggleShare}
            aria-label={entry.show_to_student ? 'Hide from student' : 'Show to student'}
          />
          <Button variant="ghost" size="icon" className="h-8 w-8" onClick={onEdit} aria-label="Edit entry">
            <Edit2 className="h-3.5 w-3.5" />
          </Button>
          <Button variant="ghost" size="icon" className="h-8 w-8 text-red-600" onClick={onDelete} aria-label="Delete entry">
            <Trash2 className="h-3.5 w-3.5" />
          </Button>
        </div>
      </div>
    </div>
  )
}
