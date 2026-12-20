import JSZip from 'jszip'
import { describe, expect, it, vi } from 'vitest'

vi.mock('@/lib/google-drive', () => ({ deleteFileFromDrive: vi.fn(), ensureFolderPath: vi.fn(), listSubfolders: vi.fn(), uploadFileToDriveInParentFolder: vi.fn() }))
vi.mock('@/lib/google-auth', () => ({ isDriveConfigured: () => true }))

import { buildDownload, expiredBackupFolders, exportTables, istDate, zipExport } from './backup'

describe('backup helpers', () => {
  it('does not read export data if the initiating audit record cannot be saved', async () => {
    const select = vi.fn(() => ({
      single: async () => ({ data: null, error: { code: '42501' } }),
    }))
    const from = vi.fn(() => ({ insert: () => ({ select }) }))
    const log = vi.spyOn(console, 'error').mockImplementation(() => {})
    try {
      await expect(buildDownload({ from }, 'owner')).rejects.toThrow('Backup audit record could not be created')
      expect(from.mock.calls).toEqual([['backup_runs']])
    } finally {
      log.mockRestore()
    }
  })

  it('keeps the newest 14 day folders and never touches other folders', () => {
    const folders = [
      { id: 'a', name: '2026-10-06' },
      { id: 'b', name: '2026-09-23' }, // 14th day back: kept
      { id: 'c', name: '2026-09-22' },
      { id: 'd', name: '2026-01-01' },
      { id: 'e', name: 'notes' },
      { id: null, name: '2020-01-01' },
    ]
    expect(expiredBackupFolders(folders, '2026-10-06').map((f) => f.id)).toEqual(['c', 'd'])
  })

  it('IST date rolls over at 18:30 UTC', () => {
    expect(istDate(new Date('2026-10-05T18:29:00Z'))).toBe('2026-10-05')
    expect(istDate(new Date('2026-10-05T18:31:00Z'))).toBe('2026-10-06')
  })

  it('pages every table, skips missing ones and zips one JSON per table + manifest', async () => {
    const big = Array.from({ length: 1000 }, (_, i) => ({ id: i }))
    const db = {
      from(table: string) {
        let from = 0
        const q = {
          select: () => q,
          order: () => q,
          range: (f: number) => {
            from = f
            return q
          },
          then: (resolve: (v: unknown) => void) => {
            if (table === 'profiles') return resolve({ data: from === 0 ? big : [{ id: 1000 }], error: null })
            if (table === 'payments') return resolve({ data: [{ id: 'p', amount: 150000 }], error: null })
            return resolve({ data: null, error: { code: '42P01', message: `relation "${table}" does not exist` } })
          },
        }
        return q
      },
    }
    const exp = await exportTables(db)
    expect(exp.counts).toEqual({ profiles: 1001, payments: 1 })
    expect(exp.skipped).toContain('leads')
    const zip = await JSZip.loadAsync(await zipExport(exp, new Date('2026-10-06T00:00:00Z')))
    expect(Object.keys(zip.files).sort()).toEqual(['manifest.json', 'payments.json', 'profiles.json'])
    expect(JSON.parse(await zip.file('payments.json')!.async('string'))).toEqual([{ id: 'p', amount: 150000 }])
    expect(JSON.parse(await zip.file('manifest.json')!.async('string')).counts.profiles).toBe(1001)
  })

  it('stops at the deadline and reports the cut tables', async () => {
    const db = { from: () => ({ select() { return this }, order() { return this }, range() { return this }, then: (r: (v: unknown) => void) => r({ data: [], error: null }) }) }
    const exp = await exportTables(db, Date.now() - 1)
    expect(Object.keys(exp.counts)).toHaveLength(0)
    expect(exp.truncated[0]).toBe('profiles')
  })
})
