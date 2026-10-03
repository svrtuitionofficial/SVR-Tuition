/**
 * Absentee family alerts — port of the helpers in the Flutter app's `lib/screens/tutor/attendance_screen.dart`.
 * The "already alerted" memory is per batch+date in localStorage (Flutter: `absent-alerts:<batch>:<date>`).
 */
import { formatDisplayDateIST } from '@/lib/date-utils'

export type AbsentStudent = { id: string; full_name: string | null; email: string; phone?: string | null }

export function absenceText(s: Pick<AbsentStudent, 'full_name'>, date: string, batchName: string): string {
  const day = formatDisplayDateIST(`${date}T12:00:00+05:30`, { day: 'numeric', month: 'short', year: 'numeric' })
  return `Dear Parent, ${s.full_name?.trim() ? s.full_name : 'your ward'} was marked absent today (${day}) for ${batchName} at SVR Tuition. Please reach out if this is unexpected.`
}

export function absentAlertKey(batchId: string, date: string): string {
  return `absent-alerts:${batchId}:${date}`
}

/** Per-tutor "Auto-notify absentee families" toggle. */
export function autoNotifyKey(userId: string): string {
  return `tutor-attendance:auto-notify-absent:${userId}`
}

function storage(): Storage | null {
  try {
    return typeof window === 'undefined' ? null : window.localStorage
  } catch {
    return null
  }
}

export function readAlerted(alertKey: string): Set<string> {
  try {
    const raw = storage()?.getItem(alertKey)
    const list = raw ? (JSON.parse(raw) as unknown) : []
    return new Set(Array.isArray(list) ? list.map((x) => String(x)) : [])
  } catch {
    return new Set()
  }
}

/** Remembers alerted student ids so a family is alerted once per day. */
export function rememberAlerted(alertKey: string, ids: string[]): void {
  const next = readAlerted(alertKey)
  for (const id of ids) next.add(id)
  try {
    storage()?.setItem(alertKey, JSON.stringify([...next]))
  } catch {
    // storage blocked: the sheet simply asks again next time
  }
}

export function readAutoNotify(userId: string): boolean {
  try {
    return storage()?.getItem(autoNotifyKey(userId)) === 'true'
  } catch {
    return false
  }
}

export function writeAutoNotify(userId: string, on: boolean): void {
  try {
    storage()?.setItem(autoNotifyKey(userId), on ? 'true' : 'false')
  } catch {
    // ignore
  }
}

/** Body for `POST /api/notifications/send` (push + in-app to the student's linked family). */
export function absenceAlertBody(s: AbsentStudent, date: string, batchName: string) {
  return {
    title: 'Absence alert',
    message: absenceText(s, date, batchName),
    recipients: `family:${s.id}`,
    type: 'class',
    priority: 'high',
    link: '/student/attendance',
  }
}

export async function pushAbsenceAlert(s: AbsentStudent, date: string, batchName: string): Promise<void> {
  const res = await fetch('/api/notifications/send', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(absenceAlertBody(s, date, batchName)),
  })
  if (!res.ok) {
    const data = (await res.json().catch(() => null)) as { error?: string } | null
    throw new Error(data?.error || 'Request failed')
  }
}
