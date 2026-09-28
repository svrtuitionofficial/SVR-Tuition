import { PDFDocument, PDFFont, PDFPage, StandardFonts, rgb } from 'pdf-lib'
import { lateArrivalsLabel, type ReportCardData } from './data'

const A4: [number, number] = [595.28, 841.89]
const M = 40 // page margin
const BRAND = rgb(0.31, 0.275, 0.898) // #4f46e5
const INK = rgb(0.06, 0.09, 0.16)
const MUTED = rgb(0.39, 0.45, 0.55)
const LINE = rgb(0.89, 0.91, 0.94)
const TINT = rgb(0.933, 0.949, 1) // #eef2ff
const SOFT = rgb(0.973, 0.98, 0.988)

/**
 * Standard PDF fonts are WinAnsi only: anything else (Tamil names, ₹, emoji) would throw. Keep Latin-1 and the
 * common typographic marks, spell the rupee out, and replace the rest.
 */
export function pdfSafe(text: string): string {
  return text
    .replace(/₹/g, 'Rs.')
    .replace(/[^\x20-\x7E -ÿ–—‘’“”•…]/g, '?')
}

const rupees = (paise: number) => `Rs. ${(paise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`
const dash = (v: number | null | undefined, suffix = '') => (v == null ? '-' : `${v}${suffix}`)
const num = (v: number | null) => (v == null ? '-' : Number.isInteger(v) ? String(v) : v.toFixed(1))
const ddmmm = (iso: string) => {
  const d = new Date(`${iso.slice(0, 10)}T00:00:00Z`)
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', timeZone: 'UTC' })
}

class Writer {
  page!: PDFPage
  y = 0
  constructor(private doc: PDFDocument, public regular: PDFFont, public bold: PDFFont) {
    this.newPage()
  }

  newPage() {
    this.page = this.doc.addPage(A4)
    this.y = A4[1] - M
  }

  /** Start a new page unless [h] points still fit above the footer. */
  ensure(h: number) {
    if (this.y - h < M + 24) this.newPage()
  }

  text(t: string, x: number, size: number, opts: { font?: PDFFont; color?: ReturnType<typeof rgb>; y?: number; maxWidth?: number } = {}) {
    const font = opts.font ?? this.regular
    let s = pdfSafe(t)
    if (opts.maxWidth) {
      while (s.length > 1 && font.widthOfTextAtSize(s, size) > opts.maxWidth) s = s.slice(0, -2) + '…'
    }
    this.page.drawText(s, { x, y: opts.y ?? this.y, size, font, color: opts.color ?? INK })
  }

  /** Word-wrapped paragraph; advances y. */
  para(t: string, size: number, width: number, color = INK) {
    const words = pdfSafe(t).split(/\s+/).filter(Boolean)
    let line = ''
    const flush = () => {
      this.ensure(size + 4)
      this.page.drawText(line, { x: M, y: this.y, size, font: this.regular, color })
      this.y -= size + 4
      line = ''
    }
    for (const w of words) {
      const next = line ? `${line} ${w}` : w
      if (line && this.regular.widthOfTextAtSize(next, size) > width) flush()
      line = line ? `${line} ${w}` : w
    }
    if (line) flush()
  }

  heading(t: string) {
    this.ensure(56)
    this.y -= 16
    this.text(t.toUpperCase(), M, 9, { font: this.bold, color: BRAND })
    this.y -= 20
  }

  /** Simple table: header row on a tint, hairlines between rows, right-aligned numeric columns. */
  table(cols: Array<{ label: string; width: number; right?: boolean }>, body: string[][]) {
    const rowH = 18
    const drawHeader = () => {
      this.page.drawRectangle({ x: M, y: this.y - 6, width: A4[0] - 2 * M, height: rowH, color: TINT })
      let x = M
      for (const c of cols) {
        this.cell(c.label, x, c.width, c.right, this.bold, rgb(0.216, 0.188, 0.639))
        x += c.width
      }
      this.y -= rowH
    }
    this.ensure(rowH * 2)
    drawHeader()
    for (const row of body) {
      if (this.y - rowH < M + 24) {
        this.newPage()
        drawHeader()
      }
      let x = M
      row.forEach((v, i) => {
        this.cell(v, x, cols[i].width, cols[i].right, this.regular, INK)
        x += cols[i].width
      })
      this.page.drawLine({ start: { x: M, y: this.y - 6 }, end: { x: A4[0] - M, y: this.y - 6 }, thickness: 0.5, color: LINE })
      this.y -= rowH
    }
  }

  private cell(v: string, x: number, width: number, right: boolean | undefined, font: PDFFont, color: ReturnType<typeof rgb>) {
    const size = 9.5
    let s = pdfSafe(v)
    while (s.length > 1 && font.widthOfTextAtSize(s, size) > width - 10) s = s.slice(0, -2) + '…'
    const w = font.widthOfTextAtSize(s, size)
    this.page.drawText(s, { x: right ? x + width - 6 - w : x + 6, y: this.y, size, font, color })
  }
}

