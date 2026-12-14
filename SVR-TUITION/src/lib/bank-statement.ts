import { parseCsvLines } from './student-import'

const feeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ2345679'

function fnv(value: string, seed: number) {
  let hash = seed
  for (let index = 0; index < value.length; index++) {
    hash = Math.imul(hash ^ value.charCodeAt(index), 0x01000193) >>> 0
  }
  return hash
}

export function feeReference(studentId: string, month: number, year: number) {
  let hash = fnv(studentId.toLowerCase(), 0x811c9dc5)
  let code = ''
  for (let index = 0; index < 4; index++) {
    code += feeAlphabet[hash % feeAlphabet.length]
    hash = Math.floor(hash / feeAlphabet.length)
  }
  return `SVR-${code}-${String(month).padStart(2, '0')}${String(year % 100).padStart(2, '0')}`
}

export function bundleReference(studentId: string, months: { month: number; year: number }[]) {
  const first = [...months].sort((a, b) => a.year - b.year || a.month - b.month)[0]
  if (!first) return ''
  return feeReference(studentId, first.month, first.year) + (months.length > 1 ? `M${months.length}` : '')
}

export function normalizeFeeRef(value: string | null) {
  return (value ?? '').toUpperCase().replace(/[^A-Z0-9]/g, '')
}

function parseFeeRef(value: string) {
  for (const match of normalizeFeeRef(value).matchAll(/SVR([A-Z2-9]{4})(\d{2})(\d{2})(?:M(\d{1,2}))?/g)) {
    if (![...match[1]].every(char => feeAlphabet.includes(char)) || Number(match[2]) < 1 || Number(match[2]) > 12 || match[4] === '0') continue
    return `SVR-${match[1]}-${match[2]}${match[3]}${Number(match[4]) > 1 ? `M${Number(match[4])}` : ''}`
  }
  return null
}

export function extractUtr(value: string) {
  const stripped = value.replace(/(?<=\d) (?=\d)/g, '')
  return stripped.match(/(?:UTR|RRN|UPI\s*Ref(?:erence)?(?:\s*No)?|Ref(?:erence)?\s*No|Transaction\s*ID|Txn\s*ID)[^0-9]{0,12}(\d{12})(?!\d)/i)?.[1]
    ?? stripped.match(/(?<!\d)(\d{12})(?!\d)/)?.[1]
}

function lineUtr(narration: string, ref: string) {
  const padded = ref.replace(/\D/g, '').replace(/^0+(?=\d{12}$)/, '')
  return narration.match(/UPI[\s/:\-]*(?:CR|IN|DR|P2P|P2M)?[\s/:\-]*(\d{12})(?!\d)/i)?.[1]
    ?? (padded.length === 12 ? padded : extractUtr(narration) ?? extractUtr(ref)) ?? null
}

function statementDate(raw: string) {
  const value = raw.toLowerCase().replaceAll(',', ' ').replace(/\s+/g, ' ').trim()
  const months = ['jan','feb','mar','apr','may','jun','jul','aug','sep','oct','nov','dec']
  const iso = value.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/)
  const numeric = value.match(/^(\d{1,2})[-/. ](\d{1,2})[-/. ](\d{2,4})(?!\d)/)
  const named = value.match(/^(\d{1,2})[-/. ]?([a-z]{3,})[-/. ]?(\d{2,4})(?!\d)/)
    ?? value.match(/^([a-z]{3,}) (\d{1,2}) (\d{4})/)?.map((part, index, match) => index === 1 ? match[2] : index === 2 ? match[1] : part)
  if (!iso && !numeric && !named) return null
  let day = Number(iso?.[3] ?? numeric?.[1] ?? named?.[1])
  let month = iso || numeric ? Number(iso?.[2] ?? numeric?.[2]) : months.indexOf(named![2].slice(0, 3)) + 1
  let year = Number(iso?.[1] ?? numeric?.[3] ?? named?.[3])
  if (!iso && year < 100) year += 2000
  if (numeric && month > 12 && day <= 12) [day, month] = [month, day]
  if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1 || day > new Date(Date.UTC(year, month, 0)).getUTCDate()) return null
  return `${year}-${String(month).padStart(2,'0')}-${String(day).padStart(2,'0')}`
}

function statementAmount(raw: string) {
  const value = raw.toLowerCase().trim()
  const negative = /dr\.?$/.test(value) || /^\(.*\)$/.test(value)
  const digits = value.replace(/inr|rs\.?|₹|cr\.?$|dr\.?$|[,()\s]/g, '')
  if (!/^[+-]?(?:\d+(?:\.\d*)?|\.\d+)$/.test(digits)) return 0
  const paise = Math.round(Number(digits) * 100) * (negative ? -1 : 1)
  return Math.abs(paise) <= 2147483647 ? paise : 0
}

