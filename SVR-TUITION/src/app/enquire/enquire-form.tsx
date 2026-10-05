'use client'

import { useState, type FormEvent } from 'react'

const CLASSES = ['Class 1', 'Class 2', 'Class 3', 'Class 4', 'Class 5', 'Class 6', 'Class 7', 'Class 8', 'Class 9', 'Class 10', 'Class 11', 'Class 12', 'Other']
const SUBJECTS = ['Maths', 'Science', 'Physics', 'Chemistry', 'Biology', 'English', 'Social Science', 'Computer Science', 'Accountancy', 'Hindi', 'All subjects']
const BOARDS = ['CBSE', 'State Board', 'ICSE', 'Other']

const field =
  'w-full rounded-xl border border-[#3a3528] bg-[#16150f] px-4 py-3 text-base text-[#f5f1e6] placeholder:text-[#7d7663] outline-none transition focus:border-[#d4a72c] focus:ring-2 focus:ring-[#d4a72c]/30'
const label = 'mb-1.5 block text-sm font-medium text-[#e9e2cf]'

/** 10-digit Indian mobile (accepts +91 / 0 prefixes and spaces), same rule as the server. */
export function normalizeMobile(raw: string): string | null {
  let d = raw.replace(/[\s\-().]/g, '')
  if (d.startsWith('+91')) d = d.slice(3)
  else if (d.length === 12 && d.startsWith('91')) d = d.slice(2)
  else if (d.length === 11 && d.startsWith('0')) d = d.slice(1)
  return /^[6-9]\d{9}$/.test(d) ? d : null
}

