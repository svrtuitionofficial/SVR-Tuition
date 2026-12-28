import { buildZipBuffer } from '@/lib/fast-zip'
import { runPool } from '@/lib/pool'
import { deleteFileFromDrive, ensureFolderPath, listSubfolders, uploadFileToDriveInParentFolder } from '@/lib/google-drive'
import { isDriveConfigured } from '@/lib/google-auth'
import type { AnyDb } from './auth'

/**
 * Backups: every key table as one JSON array per table inside a zip (+ manifest.json), uploaded PRIVATELY (no
 * public link) to Google Drive "SVR Tuition/SVR Backups/YYYY-MM-DD/", keeping the last [BACKUP_KEEP_DAYS] days.
 * Tables that do not exist yet are skipped; chat messages, notifications and the audit log are left out (volume).
 */
export const BACKUP_TABLES = [
  'profiles', 'batches', 'enrollments', 'batch_tutors', 'parent_student', 'attendance', 'exams', 'marks',
  'homework', 'homework_submissions', 'test_papers', 'test_submissions', 'payments', 'expenses', 'other_income',
  'expense_budgets', 'tuition_timings', 'holidays', 'rooms', 'tutor_pay_rules', 'payroll_runs', 'payroll_lines',
  'approval_requests', 'admin_scopes', 'owner_settings', 'announcements', 'quizzes', 'quiz_submissions', 'doubts',
  'doubt_replies', 'leave_requests', 'student_achievements', 'fee_rules', 'fee_plans', 'student_fee_overrides', 'leads',
  'lead_activities',
] as const

export const BACKUP_KEEP_DAYS = 14
/** Stable paging key for tables whose primary key is not `id`. */
const ORDER_BY: Record<string, string> = { admin_scopes: 'admin_id', expense_budgets: 'category' }
const PAGE = 1000
const MAX_ROWS_PER_TABLE = 300_000

const missingTable = (e: { code?: string; message?: string } | null | undefined) =>
  !!e && /42P01|PGRST205|PGRST204|does not exist|Could not find the table/i.test(`${e.code ?? ''} ${e.message ?? ''}`)

/** IST calendar date (YYYY-MM-DD) of [now]. */
export function istDate(now = new Date()): string {
  return new Date(now.getTime() + 330 * 60_000).toISOString().slice(0, 10)
}

/** Day folders ("YYYY-MM-DD") older than the newest [keepDays] days ending [today]; other names are never touched. */
export function expiredBackupFolders<T extends { id?: string | null; name?: string | null }>(folders: T[], today: string, keepDays = BACKUP_KEEP_DAYS): T[] {
  const cutoff = new Date(`${today}T00:00:00Z`)
  cutoff.setUTCDate(cutoff.getUTCDate() - (keepDays - 1))
  const keepFrom = cutoff.toISOString().slice(0, 10)
  return folders.filter((f) => !!f.id && /^\d{4}-\d{2}-\d{2}$/.test(f.name ?? '') && (f.name as string) < keepFrom)
}

export interface TableExport {
  files: Record<string, string>
  counts: Record<string, number>
  skipped: string[]
  truncated: string[]
}

/** Reads every table page by page (service client), 4 tables concurrently. Stops at [deadline] (ms epoch) and reports what was cut. */
export async function exportTables(db: AnyDb, deadline = Date.now() + 45_000): Promise<TableExport> {
  const out: TableExport = { files: {}, counts: {}, skipped: [], truncated: [] }
  const settled = await runPool([...BACKUP_TABLES], 4, async (table) => {
    if (Date.now() > deadline) {
      return { table, status: 'truncated' as const }
    }
    const rows: unknown[] = []
    let missing = false
    let truncated = false
    for (let from = 0; from < MAX_ROWS_PER_TABLE; from += PAGE) {
      const { data, error } = await db.from(table).select('*').order(ORDER_BY[table] ?? 'id').range(from, from + PAGE - 1)
      if (error) {
        if (missingTable(error) || error.code === '42703') {
          missing = rows.length === 0
          if (!missing) truncated = true
          break
        }
        throw new Error(`${table}: ${error.message}`)
      }
      rows.push(...(data ?? []))
      if (!data || data.length < PAGE) break
      if (Date.now() > deadline) {
        truncated = true
        break
      }
    }
    if (missing) return { table, status: 'skipped' as const }
    return { table, status: truncated ? ('partial' as const) : ('ok' as const), json: JSON.stringify(rows), count: rows.length }
  })

  for (const res of settled) {
    if (res.status === 'rejected') throw res.reason
    const item = res.value
    if (item.status === 'truncated') {
      out.truncated.push(item.table)
    } else if (item.status === 'skipped') {
      out.skipped.push(item.table)
    } else {
      if (item.status === 'partial') out.truncated.push(item.table)
      out.files[`${item.table}.json`] = item.json
      out.counts[item.table] = item.count
    }
  }
  return out
}