/** A4 monthly report card for one student. */
export async function buildReportCardPdf(d: ReportCardData, generatedOn = new Date()): Promise<Uint8Array> {
  const doc = await PDFDocument.create()
  doc.setTitle(pdfSafe(`${d.studentName} - Report Card ${d.monthLabel}`))
  doc.setAuthor('SVR Tuition')
  const w = new Writer(doc, await doc.embedFont(StandardFonts.Helvetica), await doc.embedFont(StandardFonts.HelveticaBold))
  const contentW = A4[0] - 2 * M

  // Header band
  w.page.drawRectangle({ x: 0, y: A4[1] - 92, width: A4[0], height: 92, color: BRAND })
  w.text('SVR Tuition', M, 22, { font: w.bold, color: rgb(1, 1, 1), y: A4[1] - 44 })
  w.text(`Monthly Report Card - ${d.monthLabel}`, M, 12, { color: rgb(0.88, 0.9, 1), y: A4[1] - 66 })
  w.y = A4[1] - 92 - 30

  // Student
  w.text(d.studentName, M, 17, { font: w.bold, maxWidth: contentW })
  w.y -= 16
  const sub = [d.batchNames.join(', '), d.studentEmail].filter(Boolean).join('  |  ')
  if (sub) {
    w.text(sub, M, 9.5, { color: MUTED, maxWidth: contentW })
    w.y -= 12
  }

  // Headline chips
  w.y -= 8
  const chips: Array<[string, string]> = [
    [dash(d.attendance.percent, '%'), `Attendance (${d.attendance.present + d.attendance.late}/${d.attendance.total})`],
    [dash(d.overallPercent, '%'), 'Average score'],
    [d.grade, 'Overall grade'],
    [d.fee.label, `Fee - ${d.monthLabel}`],
  ]
  const gap = 8
  const chipW = (contentW - gap * (chips.length - 1)) / chips.length
  chips.forEach(([value, label], i) => {
    const x = M + i * (chipW + gap)
    w.page.drawRectangle({ x, y: w.y - 38, width: chipW, height: 48, color: SOFT, borderColor: LINE, borderWidth: 0.8 })
    w.text(value, x + 8, 15, { font: w.bold, color: rgb(0.19, 0.18, 0.51), y: w.y - 12, maxWidth: chipW - 16 })
    w.text(label, x + 8, 8, { color: MUTED, y: w.y - 28, maxWidth: chipW - 16 })
  })
  w.y -= 52

  w.heading('Attendance')
  w.table(
    [
      { label: 'Present', width: contentW / 5, right: true },
      { label: 'Late', width: contentW / 5, right: true },
      { label: 'Absent', width: contentW / 5, right: true },
      { label: 'Classes', width: contentW / 5, right: true },
      { label: 'Attendance', width: contentW / 5, right: true },
    ],
    [[String(d.attendance.present), String(d.attendance.late), String(d.attendance.absent), String(d.attendance.total), dash(d.attendance.percent, '%')]]
  )
  if (d.attendance.late) w.para(`Late arrivals: ${lateArrivalsLabel(d.attendance)}`, 9.5, contentW, MUTED)

  w.heading('Tests & exams')
  if (d.assessments.length) {
    w.table(
      [
        { label: 'Assessment', width: contentW - 330 },
        { label: 'Date', width: 60 },
        { label: 'Score', width: 80, right: true },
        { label: '%', width: 50, right: true },
        { label: 'Class avg', width: 80, right: true },
        { label: 'Grade', width: 60, right: true },
      ],
      d.assessments.map((a) => [a.name, ddmmm(a.date), a.score == null ? 'Not marked' : `${num(a.score)} / ${num(a.total)}`, dash(a.percent, '%'), dash(a.classAverage, '%'), a.grade])
    )
  } else {
    w.para('No tests or exams this month.', 9.5, contentW, MUTED)
  }

  w.heading('Work & practice')
  w.table(
    [
      { label: 'Activity', width: contentW - 240 },
      { label: 'Done', width: 120, right: true },
      { label: 'Result', width: 120, right: true },
    ],
    [
      ['Homework', `${d.homework.submitted} / ${d.homework.assigned}`, d.homework.assigned ? `${d.homework.onTime} on time` : '-'],
      ['Test papers', `${d.testPapers.submitted} / ${d.testPapers.assigned}`, d.testPapers.assigned ? `${d.testPapers.graded} graded` : '-'],
      ['Online quizzes', String(d.quizzes.attempted), d.quizzes.averagePercent == null ? '-' : `Avg ${d.quizzes.averagePercent}%`],
    ]
  )

  w.heading('Fee')
  w.table(
    [
      { label: 'Month', width: contentW / 4 },
      { label: 'Status', width: contentW / 4 },
      { label: 'Amount', width: contentW / 4, right: true },
      { label: 'Method', width: contentW / 4, right: true },
    ],
    [[d.monthLabel, d.fee.label, d.fee.amountPaise ? rupees(d.fee.amountPaise) : '-', d.fee.method ?? '-']]
  )

  w.heading("Tutor's remarks")
  if (d.remarks.length) {
    for (const r of d.remarks) w.para(`- ${r}`, 10, contentW)
  } else {
    w.para('-', 10, contentW, MUTED)
  }

  w.heading('Summary')
  w.para(d.summary, 10.5, contentW)

  // Footer on every page
  const stamp = generatedOn.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' })
  for (const p of doc.getPages()) {
    p.drawLine({ start: { x: M, y: M + 12 }, end: { x: A4[0] - M, y: M + 12 }, thickness: 0.5, color: LINE })
    p.drawText(pdfSafe(`Generated automatically by SVR Tuition on ${stamp}`), { x: M, y: M, size: 8, font: w.regular, color: MUTED })
  }

  return doc.save()
}
