/** Payroll calculation shared with the Flutter payroll data model. All money is in paise. */
export type PayType = 'per_class' | 'per_hour' | 'fixed_monthly' | 'per_student'
export type PayRule = { id: string; tutor_id: string; batch_id: string | null; type: PayType; rate: number; effective_from: string; notes: string | null }
export type Register = { tutor_id: string; batch_id: string; date: string }
export type PayrollBatch = { id: string; name: string; schedule: { time?: string } | null }
export type PayItem = { batch_id: string | null; batch_name: string; type: PayType; rate: number; qty: number; amount: number; estimated?: boolean }
export type Timing = { batch_id: string; date: string; morning_start_time: string | null; morning_end_time: string | null; morning_active: boolean | null; evening_start_time: string | null; evening_end_time: string | null; evening_active: boolean | null; is_holiday: boolean }
type Line = { tutor_id: string; classes: number; minutes: number; students: number; base_amount: number; breakdown: PayItem[]; batch_share: Record<string, number> }

function span(start?: string | null, end?: string | null) {
  function minutes(text?: string | null) {
    const match = text?.trim().match(/^(\d{1,2}):(\d{2})/)
    return match ? Number(match[1]) * 60 + Number(match[2]) : NaN
  }
  return Math.max(0, minutes(end) - minutes(start)) || 0
}

function split(total: number, weights: Map<string, number>) {
  if (!weights.size) return { _unassigned: total }
  const sum = [...weights.values()].reduce((a, b) => a + b, 0)
  const shares = [...weights].sort(([a], [b]) => a.localeCompare(b)).map(([id, weight]) => {
    const exact = total * weight / sum
    const share = Math.floor(exact)
    return { id, share, remainder: exact - share }
  })
  let remainder = total - shares.reduce((acc, item) => acc + item.share, 0)
  shares.sort((a, b) => b.remainder - a.remainder)
  for (const item of shares) {
    if (remainder <= 0) break
    item.share++; remainder--
  }
  return Object.fromEntries(shares.map(item => [item.id, item.share]))
}

export function calculatePayroll({
  rules, registers, batches, assignments, enrollments, timings, tutors, monthEnd,
}: {
  rules: PayRule[]; registers: Register[]; batches: PayrollBatch[]; assignments: { tutor_id: string; batch_id: string }[]
  enrollments: { batch_id: string }[]; timings: Timing[]; tutors: { id: string }[]; monthEnd: string
}): { lines: Line[]; warnings: string[] } {
  const batchMap = new Map(batches.map(batch => [batch.id, batch]))
  const timingMap = new Map(timings.map(timing => [`${timing.batch_id}|${timing.date}`, timing]))
  const seats = new Map<string, number>()
  for (const enrollment of enrollments) seats.set(enrollment.batch_id, (seats.get(enrollment.batch_id) ?? 0) + 1)
  const active = new Set(tutors.map(tutor => tutor.id))
  const eligible = rules.filter(rule => rule.effective_from <= monthEnd).sort((a, b) => b.effective_from.localeCompare(a.effective_from) || b.id.localeCompare(a.id))
  const ids = new Set([...eligible.filter(rule => active.has(rule.tutor_id)).map(rule => rule.tutor_id), ...registers.map(row => row.tutor_id)])
  const warnings: string[] = []
  const lines: Line[] = []

  for (const tutor of ids) {
    const observed = new Map<string, { count: number; minutes: number; estimated: boolean }>()
    const unique = new Set<string>()
    for (const row of registers) {
      if (row.tutor_id !== tutor) continue
      const key = `${row.batch_id}|${row.date}`
      if (unique.has(key)) continue
      unique.add(key)
      const timing = timingMap.get(key)
      const regular = batchMap.get(row.batch_id)?.schedule?.time?.match(/\d{1,2}:\d{2}/g) ?? []
      const actual = timing && !timing.is_holiday
        ? (timing.morning_active === false ? 0 : span(timing.morning_start_time, timing.morning_end_time))
        + (timing.evening_active === false ? 0 : span(timing.evening_start_time, timing.evening_end_time)) : 0
      const duration = actual || span(regular[0], regular[1])
      const current = observed.get(row.batch_id) ?? { count: 0, minutes: 0, estimated: false }
      observed.set(row.batch_id, { count: current.count + 1, minutes: current.minutes + (duration || 60), estimated: current.estimated || !duration })
    }

    const assigned = assignments.filter(row => row.tutor_id === tutor).map(row => row.batch_id)
    const relevant = [...new Set([...observed.keys(), ...assigned])]
    const mine = eligible.filter(rule => rule.tutor_id === tutor)
    const fallback = mine.find(rule => rule.batch_id === null)
    const items: PayItem[] = []
    if (fallback?.type === 'fixed_monthly') items.push({ batch_id: null, batch_name: 'Monthly salary', type: fallback.type, rate: fallback.rate, qty: 1, amount: fallback.rate })

    const share: Record<string, number> = {}
    for (const batchId of relevant) {
      const rule = mine.find(item => item.batch_id === batchId) ?? fallback
      const name = batchMap.get(batchId)?.name || 'Batch'
      const totals = observed.get(batchId)
      if (!rule) {
        if (totals?.count) warnings.push(`${name}: ${totals.count} unpaid classes because no tutor rate is set.`)
        continue
      }
      const qty = rule.type === 'per_class' ? totals?.count ?? 0
        : rule.type === 'per_hour' ? (totals?.minutes ?? 0) / 60
          : rule.type === 'per_student' ? seats.get(batchId) ?? 0
            : rule.batch_id === batchId ? 1 : 0
      if (!qty) continue
      const amount = Math.round(qty * rule.rate)
      const estimated = rule.type === 'per_hour' && totals?.estimated
      if (estimated) warnings.push(`${name}: classes with missing timings were counted as one hour.`)
      items.push({ batch_id: batchId, batch_name: name, type: rule.type, rate: rule.rate, qty: Math.round(qty * 100) / 100, amount, ...(estimated ? { estimated: true } : {}) })
      share[batchId] = amount
    }
    if (!items.length && !observed.size) continue
    if (fallback?.type === 'fixed_monthly' && fallback.rate) {
      const weights = new Map(observed.size ? [...observed].map(([id, item]) => [id, item.count]) : assigned.map(id => [id, 1]))
      for (const [id, sum] of Object.entries(split(fallback.rate, weights))) share[id] = (share[id] ?? 0) + sum
    }
    lines.push({
      tutor_id: tutor, classes: [...observed.values()].reduce((sum, item) => sum + item.count, 0),
      minutes: [...observed.values()].reduce((sum, item) => sum + item.minutes, 0),
      students: relevant.reduce((sum, id) => sum + (seats.get(id) ?? 0), 0),
      base_amount: items.reduce((sum, item) => sum + item.amount, 0), breakdown: items, batch_share: share,
    })
  }
  return { lines, warnings }
}
