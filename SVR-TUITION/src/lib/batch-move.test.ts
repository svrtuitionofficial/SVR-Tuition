import { describe, expect, it } from 'vitest'
import { planBatchMove, seatsNeeded } from './batch-move'

describe('planBatchMove', () => {
  it('splits reactivate / insert / already active and de-duplicates ids', () => {
    const plan = planBatchMove(['s1', 's2', 's3', 's3'], [
      { id: 'e1', student_id: 's1', is_active: true },
      { id: 'e2', student_id: 's2', is_active: false },
    ])
    expect(plan.reactivate).toEqual(['e2'])
    expect(plan.insert).toEqual(['s3'])
    expect(plan.alreadyActive).toBe(1)
    expect(seatsNeeded(plan)).toBe(2)
  })

  it('is empty for no students', () => {
    const plan = planBatchMove([], [])
    expect(plan).toEqual({ reactivate: [], insert: [], alreadyActive: 0 })
    expect(seatsNeeded(plan)).toBe(0)
  })
})
