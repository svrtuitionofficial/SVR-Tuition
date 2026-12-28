import { sheets as googleSheets, type sheets_v4 } from '@googleapis/sheets'
import { getGoogleAuth } from './google-auth'
import { getConfiguredSpreadsheetId } from './google-config'

const SHEETS_SCOPES = ['https://www.googleapis.com/auth/spreadsheets']

export type SheetRow = (string | number | boolean | null)[]

function getSheetsClient(): sheets_v4.Sheets {
  const auth = getGoogleAuth(SHEETS_SCOPES)
  return googleSheets({ version: 'v4', auth })
}

function getSpreadsheetId(): string {
  const id = getConfiguredSpreadsheetId()
  if (!id) throw new Error('GOOGLE_SHEETS_SPREADSHEET_ID not set')
  return id
}

/**
 * Write rows to a sheet tab (replaces all existing data).
 * First row should be headers.
 */
export async function writeSheet(sheetName: string, rows: SheetRow[]): Promise<void> {
  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  // Clear existing content
  await sheets.spreadsheets.values.clear({
    spreadsheetId,
    range: `${sheetName}!A1:AZ50000`,
  })

  if (rows.length === 0) return

  await sheets.spreadsheets.values.update({
    spreadsheetId,
    range: `${sheetName}!A1`,
    valueInputOption: 'USER_ENTERED',
    requestBody: { values: rows as string[][] },
  })
}

/**
 * Append rows to the end of a sheet tab.
 */
export async function appendRows(sheetName: string, rows: SheetRow[]): Promise<void> {
  if (rows.length === 0) return

  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  await sheets.spreadsheets.values.append({
    spreadsheetId,
    range: `${sheetName}!A1`,
    valueInputOption: 'USER_ENTERED',
    insertDataOption: 'INSERT_ROWS',
    requestBody: { values: rows as unknown as string[][] },
  })
}

/**
 * Read all rows from a sheet tab.
 */
export async function readSheet(sheetName: string): Promise<string[][]> {
  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  const res = await sheets.spreadsheets.values.get({
    spreadsheetId,
    range: `${sheetName}!A1:AZ50000`,
  })

  return (res.data.values ?? []) as string[][]
}

/**
 * Get spreadsheet metadata: title and all sheet tabs (name + row count).
 */
export async function getSpreadsheetMeta(): Promise<{
  title: string
  sheets: { name: string; rowCount: number; sheetId: number }[]
}> {
  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  const res = await sheets.spreadsheets.get({
    spreadsheetId,
    includeGridData: false,
  })

  return {
    title: res.data.properties?.title ?? 'Untitled',
    sheets: (res.data.sheets ?? []).map((s) => ({
      name: s.properties?.title ?? '',
      rowCount: s.properties?.gridProperties?.rowCount ?? 0,
      sheetId: s.properties?.sheetId ?? 0,
    })),
  }
}

/**
 * Ensure all required tabs exist. Creates any missing ones.
 */
export async function ensureSheets(names: string[]): Promise<void> {
  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  const meta = await getSpreadsheetMeta()
  const existing = new Set(meta.sheets.map((s) => s.name))
  const toCreate = names.filter((n) => !existing.has(n))

  if (toCreate.length === 0) return

  await sheets.spreadsheets.batchUpdate({
    spreadsheetId,
    requestBody: {
      requests: toCreate.map((title) => ({
        addSheet: { properties: { title } },
      })),
    },
  })
}

/**
 * Apply professional formatting to the header row of a sheet:
 * - Dark blue background, white bold text
 * - Frozen first row
 * - Auto-resize columns
 */
export async function formatHeaderRow(sheetName: string, columnCount: number): Promise<void> {
  const sheets = getSheetsClient()
  const spreadsheetId = getSpreadsheetId()

  const meta = await getSpreadsheetMeta()
  const sheet = meta.sheets.find((s) => s.name === sheetName)
  if (!sheet) return

  const sheetId = sheet.sheetId

  await sheets.spreadsheets.batchUpdate({
    spreadsheetId,
    requestBody: {
      requests: [
        // Style header row
        {
          repeatCell: {
            range: {
              sheetId,
              startRowIndex: 0,
              endRowIndex: 1,
              startColumnIndex: 0,
              endColumnIndex: columnCount,
            },
            cell: {
              userEnteredFormat: {
                backgroundColor: { red: 0.18, green: 0.31, blue: 0.58 },
                textFormat: {
                  bold: true,
                  foregroundColor: { red: 1, green: 1, blue: 1 },
                  fontSize: 10,
                },
                horizontalAlignment: 'CENTER',
                verticalAlignment: 'MIDDLE',
              },
            },
            fields: 'userEnteredFormat(backgroundColor,textFormat,horizontalAlignment,verticalAlignment)',
          },
        },
        // Freeze header row
        {
          updateSheetProperties: {
            properties: {
              sheetId,
              gridProperties: { frozenRowCount: 1 },
            },
            fields: 'gridProperties.frozenRowCount',
          },
        },
        // Auto-resize columns
        {
          autoResizeDimensions: {
            dimensions: {
              sheetId,
              dimension: 'COLUMNS',
              startIndex: 0,
              endIndex: columnCount,
            },
          },
        },
      ],
    },
  })
}

/**
 * Write sheet with headers + format in one call.
 */
export async function writeSheetWithFormat(sheetName: string, rows: SheetRow[]): Promise<void> {
  await writeSheet(sheetName, rows)
  if (rows.length > 0) {
    await formatHeaderRow(sheetName, rows[0].length)
  }
}
