'use client'

import React from 'react'
import { Eye, EyeOff, Lock, Sparkles } from 'lucide-react'
import { Switch } from '@/components/ui/switch'
import { Label } from '@/components/ui/label'
import {
  buildSharedWorkDonePreview,
  countVisibleFields,
  TOTAL_PRIVACY_FIELDS,
  WORK_DONE_PRIVACY_FIELDS,
  type WorkDoneDraft,
  type WorkDonePrivacyFlags,
} from '@/lib/work-done'

interface PrivacyFieldTogglesProps {
  draft: WorkDoneDraft
  tutorName?: string | null
  error?: string
  onChange: (patch: Partial<WorkDonePrivacyFlags>) => void
}

export function PrivacyFieldToggles({
  draft,
  tutorName,
  error,
  onChange,
}: PrivacyFieldTogglesProps) {
  const visibleCount = countVisibleFields(draft)
  const preview = buildSharedWorkDonePreview(draft, tutorName)

  const applyPreset = (preset: 'default' | 'minimal' | 'all') => {
    if (preset === 'default') {
      onChange({
        show_to_student: true,
        show_subject: true,
        show_timing: true,
        show_topic: true,
        show_portions: true,
        show_pages: true,
        show_tutor: true,
        show_notes: false,
      })
    } else if (preset === 'minimal') {
      onChange({
        show_to_student: true,
        show_subject: true,
        show_timing: true,
        show_topic: false,
        show_portions: false,
        show_pages: false,
        show_tutor: false,
        show_notes: false,
      })
    } else {
      onChange({
        show_to_student: true,
        show_subject: true,
        show_timing: true,
        show_topic: true,
        show_portions: true,
        show_pages: true,
        show_tutor: true,
        show_notes: true,
      })
    }
  }

  return (
    <div
      className={`rounded-2xl border p-4 space-y-3 transition-colors ${
        draft.show_to_student
          ? 'border-emerald-300/80 bg-emerald-50/50 dark:border-emerald-800/70 dark:bg-emerald-950/20'
          : 'border-amber-200/80 bg-amber-50/40 dark:border-amber-900/50 dark:bg-amber-950/15'
      }`}
    >
      <div className="flex items-start justify-between gap-3">
        <div className="space-y-0.5">
          <div className="flex items-center gap-2">
            {draft.show_to_student ? (
              <Eye className="h-4 w-4 text-emerald-600 dark:text-emerald-400" />
            ) : (
              <EyeOff className="h-4 w-4 text-amber-600 dark:text-amber-400" />
            )}
            <Label
              htmlFor="work-done-show-student"
              className="text-sm font-semibold text-slate-900 dark:text-slate-100 cursor-pointer"
            >
              Show to Student &amp; Parent
            </Label>
          </div>
          <p className="text-xs text-slate-600 dark:text-slate-400">
            {draft.show_to_student
              ? `Visible (${visibleCount}/${TOTAL_PRIVACY_FIELDS} fields shared). Unchecked fields are hidden on the server.`
              : 'Private draft — only tutors and admins can see this entry.'}
          </p>
        </div>

        <Switch
          id="work-done-show-student"
          checked={draft.show_to_student}
          onCheckedChange={(checked) => onChange({ show_to_student: checked })}
        />
      </div>

      {draft.show_to_student && (
        <div className="space-y-3 pt-2 border-t border-emerald-200/70 dark:border-emerald-900/50">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <span className="inline-flex items-center gap-1.5 text-[11px] font-semibold uppercase tracking-wide text-slate-600 dark:text-slate-300">
              <Lock className="h-3 w-3" />
              Choose what students &amp; parents can see
            </span>
            <div className="flex flex-wrap gap-1.5">
              <button
                type="button"
                onClick={() => applyPreset('default')}
                className="rounded-md border border-slate-200 bg-white px-2 py-0.5 text-[11px] font-medium text-slate-700 hover:bg-slate-100 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-200"
              >
                All except Notes
              </button>
              <button
                type="button"
                onClick={() => applyPreset('minimal')}
                className="rounded-md border border-slate-200 bg-white px-2 py-0.5 text-[11px] font-medium text-slate-700 hover:bg-slate-100 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-200"
              >
                Subject &amp; Time only
              </button>
              <button
                type="button"
                onClick={() => applyPreset('all')}
                className="rounded-md border border-slate-200 bg-white px-2 py-0.5 text-[11px] font-medium text-slate-700 hover:bg-slate-100 dark:border-slate-700 dark:bg-slate-900 dark:text-slate-200"
              >
                Everything
              </button>
            </div>
          </div>

          <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
            {WORK_DONE_PRIVACY_FIELDS.map(({ key, label }) => {
              const active = draft[key]
              return (
                <label
                  key={key}
                  className={`flex items-center gap-2 rounded-lg border px-2.5 py-2 text-xs cursor-pointer transition-all select-none ${
                    active
                      ? 'border-emerald-500 bg-white text-emerald-900 font-medium shadow-2xs dark:border-emerald-600 dark:bg-emerald-950/60 dark:text-emerald-200'
                      : 'border-slate-200 bg-slate-50/70 text-slate-500 dark:border-slate-800 dark:bg-slate-900/50 dark:text-slate-400'
                  }`}
                >
                  <input
                    type="checkbox"
                    checked={active}
                    onChange={(e) => onChange({ [key]: e.target.checked })}
                    className="h-3.5 w-3.5 rounded accent-emerald-600"
                  />
                  <span className="truncate">{label}</span>
                </label>
              )
            })}
          </div>

          <div className="flex items-start gap-2 rounded-xl border border-emerald-200/70 bg-white/80 px-3 py-2 text-xs dark:border-emerald-900/40 dark:bg-slate-900/70">
            <Sparkles className="h-3.5 w-3.5 text-emerald-600 dark:text-emerald-400 mt-0.5 shrink-0" />
            <div className="min-w-0">
              <span className="font-semibold text-slate-700 dark:text-slate-200">Student sees: </span>
              <span className="text-slate-600 dark:text-slate-300 break-words">{preview}</span>
            </div>
          </div>

          {error && <p className="text-xs font-medium text-red-600 dark:text-red-400">{error}</p>}
        </div>
      )}
    </div>
  )
}