export async function zipExport(exp: TableExport, createdAt = new Date()): Promise<Buffer> {
  const entries = [
    {
      name: 'manifest.json',
      data: JSON.stringify(
        {
          app: 'SVR Tuition',
          created_at: createdAt.toISOString(),
          format: 'One JSON array of rows per table (amounts in paise). Restore with the Supabase SQL editor or a script.',
          counts: exp.counts,
          skipped_missing_tables: exp.skipped,
          truncated_by_time_limit: exp.truncated,
        },
        null,
        2
      ),
    },
    ...Object.entries(exp.files).map(([name, content]) => ({ name, data: content })),
  ]
  return buildZipBuffer(entries, { level: 6, date: createdAt, concurrency: 4 })
}

async function recordStart(db: AnyDb, trigger: 'manual' | 'cron' | 'download', userId: string | null): Promise<string> {
  const { data, error } = await db.from('backup_runs').insert({ trigger, triggered_by: userId, status: 'running' }).select('id').single()
  if (error || !data?.id) {
    console.error('[backup] could not record the run:', error?.code)
    throw new Error('Backup audit record could not be created')
  }
  return (data as { id: string }).id
}

async function recordEnd(db: AnyDb, runId: string, patch: Record<string, unknown>) {
  const { error } = await db.from('backup_runs').update({ ...patch, finished_at: new Date().toISOString() }).eq('id', runId)
  if (error) console.warn('[backup] could not update the run:', error.message)
}

export interface BackupResult {
  runId: string
  folderUrl: string | null
  fileUrl: string | null
  sizeBytes: number
  rows: number
  counts: Record<string, number>
  truncated: string[]
  pruned: number
}

const partialNote = (t: string[]) => (t.length ? `Partial: time limit reached before ${t.join(', ')}` : null)

/** Export → zip → private Drive upload → prune old day folders; recorded in backup_runs. */
export async function runDriveBackup(db: AnyDb, opts: { trigger: 'manual' | 'cron'; userId?: string | null; deadline?: number }): Promise<BackupResult> {
  const runId = await recordStart(db, opts.trigger, opts.userId ?? null)
  try {
    if (!isDriveConfigured()) throw new Error('Google Drive is not configured on the server')
    const now = new Date()
    const exp = await exportTables(db, opts.deadline)
    const zip = await zipExport(exp, now)
    const day = istDate(now)
    const folderId = await ensureFolderPath(['SVR Backups', day])
    const stamp = now.toISOString().slice(11, 16).replace(':', '')
    const file = await uploadFileToDriveInParentFolder(folderId, [], zip, `svr-backup-${day}-${stamp}.zip`, 'application/zip', { publicLink: false })
    let pruned = 0
    try {
      const root = await ensureFolderPath(['SVR Backups'])
      for (const f of expiredBackupFolders(await listSubfolders(root), day)) {
        await deleteFileFromDrive(f.id as string)
        pruned++
      }
    } catch (e) {
      console.warn('[backup] pruning old backups failed:', e instanceof Error ? e.message : e)
    }
    const rows = Object.values(exp.counts).reduce((s, n) => s + n, 0)
    const folderUrl = `https://drive.google.com/drive/folders/${folderId}`
    await recordEnd(db, runId, {
      status: 'success',
      table_counts: exp.counts,
      size_bytes: zip.length,
      drive_folder_url: folderUrl,
      drive_file_url: file.viewUrl,
      error: partialNote(exp.truncated),
    })
    return { runId, folderUrl, fileUrl: file.viewUrl, sizeBytes: zip.length, rows, counts: exp.counts, truncated: exp.truncated, pruned }
  } catch (e) {
    const message = e instanceof Error ? e.message : 'Backup failed'
    await recordEnd(db, runId, { status: 'failed', error: message.slice(0, 500) })
    throw e
  }
}

/** Export → zip for a direct download (recorded as a 'download' run). */
export async function buildDownload(db: AnyDb, userId: string, deadline?: number): Promise<{ zip: Buffer; name: string }> {
  const runId = await recordStart(db, 'download', userId)
  try {
    const now = new Date()
    const exp = await exportTables(db, deadline)
    const zip = await zipExport(exp, now)
    await recordEnd(db, runId, { status: 'success', table_counts: exp.counts, size_bytes: zip.length, error: partialNote(exp.truncated) })
    return { zip, name: `svr-backup-${istDate(now)}.zip` }
  } catch (e) {
    await recordEnd(db, runId, { status: 'failed', error: (e instanceof Error ? e.message : 'Export failed').slice(0, 500) })
    throw e
  }
}
