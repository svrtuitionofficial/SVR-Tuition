import { computeChurnRisk, type ChurnInputs } from './churn-risk'
import { createHash } from 'node:crypto'
import { expect, test } from 'vitest'

test.runIf(process.env.SVR_BENCH === '1')('roster benchmark', { timeout: 60000 }, () => {
  const ids = Array.from({ length: 2000 }, (_, i) => String(i))
  const input: ChurnInputs = {
    ids, enrollments: ids.map(student_id => ({ student_id, batch_id: 'b' })),
    homework: Array.from({length: 120}, (_, i) => ({id: i, batch_id: 'b', due_date: String(1000 + (i * 31 % 120))})),
    submitted: new Set(), attendance: ids.flatMap(student_id => Array.from({length: 42}, (_, i) => ({
      student_id, date: i < 21 ? '2026-09-01' : '2026-09-29', status: i % 3 ? 'absent' : 'present'
    }))),
    marks: [], payments: [], today: '2026-10-03', d21: '2026-09-12',
  }
  const output = computeChurnRisk(input)
  expect(output).toHaveLength(ids.length)
  expect(output[0].flags).toEqual(['attendance', 'homework'])
  const samples = Array.from({length: 11}, () => {
    const start = performance.now()
    computeChurnRisk(input)
    return performance.now() - start
  })
  console.log('median ms', samples.sort((a,b) => a-b)[5], createHash('sha256').update(JSON.stringify(output)).digest('hex'))
})