function detectHeader(cells: string[]) {
  const headers = cells.map(value => value.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim())
  const date = headers.findIndex(value => /(?:date|\bdt$)/.test(value) && !value.includes('value'))
  const indicator = headers.findIndex(value => /^(?:type|dr cr|cr dr|debit credit|credit debit|transaction type|txn type|cr dr indicator)$/.test(value))
  const balance = (value: string) => /\b(?:balance|bal)\b/.test(value)
  const credit = headers.findIndex((value, index) => index !== indicator && !balance(value) && /\b(?:deposit|credit|cr|received|amount credited)\b/.test(value))
  const debit = headers.findIndex((value, index) => index !== indicator && !balance(value) && /\b(?:withdrawal|withdrawl|debit|dr|amount debited)\b/.test(value))
  const amount = headers.findIndex((value, index) => index !== debit && index !== credit && !balance(value) && /\b(?:amount|amt)\b/.test(value))
  const narration = headers.findIndex(value => /\b(?:narration|description|particulars|remarks?|details)\b/.test(value))
  const specific = headers.findIndex(value => /\b(?:utr|rrn)\b/.test(value))
  const ref = specific >= 0 ? specific : headers.findIndex((value, index) => index !== narration && /\b(?:ref|reference|chq|cheque|transaction id|txn id)\b/.test(value))
  const status = headers.findIndex(value => /\bstatus\b/.test(value))
  const anyDate = date >= 0 ? date : headers.findIndex(value => /(?:date|\bdt$)/.test(value))
  const textColumns = headers.flatMap((value, index) => !balance(value) && ![anyDate, credit, debit, amount, indicator, status].includes(index) ? [index] : [])
  return anyDate >= 0 && (credit >= 0 || amount >= 0) ? { date: anyDate, credit, amount, narration, ref, indicator, status, textColumns } : null
}

export type StatementCredit = { line_hash: string; txn_date: string; narration: string; bank_ref: string | null; amount: number; utr: string | null; fee_ref: string | null }

export function parseBankStatement(text: string): { credits: StatementCredit[]; skipped: number } {
  const normalized = text.replace(/^\uFEFF/, '')
  if (/^(?:PK\x03\x04|\uFFFD{2,})/.test(normalized)) throw new Error('Open the workbook and export it as CSV before importing.')
  let rows: string[][]
  if (normalized.trimStart().startsWith('<') && /<t[dh][\s>]/i.test(normalized)) {
    rows = [...normalized.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/gi)].map(row =>
      [...row[1].matchAll(/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/gi)].map(cell => cell[1].replace(/<br\s*\/?>/gi, ' ').replace(/<[^>]+>/g, '').replaceAll('&nbsp;', ' ').replaceAll('&amp;', '&').replace(/\s+/g,' ').trim()),
    )
  } else {
    const physicalLines = normalized.split(/\r\n|\r|\n/)
    const header = physicalLines.slice(0, 40).findIndex(line => [',',';','\t'].some(delimiter => detectHeader(line.split(delimiter))))
    if (header < 0) throw new Error('Could not find a date and credit or amount column.')
    const parsed = parseCsvLines(physicalLines.slice(header).join('\n'))
    if (parsed.problems.length) throw new Error(parsed.problems[0])
    rows = parsed.lines.map(line => line.cells.map(value => value.trim()))
  }
  const index = rows.slice(0, 40).findIndex(row => detectHeader(row))
  const header = index >= 0 ? detectHeader(rows[index]) : null
  if (!header) throw new Error('Could not find a date and credit or amount column.')
  const counts = new Map<string, number>()
  const credits: StatementCredit[] = []
  let skipped = 0
  for (const row of rows.slice(index + 1)) {
    const cell = (column: number) => row[column] ?? ''
    const date = statementDate(cell(header.date))
    const cents = statementAmount(cell(header.credit >= 0 ? header.credit : header.amount))
    const flagged = header.indicator >= 0 && !/^(?:c|cr\.?|credit\b.*|deposit|received)$/i.test(cell(header.indicator))
    if (!date || !cents || /^(?:fail|declined|rejected|reversed|refunded|pending|cancel)/i.test(cell(header.status))
        || (header.credit < 0 && (flagged || (header.indicator < 0 && cents < 0)))) {
      skipped++
      continue
    }
    const narration = header.narration >= 0 ? cell(header.narration) : header.textColumns.map(cell).filter(Boolean).join(' / ')
    const refRaw = cell(header.ref)
    const reference = /^0*$/.test(refRaw) ? '' : refRaw
    const amount = Math.abs(cents)
    const key = `${date}|${amount}|${narration.toUpperCase().replace(/\s+/g, ' ')}|${reference}`
    const count = (counts.get(key) ?? 0) + 1
    counts.set(key, count)
    const content = `${key}#${count}`
    const hash = [0x811c9dc5, 0x050c5d1f].map(seed => fnv(content, seed).toString(16).padStart(8,'0')).join('')
    credits.push({ line_hash: hash, txn_date: date, narration: (narration || '(no description)').slice(0,500), bank_ref: reference.slice(0,80) || null,
      amount, utr: lineUtr(narration, reference), fee_ref: parseFeeRef(`${narration} ${refRaw}`) })
  }
  return { credits, skipped }
}