export function EnquireForm({ initialRef }: { initialRef: string }) {
  const [form, setForm] = useState({ name: '', standard: '', board: '', parentName: '', phone: '', area: '', message: '', referralCode: initialRef, website: '' })
  const [subjects, setSubjects] = useState<string[]>([])
  const [consent, setConsent] = useState(false)
  const [errors, setErrors] = useState<Record<string, string>>({})
  const [state, setState] = useState<'idle' | 'sending' | 'done'>('idle')
  const [serverError, setServerError] = useState('')

  const set = (k: keyof typeof form) => (e: { target: { value: string } }) => setForm((f) => ({ ...f, [k]: e.target.value }))
  const toggle = (s: string) => setSubjects((list) => (list.includes(s) ? list.filter((x) => x !== s) : [...list, s]))

  async function submit(e: FormEvent) {
    e.preventDefault()
    const next: Record<string, string> = {}
    if (form.name.trim().length < 2) next.name = 'Enter the student name'
    if (!form.standard) next.standard = 'Choose the class'
    if (!normalizeMobile(form.phone)) next.phone = 'Enter a valid 10-digit mobile number'
    if (!consent) next.consent = 'Please tick this so we can call you'
    setErrors(next)
    setServerError('')
    if (Object.keys(next).length) return
    setState('sending')
    try {
      const res = await fetch('/api/admissions/enquire', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ...form, subjects, consent }),
      })
      const json = (await res.json().catch(() => ({}))) as { error?: string }
      if (!res.ok) throw new Error(json.error || 'Could not send your enquiry. Please try again.')
      setState('done')
    } catch (err) {
      setServerError(err instanceof Error ? err.message : 'Could not send your enquiry. Please try again.')
      setState('idle')
    }
  }

  if (state === 'done') {
    return (
      <div className="rounded-2xl border border-[#d4a72c]/40 bg-[#16150f] p-6 text-center" role="status">
        <div className="mx-auto mb-3 flex h-12 w-12 items-center justify-center rounded-full bg-[#d4a72c] text-2xl font-bold text-[#0b0b0a]">✓</div>
        <h2 className="text-xl font-bold">Thank you!</h2>
        <p className="mt-2 text-sm text-[#cfc8b6]">We have received your enquiry for {form.name.trim()}. Our team will call you on {normalizeMobile(form.phone)} soon.</p>
      </div>
    )
  }

  return (
    <form onSubmit={submit} noValidate className="space-y-4 rounded-2xl border border-[#2a271d] bg-[#11100c] p-5 sm:p-6">
      <div>
        <label htmlFor="name" className={label}>
          Student name <span className="text-[#d4a72c]">*</span>
        </label>
        <input id="name" autoComplete="name" className={field} value={form.name} onChange={set('name')} maxLength={80} aria-invalid={!!errors.name} />
        {errors.name && <p className="mt-1 text-sm text-[#f87171]">{errors.name}</p>}
      </div>

      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <div>
          <label htmlFor="standard" className={label}>
            Class <span className="text-[#d4a72c]">*</span>
          </label>
          <select id="standard" className={field} value={form.standard} onChange={set('standard')} aria-invalid={!!errors.standard}>
            <option value="">Select class</option>
            {CLASSES.map((c) => (
              <option key={c}>{c}</option>
            ))}
          </select>
          {errors.standard && <p className="mt-1 text-sm text-[#f87171]">{errors.standard}</p>}
        </div>
        <div>
          <label htmlFor="board" className={label}>
            Board
          </label>
          <select id="board" className={field} value={form.board} onChange={set('board')}>
            <option value="">Select board</option>
            {BOARDS.map((c) => (
              <option key={c}>{c}</option>
            ))}
          </select>
        </div>
      </div>

      <fieldset>
        <legend className={label}>Subjects needed</legend>
        <div className="flex flex-wrap gap-2">
          {SUBJECTS.map((s) => {
            const on = subjects.includes(s)
            return (
              <button
                type="button"
                key={s}
                onClick={() => toggle(s)}
                aria-pressed={on}
                className={`min-h-[40px] rounded-full border px-3.5 text-sm transition ${on ? 'border-[#d4a72c] bg-[#d4a72c] font-semibold text-[#0b0b0a]' : 'border-[#3a3528] text-[#e9e2cf] hover:border-[#d4a72c]/60'}`}
              >
                {s}
              </button>
            )
          })}
        </div>
      </fieldset>

      <div>
        <label htmlFor="parentName" className={label}>
          Parent name
        </label>
        <input id="parentName" className={field} value={form.parentName} onChange={set('parentName')} maxLength={80} />
      </div>

      <div>
        <label htmlFor="phone" className={label}>
          Mobile number <span className="text-[#d4a72c]">*</span>
        </label>
        <div className="flex">
          <span className="flex items-center rounded-l-xl border border-r-0 border-[#3a3528] bg-[#1d1b14] px-3 text-[#cfc8b6]">+91</span>
          <input
            id="phone"
            type="tel"
            inputMode="numeric"
            autoComplete="tel-national"
            className={`${field} rounded-l-none`}
            value={form.phone}
            onChange={set('phone')}
            maxLength={14}
            placeholder="98765 43210"
            aria-invalid={!!errors.phone}
          />
        </div>
        {errors.phone && <p className="mt-1 text-sm text-[#f87171]">{errors.phone}</p>}
      </div>

      <div>
        <label htmlFor="area" className={label}>
          Area / locality
        </label>
        <input id="area" className={field} value={form.area} onChange={set('area')} maxLength={120} />
      </div>

      <div>
        <label htmlFor="message" className={label}>
          Anything we should know?
        </label>
        <textarea id="message" rows={3} className={field} value={form.message} onChange={set('message')} maxLength={500} />
      </div>

      <div>
        <label htmlFor="referralCode" className={label}>
          Referral code
        </label>
        <input id="referralCode" className={`${field} uppercase`} value={form.referralCode} onChange={set('referralCode')} maxLength={40} />
      </div>

      {/* Honeypot: hidden from people, filled by bots. */}
      <div aria-hidden="true" className="absolute -left-[9999px] h-0 w-0 overflow-hidden">
        <label htmlFor="website">Website</label>
        <input id="website" tabIndex={-1} autoComplete="off" value={form.website} onChange={set('website')} />
      </div>

      <label className="flex cursor-pointer items-start gap-3 text-sm text-[#cfc8b6]">
        <input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} className="mt-0.5 h-5 w-5 shrink-0 accent-[#d4a72c]" />
        <span>I agree that SVR Tuition may call or WhatsApp me about admission.</span>
      </label>
      {errors.consent && <p className="-mt-2 text-sm text-[#f87171]">{errors.consent}</p>}

      {serverError && (
        <p className="rounded-xl border border-[#f87171]/40 bg-[#f87171]/10 px-4 py-3 text-sm text-[#fca5a5]" role="alert">
          {serverError}
        </p>
      )}

      <button
        type="submit"
        disabled={state === 'sending'}
        className="flex min-h-[52px] w-full items-center justify-center rounded-xl bg-[#d4a72c] text-base font-bold text-[#0b0b0a] transition hover:bg-[#e2b94a] disabled:opacity-60"
      >
        {state === 'sending' ? 'Sending…' : 'Send enquiry'}
      </button>
    </form>
  )
}
