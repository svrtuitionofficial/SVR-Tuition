import { describe, expect, it } from 'vitest'
import { bundleReference, feeReference, parseBankStatement } from './bank-statement'

describe('Flutter-compatible bank reconciliation', () => {
  it('extracts credits from a statement with an account preamble and ignores debits and failed rows', () => {
    const data = parseBankStatement([
      'Example Bank statement', 'A/C holder,Test',
      'Transaction Date;Description;Amount;DR/CR;RRN;Status',
      '04/10/2026;UPI/SVRK7Q20926;1,250.50;CR;0000612345678901;SUCCESS',
      '04/10/2026;Withdrawal;500;DR;;SUCCESS',
      '05/10/2026;Refund;500;CR;;FAILED',
    ].join('\n'))
    expect(data.credits).toMatchObject([{ txn_date: '2026-10-04', amount: 125050, fee_ref: 'SVR-K7Q2-0926', utr: '612345678901' }])
    expect(data.skipped).toBe(2)
  })

  it('keeps repeated identical credits distinct and hashes them consistently across devices', () => {
    const text = 'Date,Narration,Credit,Ref No\n16-Sep-2026,UPI/612345678901,1500,612345678901'
    const first = parseBankStatement(text).credits[0]
    const repeated = parseBankStatement(text + '\n' + text.split('\n')[1]).credits
    expect(repeated[0].line_hash).toBe(first.line_hash)
    expect(repeated[1].line_hash).not.toBe(first.line_hash)
    expect(repeated[0].line_hash).toMatch(/^[a-f0-9]{16}$/)
  })

  it('uses the first fee month in the bundle note even when the selection crosses a year', () => {
    const id = '1c8f1c1e-7de0-492d-bb06-6854c916bffa'
    expect(bundleReference(id,[{ year: 2027, month: 1 },{ year: 2026, month: 12 }])).toBe(feeReference(id,12,2026) + 'M2')
    expect(feeReference(id.toUpperCase(),12,2026)).toBe(feeReference(id,12,2026))
  })
})
