import { isGoogleConfigured } from './google-auth'
import { appendRows, ensureSheets, readSheet, SheetRow, writeSheetWithFormat } from './google-sheets'

const FILE_UPLOADS_SHEET = 'File Uploads'
const TRANSACTIONS_SHEET = 'Transactions'

const FILE_UPLOADS_HEADER: SheetRow = [
  'Timestamp',
  'Entity Type',
  'Category',
  'Original File Name',
  'Stored File Name',
  'Storage',
  'View URL',
  'Download URL',
  'Drive File ID',
  'Uploaded By',
  'Uploader Role',
  'Sub Path',
  'Batch ID',
  'Notes',
]

const TRANSACTIONS_HEADER: SheetRow = [
  'Timestamp',
  'Event',
  'Source',
  'Payment ID',
  'Student ID',
  'Paid By',
  'Amount (INR)',
  'Status',
  'Payment Method',
  'Transaction ID',
  'Reference ID',
  'Month',
  'Year',
  'Verified By',
  'Notes',
]

const initializedSheets = new Set<string>()

function fmt(val: string | number | null | undefined): string {
  if (val === null || val === undefined) return ''
  return String(val)
}

async function ensureSheetWithHeader(sheetName: string, header: SheetRow): Promise<void> {
  if (initializedSheets.has(sheetName)) return

  await ensureSheets([sheetName])
  const existingRows = await readSheet(sheetName)

  if (existingRows.length === 0) {
    await writeSheetWithFormat(sheetName, [header])
  }

  initializedSheets.add(sheetName)
}

export interface FileUploadSheetEvent {
  entityType: string
  category: string
  originalName: string
  storedName: string
  storage: 'google_drive' | 'supabase'
  viewUrl: string
  downloadUrl?: string
  driveFileId?: string
  uploadedBy: string
  uploaderRole: string
  subPath: string
  batchId?: string | null
  notes?: string
  timestamp?: string
}

export async function logFileUploadEvent(event: FileUploadSheetEvent): Promise<void> {
  if (!isGoogleConfigured()) return

  try {
    await ensureSheetWithHeader(FILE_UPLOADS_SHEET, FILE_UPLOADS_HEADER)

    const row: SheetRow = [
      event.timestamp || new Date().toISOString(),
      event.entityType,
      event.category,
      event.originalName,
      event.storedName,
      event.storage,
      event.viewUrl,
      event.downloadUrl || '',
      event.driveFileId || '',
      event.uploadedBy,
      event.uploaderRole,
      event.subPath,
      event.batchId || '',
      event.notes || '',
    ]

    await appendRows(FILE_UPLOADS_SHEET, [row])
  } catch (error) {
    console.error('[Sheets Log] Failed to append file upload event:', error)
  }
}

export interface PaymentTransactionSheetEvent {
  event: 'payment_created' | 'payment_verified' | 'payment_attempt' | 'payment_updated'
  source: 'api_record' | 'api_verify' | 'api_attempt' | 'admin_manual' | 'admin_edit' | 'tutor_manual' | 'tutor_verify'
  paymentId: string
  studentId: string
  paidBy?: string | null
  amountPaise: number
  status: string
  paymentMethod?: string | null
  transactionId?: string | null
  referenceId?: string | null
  month?: number | null
  year?: number | null
  verifiedBy?: string | null
  notes?: string | null
  timestamp?: string
}

export async function logPaymentTransactionEvent(event: PaymentTransactionSheetEvent): Promise<void> {
  if (!isGoogleConfigured()) return

  try {
    await ensureSheetWithHeader(TRANSACTIONS_SHEET, TRANSACTIONS_HEADER)

    const amountInr = Number((event.amountPaise / 100).toFixed(2))

    const row: SheetRow = [
      event.timestamp || new Date().toISOString(),
      event.event,
      event.source,
      event.paymentId,
      event.studentId,
      fmt(event.paidBy),
      amountInr,
      event.status,
      fmt(event.paymentMethod),
      fmt(event.transactionId),
      fmt(event.referenceId),
      fmt(event.month),
      fmt(event.year),
      fmt(event.verifiedBy),
      fmt(event.notes),
    ]

    await appendRows(TRANSACTIONS_SHEET, [row])
  } catch (error) {
    console.error('[Sheets Log] Failed to append payment transaction event:', error)
  }
}
