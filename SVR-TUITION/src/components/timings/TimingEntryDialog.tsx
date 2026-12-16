'use client'

import React, { useState, useEffect } from 'react'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Switch } from '@/components/ui/switch'
import {
  Sun,
  Moon,
  Calendar,
  Sparkles,
  Copy,
  Trash2,
  Check,
  AlertCircle,
  Clock,
  Layers,
  Palmtree,
  CalendarRange
} from 'lucide-react'
import {
  TuitionTiming,
  TuitionTimingInsert
} from '@/types/database'
import {
  BatchOption,
  MORNING_PRESETS,
  EVENING_PRESETS,
  formatTimeDisplay
} from '@/types/timings'
import { toast } from 'sonner'

interface TimingEntryDialogProps {
  isOpen: boolean
  onClose: () => void
  date: string // YYYY-MM-DD
  batches: BatchOption[]
  selectedBatchId: string | null
  existingTiming?: TuitionTiming | null
  onSave: (
    timingData: Partial<TuitionTimingInsert>,
    bulkOption?: 'single' | 'weekdays' | 'saturdays' | 'all-month'
  ) => Promise<void>
  onDelete?: (id: string) => Promise<void>
  canDelete?: boolean
}

export function TimingEntryDialog({
  isOpen,
  onClose,
  date,
  batches,
  selectedBatchId,
  existingTiming,
  onSave,
  onDelete,
  canDelete = true,
}: TimingEntryDialogProps) {
  const [batchId, setBatchId] = useState<string | null>(selectedBatchId)
  const [isHoliday, setIsHoliday] = useState(false)
  const [holidayReason, setHolidayReason] = useState('')

  // Morning session state
  const [morningActive, setMorningActive] = useState(true)
  const [morningStart, setMorningStart] = useState('06:00')
  const [morningEnd, setMorningEnd] = useState('08:00')
  const [morningSubject, setMorningSubject] = useState('')
  const [morningNotes, setMorningNotes] = useState('')

  // Evening session state
  const [eveningActive, setEveningActive] = useState(true)
  const [eveningStart, setEveningStart] = useState('17:30')
  const [eveningEnd, setEveningEnd] = useState('20:30')
  const [eveningSubject, setEveningSubject] = useState('')
  const [eveningNotes, setEveningNotes] = useState('')

  // Bulk fill helper state
  const [bulkMode, setBulkMode] = useState<'single' | 'weekdays' | 'saturdays' | 'all-month'>('single')
  const [isSaving, setIsSaving] = useState(false)
  const [isDeleting, setIsDeleting] = useState(false)

  // Populate when dialog opens or existingTiming/date changes
  useEffect(() => {
    setBatchId(selectedBatchId)

    if (existingTiming) {
      setIsHoliday(existingTiming.is_holiday || false)
      setHolidayReason(existingTiming.holiday_reason || '')
      setMorningActive(existingTiming.morning_active !== false)
      setMorningStart(existingTiming.morning_start_time || '06:00')
      setMorningEnd(existingTiming.morning_end_time || '08:00')
      setMorningSubject(existingTiming.morning_subject || '')
      setMorningNotes(existingTiming.morning_notes || '')
      setEveningActive(existingTiming.evening_active !== false)
      setEveningStart(existingTiming.evening_start_time || '17:30')
      setEveningEnd(existingTiming.evening_end_time || '20:30')
      setEveningSubject(existingTiming.evening_subject || '')
      setEveningNotes(existingTiming.evening_notes || '')
    } else {
      // Default initial values for new entry
      const dateObj = new Date(date + 'T00:00:00')
      const isSunday = dateObj.getDay() === 0
      setIsHoliday(isSunday)
      setHolidayReason(isSunday ? 'Sunday Holiday' : '')
      setMorningActive(!isSunday)
      setMorningStart('06:00')
      setMorningEnd('08:00')
      setMorningSubject('')
      setMorningNotes('')
      setEveningActive(!isSunday)
      setEveningStart('17:30')
      setEveningEnd('20:30')
      setEveningSubject('')
      setEveningNotes('')
    }
    setBulkMode('single')
  }, [existingTiming, date, selectedBatchId, isOpen])

  const formattedDateString = React.useMemo(() => {
    try {
      const d = new Date(date + 'T00:00:00')
      return d.toLocaleDateString('en-IN', {
        weekday: 'long',
        year: 'numeric',
        month: 'long',
        day: 'numeric',
      })
    } catch {
      return date
    }
  }, [date])

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    setIsSaving(true)

    try {
      const payload: Partial<TuitionTimingInsert> = {
        batch_id: batchId || null,
        date,
        is_holiday: isHoliday,
        holiday_reason: isHoliday ? holidayReason.trim() : null,
        morning_active: !isHoliday && morningActive,
        morning_start_time: !isHoliday && morningActive ? morningStart : null,
        morning_end_time: !isHoliday && morningActive ? morningEnd : null,
        morning_subject: !isHoliday && morningActive ? morningSubject.trim() || null : null,
        morning_notes: !isHoliday && morningActive ? morningNotes.trim() || null : null,
        evening_active: !isHoliday && eveningActive,
        evening_start_time: !isHoliday && eveningActive ? eveningStart : null,
        evening_end_time: !isHoliday && eveningActive ? eveningEnd : null,
        evening_subject: !isHoliday && eveningActive ? eveningSubject.trim() || null : null,
        evening_notes: !isHoliday && eveningActive ? eveningNotes.trim() || null : null,
      }

      await onSave(payload, bulkMode)
      onClose()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to save tuition timings')
    } finally {
      setIsSaving(false)
    }
  }

  const handleDelete = async () => {
    if (!existingTiming?.id || !onDelete) return
    if (!confirm('Are you sure you want to remove tuition timings for this date?')) return

    setIsDeleting(true)
    try {
      await onDelete(existingTiming.id)
      onClose()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to delete tuition timings')
    } finally {
      setIsDeleting(false)
    }
  }

  const handleApplyDefaultPreset = () => {
    setIsHoliday(false)
    setMorningActive(true)
    setMorningStart('06:00')
    setMorningEnd('08:00')
    setEveningActive(true)
    setEveningStart('17:30')
    setEveningEnd('20:30')
    toast.success('Applied standard SVR tuition default timings')
  }

  return (
    <Dialog open={isOpen} onOpenChange={(open) => !open && onClose()}>
      <DialogContent className="max-w-2xl max-h-[90vh] overflow-y-auto p-0 gap-0 border-slate-200 dark:border-slate-800">
        <DialogHeader className="p-6 pb-4 border-b border-slate-200/80 dark:border-slate-800 bg-gradient-to-br from-slate-50 to-white dark:from-slate-950 dark:to-slate-900">
          <div className="flex items-center gap-2 mb-1">
            <div className="inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-full text-xs font-semibold bg-emerald-100 text-emerald-800 dark:bg-emerald-950/60 dark:text-emerald-300">
              <Clock className="w-3.5 h-3.5" />
              Tuition Schedule
            </div>
            {batchId ? (
              <span className="text-xs text-slate-500 dark:text-slate-400">
                • Batch Specific
              </span>
            ) : (
              <span className="text-xs text-slate-500 dark:text-slate-400">
                • Center-Wide General
              </span>
            )}
          </div>
          <DialogTitle className="text-xl font-bold tracking-tight text-slate-900 dark:text-white flex items-center gap-2">
            <Calendar className="w-5 h-5 text-emerald-600 dark:text-emerald-400" />
            {formattedDateString}
          </DialogTitle>
          <p className="text-xs text-slate-500 dark:text-slate-400">
            Set or adjust morning tuition and evening tuition timings for this day.
          </p>
        </DialogHeader>

        <form onSubmit={handleSubmit} className="p-6 space-y-6">
          {/* Batch Selector & Preset Quick Button */}
          <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 p-3.5 rounded-xl border border-slate-200 bg-slate-50/70 dark:border-slate-800 dark:bg-slate-900/50">
            <div className="space-y-1 flex-1">
              <Label className="text-xs font-semibold uppercase text-slate-500 dark:text-slate-400">
                Apply To Batch
              </Label>
              <select
                value={batchId || ''}
                onChange={(e) => setBatchId(e.target.value || null)}
                className="w-full h-9 rounded-lg border border-slate-300 bg-white px-3 py-1.5 text-sm font-medium text-slate-900 shadow-sm focus:border-emerald-500 focus:outline-none focus:ring-1 focus:ring-emerald-500 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-100"
              >
                <option value="">🏫 Center-Wide (General Daily Timing)</option>
                {batches.map((b) => (
                  <option key={b.id} value={b.id}>
                    📚 {b.name} ({b.subject})
                  </option>
                ))}
              </select>
            </div>
            <Button
              type="button"
              variant="outline"
              size="sm"
              onClick={handleApplyDefaultPreset}
              className="h-9 gap-1.5 self-end sm:self-auto text-xs"
            >
              <Sparkles className="w-3.5 h-3.5 text-amber-500" />
              Standard SVR Timings
            </Button>
          </div>

          {/* Holiday / Off Day Toggle */}
          <div className="flex items-start justify-between gap-4 p-4 rounded-xl border border-amber-200/80 bg-amber-50/50 dark:border-amber-900/40 dark:bg-amber-950/20">
            <div className="space-y-1">
              <div className="flex items-center gap-2">
                <Palmtree className="w-4 h-4 text-amber-600 dark:text-amber-400" />
                <Label htmlFor="holiday-switch" className="text-sm font-semibold text-slate-900 dark:text-slate-100 cursor-pointer">
                  Mark as Holiday / Off Day
                </Label>
              </div>
              <p className="text-xs text-slate-600 dark:text-slate-400">
                Tuition will be closed for morning and evening on this day.
              </p>
              {isHoliday && (
                <div className="pt-2">
                  <Input
                    placeholder="Holiday Reason (e.g. Sunday, Diwali, Study Holiday)"
                    value={holidayReason}
                    onChange={(e) => setHolidayReason(e.target.value)}
                    className="h-8 text-xs bg-white dark:bg-slate-900"
                  />
                </div>
              )}
            </div>
            <Switch
              id="holiday-switch"
              checked={isHoliday}
              onCheckedChange={setIsHoliday}
            />
          </div>

          {/* Morning & Evening Sessions (Disabled if Holiday) */}
          {!isHoliday && (
            <div className="space-y-6">
              {/* MORNING TUITION CARD */}
              <div className="relative overflow-hidden rounded-2xl border border-amber-200/70 bg-gradient-to-br from-amber-50/50 via-white to-orange-50/30 p-5 dark:border-amber-900/40 dark:from-slate-950 dark:via-slate-900 dark:to-amber-950/20">
                <div className="flex items-center justify-between gap-3 mb-4">
                  <div className="flex items-center gap-2.5">
                    <div className="p-2 rounded-xl bg-amber-500 text-white shadow-sm">
                      <Sun className="w-4 h-4" />
                    </div>
                    <div>
                      <h4 className="font-semibold text-slate-900 dark:text-slate-100 text-base">
                        Morning Tuition
                      </h4>
                      <p className="text-xs text-slate-500 dark:text-slate-400">
                        {morningActive
                          ? `${formatTimeDisplay(morningStart)} – ${formatTimeDisplay(morningEnd)}`
                          : 'No Morning Tuition'}
                      </p>
                    </div>
                  </div>
                  <div className="flex items-center gap-2">
                    <Label htmlFor="morning-active-switch" className="text-xs text-slate-600 dark:text-slate-400">
                      {morningActive ? 'Active' : 'Off'}
                    </Label>
                    <Switch
                      id="morning-active-switch"
                      checked={morningActive}
                      onCheckedChange={setMorningActive}
                    />
                  </div>
                </div>

                {morningActive && (
                  <div className="space-y-4 pt-1">
                    {/* Time Pickers */}
                    <div className="grid grid-cols-2 gap-4">
                      <div className="space-y-1.5">
                        <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                          Start Time
                        </Label>
                        <Input
                          type="time"
                          value={morningStart}
                          onChange={(e) => setMorningStart(e.target.value)}
                          className="h-10 text-sm font-medium bg-white dark:bg-slate-900"
                          required
                        />
                      </div>
                      <div className="space-y-1.5">
                        <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                          End Time
                        </Label>
                        <Input
                          type="time"
                          value={morningEnd}
                          onChange={(e) => setMorningEnd(e.target.value)}
                          className="h-10 text-sm font-medium bg-white dark:bg-slate-900"
                          required
                        />
                      </div>
                    </div>

                    {/* Quick Presets */}
                    <div className="space-y-1.5">
                      <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400">
                        Quick Morning Presets:
                      </span>
                      <div className="flex flex-wrap gap-1.5">
                        {MORNING_PRESETS.map((preset) => {
                          const isSelected = morningStart === preset.startTime && morningEnd === preset.endTime
                          return (
                            <button
                              key={preset.label}
                              type="button"
                              onClick={() => {
                                setMorningStart(preset.startTime)
                                setMorningEnd(preset.endTime)
                              }}
                              className={`px-2.5 py-1 text-xs rounded-lg font-medium transition-all ${
                                isSelected
                                  ? 'bg-amber-600 text-white shadow-sm'
                                  : 'bg-amber-100/70 text-amber-800 hover:bg-amber-200 dark:bg-amber-950/50 dark:text-amber-300'
                              }`}
                            >
                              {preset.label}
                            </button>
                          )
                        })}
                      </div>
                    </div>

                    <div className="space-y-1.5">
                      <Label htmlFor="morning-subject" className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Morning Subject (Optional)
                      </Label>
                      <Input id="morning-subject" maxLength={200} value={morningSubject} onChange={(e) => setMorningSubject(e.target.value)} placeholder="e.g. Mathematics" className="h-9 text-sm" />
                    </div>
                    <div className="space-y-1.5">
                      <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Morning Session Topic / Notes (Optional)
                      </Label>
                      <Input
                        placeholder="e.g., Mathematics Formula Test & Problem Solving"
                        value={morningNotes}
                        onChange={(e) => setMorningNotes(e.target.value)}
                        className="h-9 text-xs bg-white dark:bg-slate-900"
                      />
                    </div>
                  </div>
                )}
              </div>

              {/* EVENING TUITION CARD */}
              <div className="relative overflow-hidden rounded-2xl border border-indigo-200/70 bg-gradient-to-br from-indigo-50/50 via-white to-sky-50/30 p-5 dark:border-indigo-900/40 dark:from-slate-950 dark:via-slate-900 dark:to-indigo-950/20">
                <div className="flex items-center justify-between gap-3 mb-4">
                  <div className="flex items-center gap-2.5">
                    <div className="p-2 rounded-xl bg-indigo-600 text-white shadow-sm">
                      <Moon className="w-4 h-4" />
                    </div>
                    <div>
                      <h4 className="font-semibold text-slate-900 dark:text-slate-100 text-base">
                        Evening Tuition
                      </h4>
                      <p className="text-xs text-slate-500 dark:text-slate-400">
                        {eveningActive
                          ? `${formatTimeDisplay(eveningStart)} – ${formatTimeDisplay(eveningEnd)}`
                          : 'No Evening Tuition'}
                      </p>
                    </div>
                  </div>
                  <div className="flex items-center gap-2">
                    <Label htmlFor="evening-active-switch" className="text-xs text-slate-600 dark:text-slate-400">
                      {eveningActive ? 'Active' : 'Off'}
                    </Label>
                    <Switch
                      id="evening-active-switch"
                      checked={eveningActive}
                      onCheckedChange={setEveningActive}
                    />
                  </div>
                </div>

                {eveningActive && (
                  <div className="space-y-4 pt-1">
                    {/* Time Pickers */}
                    <div className="grid grid-cols-2 gap-4">
                      <div className="space-y-1.5">
                        <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                          Start Time
                        </Label>
                        <Input
                          type="time"
                          value={eveningStart}
                          onChange={(e) => setEveningStart(e.target.value)}
                          className="h-10 text-sm font-medium bg-white dark:bg-slate-900"
                          required
                        />
                      </div>
                      <div className="space-y-1.5">
                        <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                          End Time
                        </Label>
                        <Input
                          type="time"
                          value={eveningEnd}
                          onChange={(e) => setEveningEnd(e.target.value)}
                          className="h-10 text-sm font-medium bg-white dark:bg-slate-900"
                          required
                        />
                      </div>
                    </div>

                    {/* Quick Presets */}
                    <div className="space-y-1.5">
                      <span className="text-[11px] font-medium text-slate-500 dark:text-slate-400">
                        Quick Evening Presets:
                      </span>
                      <div className="flex flex-wrap gap-1.5">
                        {EVENING_PRESETS.map((preset) => {
                          const isSelected = eveningStart === preset.startTime && eveningEnd === preset.endTime
                          return (
                            <button
                              key={preset.label}
                              type="button"
                              onClick={() => {
                                setEveningStart(preset.startTime)
                                setEveningEnd(preset.endTime)
                              }}
                              className={`px-2.5 py-1 text-xs rounded-lg font-medium transition-all ${
                                isSelected
                                  ? 'bg-indigo-600 text-white shadow-sm'
                                  : 'bg-indigo-100/70 text-indigo-800 hover:bg-indigo-200 dark:bg-indigo-950/50 dark:text-indigo-300'
                              }`}
                            >
                              {preset.label}
                            </button>
                          )
                        })}
                      </div>
                    </div>

                    <div className="space-y-1.5">
                      <Label htmlFor="evening-subject" className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Evening Subject (Optional)
                      </Label>
                      <Input id="evening-subject" maxLength={200} value={eveningSubject} onChange={(e) => setEveningSubject(e.target.value)} placeholder="e.g. Science" className="h-9 text-sm" />
                    </div>
                    <div className="space-y-1.5">
                      <Label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Evening Session Topic / Notes (Optional)
                      </Label>
                      <Input
                        placeholder="e.g., Science Chapter 4 Revision & Doubt Clearing"
                        value={eveningNotes}
                        onChange={(e) => setEveningNotes(e.target.value)}
                        className="h-9 text-xs bg-white dark:bg-slate-900"
                      />
                    </div>
                  </div>
                )}
              </div>
            </div>
          )}

          {/* Bulk Application Options */}
          <div className="space-y-2 rounded-xl border border-slate-200 bg-slate-50/60 p-4 dark:border-slate-800 dark:bg-slate-900/40">
            <div className="flex items-center gap-2 text-xs font-semibold uppercase tracking-wide text-slate-600 dark:text-slate-300">
              <CalendarRange className="w-4 h-4 text-emerald-600 dark:text-emerald-400" />
              Apply Frequency / Repeat for Month
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-3 gap-2 pt-1">
              <label
                className={`flex items-center gap-2 p-2.5 rounded-lg border text-xs cursor-pointer transition-all ${
                  bulkMode === 'single'
                    ? 'border-emerald-500 bg-emerald-50 text-emerald-900 font-medium dark:bg-emerald-950/40 dark:text-emerald-200'
                    : 'border-slate-200 bg-white text-slate-700 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-300'
                }`}
              >
                <input
                  type="radio"
                  name="bulkMode"
                  value="single"
                  checked={bulkMode === 'single'}
                  onChange={() => setBulkMode('single')}
                  className="text-emerald-600 focus:ring-emerald-500"
                />
                <span>Only this single day</span>
              </label>

              <label
                className={`flex items-center gap-2 p-2.5 rounded-lg border text-xs cursor-pointer transition-all ${
                  bulkMode === 'weekdays'
                    ? 'border-emerald-500 bg-emerald-50 text-emerald-900 font-medium dark:bg-emerald-950/40 dark:text-emerald-200'
                    : 'border-slate-200 bg-white text-slate-700 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-300'
                }`}
              >
                <input
                  type="radio"
                  name="bulkMode"
                  value="weekdays"
                  checked={bulkMode === 'weekdays'}
                  onChange={() => setBulkMode('weekdays')}
                  className="text-emerald-600 focus:ring-emerald-500"
                />
                <span>All Mon–Fri weekdays</span>
              </label>

              <label
                className={`flex items-center gap-2 p-2.5 rounded-lg border text-xs cursor-pointer transition-all ${
                  bulkMode === 'saturdays'
                    ? 'border-emerald-500 bg-emerald-50 text-emerald-900 font-medium dark:bg-emerald-950/40 dark:text-emerald-200'
                    : 'border-slate-200 bg-white text-slate-700 dark:border-slate-700 dark:bg-slate-800 dark:text-slate-300'
                }`}
              >
                <input
                  type="radio"
                  name="bulkMode"
                  value="saturdays"
                  checked={bulkMode === 'saturdays'}
                  onChange={() => setBulkMode('saturdays')}
                  className="text-emerald-600 focus:ring-emerald-500"
                />
                <span>All Saturdays this month</span>
              </label>
            </div>
          </div>

          <DialogFooter className="flex flex-col-reverse sm:flex-row items-center justify-between gap-3 pt-3 border-t border-slate-200 dark:border-slate-800">
            {existingTiming?.id && canDelete ? (
              <Button
                type="button"
                variant="destructive"
                size="sm"
                onClick={handleDelete}
                disabled={isDeleting || isSaving}
                className="gap-1.5 text-xs w-full sm:w-auto"
              >
                <Trash2 className="w-3.5 h-3.5" />
                {isDeleting ? 'Deleting...' : 'Remove Entry'}
              </Button>
            ) : (
              <div />
            )}

            <div className="flex items-center gap-2 w-full sm:w-auto justify-end">
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={onClose}
                disabled={isSaving || isDeleting}
                className="text-xs"
              >
                Cancel
              </Button>
              <Button
                type="submit"
                size="sm"
                disabled={isSaving || isDeleting}
                className="gap-1.5 text-xs bg-emerald-600 hover:bg-emerald-700 text-white font-semibold shadow-sm"
              >
                <Check className="w-4 h-4" />
                {isSaving ? 'Saving...' : 'Save Timings'}
              </Button>
            </div>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
