import { describe, expect, it } from 'vitest'
import { certificateTypeLabel, formatIssuedOn, formatPercent, groupToppersByBatch, initialsOf, loadCertificate, loadToppers, normalizeCertificateNumber, type Topper } from './public'

const t = (name: string, batch: string | null, avg: number): Topper => ({ rank: 1, display_name: name, batch_name: batch, avg_percent: avg, best_percent: avg, tests: 2, photo_url: null })

describe('engagement public helpers', () => {
  it('normalises certificate numbers', () => {
    expect(normalizeCertificateNumber(' svr-2026-00012 ')).toBe('SVR-2026-00012')
    expect(normalizeCertificateNumber('SVR-2026-123456')).toBe('SVR-2026-123456')
    expect(normalizeCertificateNumber('SVR-26-1')).toBeNull()
    expect(normalizeCertificateNumber("x' or 1=1")).toBeNull()
    expect(normalizeCertificateNumber(undefined)).toBeNull()
  })

  it('groups toppers by batch, best first, other batches last', () => {
    const g = groupToppersByBatch([t('A B.', 'Maths 10', 80), t('C D.', null, 99), t('E F.', 'Maths 10', 95), t('G.', 'Algebra', 70)])
    expect(g.map((x) => x.batch)).toEqual(['Algebra', 'Maths 10', 'Other batches'])
    expect(g[1].rows.map((r) => r.display_name)).toEqual(['E F.', 'A B.'])
  })

  it('formats labels', () => {
    expect(initialsOf('Asha R.')).toBe('AR')
    expect(initialsOf('Bala')).toBe('B')
    expect(initialsOf('')).toBe('S')
    expect(formatPercent(92)).toBe('92%')
    expect(formatPercent(91.25)).toBe('91.3%')
    expect(formatPercent(null)).toBe('—')
    expect(certificateTypeLabel('topper')).toBe('Topper Award')
    expect(certificateTypeLabel('weird')).toBe('Certificate')
    expect(formatIssuedOn('2026-10-06')).toMatch(/6 Oct 2026/)
  })

  it('reports setup needed when the migration is missing', async () => {
    const db = { rpc: async () => ({ data: null, error: { code: 'PGRST202', message: 'Could not find the function' } }) }
    expect(await loadToppers(db)).toEqual({ ok: false, reason: 'setup' })
    expect(await loadCertificate(db, 'SVR-2026-00001')).toEqual({ ok: false, reason: 'setup' })
    expect(await loadToppers(null)).toEqual({ ok: false, reason: 'unavailable' })
  })

  it('coerces numeric strings from PostgREST', async () => {
    const db = { rpc: async () => ({ data: [{ ...t('A B.', 'X', 0), avg_percent: '91.5', best_percent: '99.0' }], error: null }) }
    const r = await loadToppers(db)
    expect(r.ok && r.data[0].avg_percent).toBe(91.5)
  })
})
