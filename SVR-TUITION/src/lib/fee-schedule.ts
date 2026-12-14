import { getISTDateParts } from '@/lib/date-utils'
import type { SupabaseClient } from '@supabase/supabase-js'

type Rules = { due_day: number; grace_days: number; join_cutoff_day: number; late_fee_type: 'none' | 'flat' | 'percent'; late_fee_value: number; late_fee_recurring: boolean; late_fee_cap: number | null; installments_allowed: boolean }
type Plan = { batch_id: string; monthly_fee: number; effective_from: string }
type Override = { custom_fee: number | null; discount_type: 'none' | 'flat' | 'percent'; discount_value: number; label: string | null; valid_from: string; valid_to: string | null }
type Enrollment = { batch_id: string; enrolled_at: string | null; is_active: boolean }

export type FeeSchedule = { rules: Rules | null; plans: Plan[]; overrides: Override[]; enrollments: Enrollment[] }
export type FeeBreakdown = { basePaise: number; discountPaise: number; discountLabel?: string | null; lateFeePaise: number; alreadyPaidPaise: number; fallbackBase: boolean; free: boolean }

const toMonth = (year: number, month: number) => `${year}-${String(month).padStart(2,'0')}`
const monthCode = (year: number, month: number) => year * 12 + month - 1

export async function loadFeeSchedule(client: Pick<SupabaseClient, 'from'>, studentId: string): Promise<FeeSchedule | null> {
  const [rules, enrollments, overrides] = await Promise.all([
    client.from('fee_rules').select('due_day,grace_days,join_cutoff_day,late_fee_type,late_fee_value,late_fee_recurring,late_fee_cap,installments_allowed').eq('id',true).maybeSingle(),
    client.from('enrollments').select('batch_id,enrolled_at,is_active').eq('student_id', studentId).eq('is_active', true),
    client.from('student_fee_overrides').select('custom_fee,discount_type,discount_value,label,valid_from,valid_to').eq('student_id', studentId).order('valid_from', { ascending: false }).order('created_at', { ascending: false }),
  ])
  if (rules.error || enrollments.error || overrides.error) return null
  const ids = [...new Set((enrollments.data ?? []).map(row => row.batch_id))]
  const plans = ids.length ? await client.from('fee_plans').select('batch_id,monthly_fee,effective_from').in('batch_id', ids).order('effective_from', { ascending: false }) : null
  if (plans?.error) return null
  return { rules: rules.data as Rules | null, enrollments: enrollments.data ?? [], overrides: (overrides.data ?? []) as Override[], plans: plans?.data ?? [] }
}

export function priceFee(schedule: FeeSchedule, year: number, month: number, fallback: number): FeeBreakdown {
  const selected = toMonth(year, month)
  const override = schedule.overrides.find(row => row.valid_from.slice(0, 7) <= selected && (!row.valid_to || row.valid_to.slice(0,7) >= selected))
  let hasPlan = false
  let planAmount = 0
  for (const enrollment of schedule.enrollments) {
    if (!enrollment.is_active) continue
    const plan = schedule.plans.find(row => row.batch_id === enrollment.batch_id && row.effective_from.slice(0,7) <= selected)
    if (!plan) continue
    hasPlan = true
    const start = enrollment.enrolled_at ? getISTDateParts(enrollment.enrolled_at) : null
    const first = start ? monthCode(start.year, start.month) + (start.day > (schedule.rules?.join_cutoff_day ?? 15) ? 1 : 0) : 0
    if (first <= monthCode(year,month)) planAmount += plan.monthly_fee
  }
  const basePaise = override?.custom_fee ?? (hasPlan ? planAmount : fallback)
  const discountPaise = override?.discount_type === 'percent' ? Math.round(basePaise * Math.min(override.discount_value,100) / 100)
    : override?.discount_type === 'flat' ? Math.min(basePaise, override.discount_value) : 0
  return {
    basePaise, discountPaise, discountLabel: override?.label, lateFeePaise: 0, alreadyPaidPaise: 0,
    fallbackBase: override?.custom_fee == null && !hasPlan,
    free: override?.custom_fee === 0 || basePaise > 0,
  }
}

export function lateFee(schedule: FeeSchedule, year: number, month: number, net: number, today: { year: number; month: number; day: number }) {
  const rules = schedule.rules
  if (!rules || rules.late_fee_type === 'none' || rules.late_fee_value <= 0 || net <= 0) return 0
  const grace = new Date(Date.UTC(year, month - 1, rules.due_day + rules.grace_days))
  if (Date.UTC(today.year, today.month - 1, today.day) <= grace.getTime()) return 0
  const after = monthCode(today.year, today.month) - monthCode(grace.getUTCFullYear(),grace.getUTCMonth()+1) - (today.day <= grace.getUTCDate() ? 1 : 0)
  const count = rules.late_fee_recurring ? 1 + Math.max(0, after) : 1
  const per = rules.late_fee_type === 'flat' ? rules.late_fee_value : Math.round(net * rules.late_fee_value / 100)
  return rules.late_fee_cap && rules.late_fee_cap > 0 ? Math.min(rules.late_fee_cap, per * count) : per * count
}
