import fs from 'node:fs'
import path from 'node:path'
import * as fontkit from 'fontkit'
import {
  PDFDict,
  PDFDocument,
  PDFFont,
  PDFHexString,
  PDFImage,
  PDFName,
  PDFNumber,
  PDFOperator,
  PDFOperatorNames,
  PDFPage,
  StandardFonts,
  beginText,
  endText,
  popGraphicsState,
  pushGraphicsState,
  rgb,
  setFontAndSize,
  setTextMatrix,
  type RGB,
} from 'pdf-lib'
import { lateArrivalsLabel, type ReportCardData } from './data'
import { SVR_LOGO_JPEG_BASE64 } from './logo'

/*
 * Monthly report card PDF: brand black + gold header, student card with the overall grade, four KPI tiles,
 * assessments with performance bars against the class average, attendance + work breakdown, remarks,
 * summary, grade scale and signature lines. pdf-lib only (no headless browser), so it runs in any
 * serverless function in well under a second.
 */

const A4: [number, number] = [595.28, 841.89]
const W = A4[0]
const H = A4[1]
const M = 36 // page margin
const CW = W - 2 * M // content width
const FOOTER = 40 // space kept free at the bottom of every page

const hex = (h: string): RGB => rgb(parseInt(h.slice(1, 3), 16) / 255, parseInt(h.slice(3, 5), 16) / 255, parseInt(h.slice(5, 7), 16) / 255)
const C = {
  black: hex('#0b0b0f'),
  charcoal: hex('#1c1c22'),
  gold: hex('#c9a227'),
  goldLight: hex('#e8d08a'),
  goldSoft: hex('#fbf6e6'),
  ink: hex('#111827'),
  body: hex('#374151'),
  muted: hex('#6b7280'),
  line: hex('#e5e7eb'),
  soft: hex('#f9fafb'),
  white: rgb(1, 1, 1),
  good: hex('#059669'),
  info: hex('#2563eb'),
  warn: hex('#d97706'),
  bad: hex('#dc2626'),
}

/**
 * Standard PDF fonts are WinAnsi only: anything else (Tamil names, ₹, emoji) would throw. Keep Latin-1 and the
 * common typographic marks, spell the rupee out, and replace the rest.
 */
export function pdfSafe(text: string): string {
  return text.replace(/₹/g, 'Rs.').replace(/[^\x20-\x7E\xA0-\xFF–—‘’“”•…]/g, '?')
}

/**
 * Keeps Latin-1, common typographic marks, ₹ (U+20B9), and Tamil (U+0B80–U+0BFF + ZWJ/ZWNJ).
 * Strips control chars, emoji, and other unsupported symbols so standard report fonts never render stray glyphs.
 */
export function unicodeSafe(text: string): string {
  return text.replace(/[^\x20-\x7E\xA0-\xFF–—‘’“”•…₹\u0B80-\u0BFF\u200C\u200D]/g, '')
}

const TAMIL_RUN_CHECK = /[\u0B80-\u0BFF]/
const isTamilCode = (code: number) => (code >= 0x0b80 && code <= 0x0bff) || code === 0x200c || code === 0x200d

type ScriptRun = { text: string; tamil: boolean }

function splitScriptRuns(text: string): ScriptRun[] {
  const runs: ScriptRun[] = []
  let cur = ''
  let curTamil: boolean | null = null
  for (const ch of text) {
    const t = isTamilCode(ch.codePointAt(0) ?? 0)
    if (curTamil === null) {
      curTamil = t
      cur = ch
    } else if (t === curTamil) {
      cur += ch
    } else {
      runs.push({ text: cur, tamil: curTamil })
      curTamil = t
      cur = ch
    }
  }
  if (cur) runs.push({ text: cur, tamil: curTamil ?? false })
  return runs
}

type FontPair = { latin: PDFFont; tamil: PDFFont | null }
type RawGlyph = { id: number }
type RawFont = {
  unitsPerEm: number
  layout: (text: string) => {
    glyphs: RawGlyph[]
    positions: Array<{ xAdvance: number; xOffset: number; yOffset: number }>
  }
}
type SubsetEmbedder = {
  font?: RawFont
  subset?: { includeGlyph: (glyph: RawGlyph) => number }
  glyphs?: RawGlyph[]
  glyphIdMap?: Map<number, number>
  glyphCache?: { invalidate: () => void }
  glyphId?: (glyph: RawGlyph) => number
  encodeText?: (text: string) => unknown
}

function createSubsettableFontkit() {
  return {
    ...fontkit,
    create(data: Uint8Array, postscriptName?: string) {
      const font = fontkit.create(data, postscriptName) as unknown as { createSubset: () => { encode: () => Uint8Array; encodeStream?: () => unknown } }
      const origCreateSubset = font.createSubset.bind(font)
      // pdf-lib 1.17 expects fontkit v1's subset.encodeStream(), while fontkit v3 exposes synchronous subset.encode().
      font.createSubset = () => {
        const sub = origCreateSubset()
        if (typeof sub.encodeStream !== 'function' && typeof sub.encode === 'function') {
          sub.encodeStream = () => {
            const handlers: Record<string, Array<(arg?: unknown) => void>> = {}
            const emitter = {
              on(ev: string, fn: (arg?: unknown) => void) {
                ;(handlers[ev] ||= []).push(fn)
                return emitter
              },
            }
            queueMicrotask(() => {
              try {
                const bytes = sub.encode()
                for (const fn of handlers.data ?? []) fn(bytes)
                for (const fn of handlers.end ?? []) fn()
              } catch (err) {
                for (const fn of handlers.error ?? []) fn(err)
              }
            })
            return emitter
          }
        }
        return sub
      }
      return font
    },
  }
}
const subsettableFontkit = createSubsettableFontkit()

function toUtf16BeHex(text: string): string {
  // PDF ActualText requires a UTF-16BE BOM (FEFF) so copy/paste preserves logical Tamil vowel order.
  let hex = 'FEFF'
  for (let i = 0; i < text.length; i++) {
    hex += text.charCodeAt(i).toString(16).padStart(4, '0').toUpperCase()
  }
  return hex
}

function getEmbedder(font: PDFFont): SubsetEmbedder | undefined {
  return (font as unknown as { embedder?: SubsetEmbedder }).embedder
}

/**
 * Verifies the pdf-lib CustomFontSubsetEmbedder internals required by our fontkit v3 shaping + subsetting adapter.
 * Throws a descriptive error if an upgrade changes any expected field.
 */
export function assertSubsetAdapter(font: PDFFont): void {
  const e = getEmbedder(font)
  const missing: string[] = []
  if (typeof e?.font?.layout !== 'function') missing.push('embedder.font.layout')
  if (typeof e?.subset?.includeGlyph !== 'function') missing.push('embedder.subset.includeGlyph')
  if (!Array.isArray(e?.glyphs)) missing.push('embedder.glyphs')
  if (!(e?.glyphIdMap instanceof Map)) missing.push('embedder.glyphIdMap')
  if (typeof e?.glyphCache?.invalidate !== 'function') missing.push('embedder.glyphCache.invalidate')
  if (typeof e?.glyphId !== 'function') missing.push('embedder.glyphId')
  if (missing.length > 0) {
    throw new Error(`pdf-lib/fontkit subset adapter incompatible: missing ${missing.join(', ')}`)
  }
}

function getRawFont(font: PDFFont): RawFont | null {
  const embedder = getEmbedder(font)
  return embedder?.font && typeof embedder.font.layout === 'function' ? embedder.font : null
}

function measureShaped(text: string, size: number, latin: PDFFont, tamil: PDFFont | null): number {
  if (!getRawFont(latin)) return latin.widthOfTextAtSize(text, size)
  let total = 0
  for (const run of splitScriptRuns(text)) {
    const f = run.tamil && tamil ? tamil : latin
    const raw = getRawFont(f)
    if (!raw) {
      total += f.widthOfTextAtSize(run.text, size)
      continue
    }
    const scale = size / raw.unitsPerEm
    const layout = raw.layout(run.text)
    for (const pos of layout.positions) total += pos.xAdvance * scale
  }
  return total
}

const pageFontKeys = new WeakMap<PDFPage, Map<PDFFont, PDFName>>()
function getPageFontKey(page: PDFPage, font: PDFFont): PDFName {
  let map = pageFontKeys.get(page)
  if (!map) {
    map = new Map()
    pageFontKeys.set(page, map)
  }
  let key = map.get(font)
  if (!key) {
    key = page.node.newFontDictionary(font.name, font.ref)
    map.set(font, key)
  }
  return key
}

function drawShapedText(page: PDFPage, text: string, x: number, y: number, size: number, color: RGB, latin: PDFFont, tamil: PDFFont | null) {
  if (!text) return
  if (!getRawFont(latin)) {
    page.drawText(text, { x, y, size, font: latin, color })
    return
  }
  let cursorX = x
  for (const run of splitScriptRuns(text)) {
    const f = run.tamil && tamil ? tamil : latin
    const raw = getRawFont(f)
    if (!raw) {
      page.drawText(run.text, { x: cursorX, y, size, font: f, color })
      cursorX += f.widthOfTextAtSize(run.text, size)
      continue
    }
    const scale = size / raw.unitsPerEm
    const layout = raw.layout(run.text)
    const embedder = getEmbedder(f)
    const isSubset = Boolean(embedder?.subset && embedder.glyphs && embedder.glyphIdMap && typeof embedder.glyphId === 'function')
    if (isSubset && embedder?.subset && embedder.glyphs && embedder.glyphIdMap) {
      for (const glyph of layout.glyphs) {
        const subId = embedder.subset.includeGlyph(glyph)
        embedder.glyphs[subId - 1] = glyph
        embedder.glyphIdMap.set(glyph.id, subId)
      }
      embedder.glyphCache?.invalidate()
    } else {
      embedder?.encodeText?.(run.text)
    }
    const fontKey = getPageFontKey(page, f)
    const ops: PDFOperator[] = []
    if (run.tamil) {
      const props = PDFDict.withContext(page.doc.context)
      props.set(PDFName.of('ActualText'), PDFHexString.of(toUtf16BeHex(run.text)))
      ops.push(
        PDFOperator.of(PDFOperatorNames.BeginMarkedContentSequence, [
          PDFName.of('Span'),
          props as unknown as NonNullable<Parameters<typeof PDFOperator.of>[1]>[number],
        ])
      )
    }
    ops.push(
      pushGraphicsState(),
      beginText(),
      PDFOperator.of(PDFOperatorNames.NonStrokingColorRgb, [PDFNumber.of(color.red), PDFNumber.of(color.green), PDFNumber.of(color.blue)]),
      setFontAndSize(fontKey, size),
    )
    for (let i = 0; i < layout.glyphs.length; i++) {
      const glyph = layout.glyphs[i]
      const pos = layout.positions[i]
      const gid = isSubset && embedder?.glyphId ? embedder.glyphId(glyph) : glyph.id
      ops.push(
        setTextMatrix(1, 0, 0, 1, cursorX + pos.xOffset * scale, y + pos.yOffset * scale),
        PDFOperator.of(PDFOperatorNames.ShowText, [PDFHexString.of(gid.toString(16).padStart(4, '0').toUpperCase())])
      )
      cursorX += pos.xAdvance * scale
    }
    ops.push(endText(), popGraphicsState())
    if (run.tamil) ops.push(PDFOperator.of(PDFOperatorNames.EndMarkedContent))
    page.pushOperators(...ops)
  }
}

type FontBytesBundle = {
  regular: Buffer
  bold: Buffer
  tamilRegular: Buffer
  tamilBold: Buffer
}
let cachedFonts: FontBytesBundle | null | undefined
function getReportFonts(): FontBytesBundle | null {
  if (cachedFonts !== undefined) return cachedFonts
  try {
    const dir = path.join(process.cwd(), 'src', 'lib', 'report-card', 'fonts')
    cachedFonts = {
      regular: fs.readFileSync(path.join(dir, 'NotoSans-Regular.ttf')),
      bold: fs.readFileSync(path.join(dir, 'NotoSans-Bold.ttf')),
      tamilRegular: fs.readFileSync(path.join(dir, 'NotoSansTamil-Regular.ttf')),
      tamilBold: fs.readFileSync(path.join(dir, 'NotoSansTamil-Bold.ttf')),
    }
  } catch {
    cachedFonts = null
  }
  return cachedFonts
}

const rupees = (paise: number, unicode: boolean) =>
  `${unicode ? '₹' : 'Rs.'} ${(paise / 100).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`
const num = (v: number | null) => (v == null ? '-' : Number.isInteger(v) ? String(v) : v.toFixed(1))
const pctText = (v: number | null | undefined) => (v == null ? '-' : `${v}%`)
const ddmmm = (iso: string) => {
  const d = new Date(`${iso.slice(0, 10)}T00:00:00Z`)
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', timeZone: 'UTC' })
}
const dateIST = (d: Date) => d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' })

/** Colour for a percentage: green from 75, blue from 60, amber from 40, red below. */
export function toneFor(percent: number | null | undefined): 'good' | 'info' | 'warn' | 'bad' | 'none' {
  if (percent == null) return 'none'
  return percent >= 75 ? 'good' : percent >= 60 ? 'info' : percent >= 40 ? 'warn' : 'bad'
}
const toneColor = (t: ReturnType<typeof toneFor>) => (t === 'none' ? C.muted : C[t])
const gradeColor = (g: string) => (g === 'A+' || g === 'A' ? C.good : g === 'B' ? C.info : g === 'C' ? C.warn : g === 'D' ? C.bad : C.muted)
const feeColor = (s: ReportCardData['fee']['status']) => (s === 'paid' ? C.good : s === 'pending' ? C.warn : C.bad)

/** Short, stable reference printed on the card: RC-202609-1A2B3C. */
export function reportNumber(d: Pick<ReportCardData, 'studentId' | 'month' | 'year'>): string {
  return `RC-${d.year}${String(d.month).padStart(2, '0')}-${d.studentId.replace(/-/g, '').slice(0, 6).toUpperCase()}`
}

/** Rounded rectangle; [y] is the TOP edge (pdf-lib's SVG paths draw downwards from their origin). */
function roundRect(page: PDFPage, x: number, y: number, w: number, h: number, r: number, opts: { fill?: RGB; border?: RGB; borderWidth?: number }) {
  const rr = Math.max(0, Math.min(r, w / 2, h / 2))
  const path = `M ${rr} 0 H ${w - rr} Q ${w} 0 ${w} ${rr} V ${h - rr} Q ${w} ${h} ${w - rr} ${h} H ${rr} Q 0 ${h} 0 ${h - rr} V ${rr} Q 0 0 ${rr} 0 Z`
  page.drawSvgPath(path, { x, y, color: opts.fill, borderColor: opts.border, borderWidth: opts.border ? (opts.borderWidth ?? 0.8) : undefined })
}

const graphemeSegmenter = typeof Intl !== 'undefined' && typeof Intl.Segmenter === 'function'
  ? new Intl.Segmenter(undefined, { granularity: 'grapheme' })
  : null
function splitGraphemes(s: string): string[] {
  if (!graphemeSegmenter) return Array.from(s)
  return Array.from(graphemeSegmenter.segment(s), (seg) => seg.segment)
}

class Writer {
  page!: PDFPage
  y = 0
  pageNo = 0
  constructor(
    private doc: PDFDocument,
    public regular: PDFFont,
    public bold: PDFFont,
    private continuation: string,
    public readonly unicode: boolean,
    public readonly tamilRegular: PDFFont | null,
    public readonly tamilBold: PDFFont | null
  ) {
    this.newPage()
  }

  private sanitize(t: string): string {
    return this.unicode ? unicodeSafe(t) : pdfSafe(t)
  }

  private pairFor(font: PDFFont): FontPair {
    return font === this.bold ? { latin: this.bold, tamil: this.tamilBold } : { latin: this.regular, tamil: this.tamilRegular }
  }

  width(t: string, size: number, font: PDFFont = this.regular): number {
    const s = this.sanitize(t)
    const pair = this.pairFor(font)
    return measureShaped(s, size, pair.latin, pair.tamil)
  }

  newPage() {
    this.page = this.doc.addPage(A4)
    this.pageNo++
    this.y = H - M
    if (this.pageNo > 1) {
      // Slim continuation band so a second page still reads as the same document.
      this.page.drawRectangle({ x: 0, y: H - 34, width: W, height: 34, color: C.black })
      this.page.drawRectangle({ x: 0, y: H - 36, width: W, height: 2, color: C.gold })
      this.text('SVR TUITION', M, 10, { font: this.bold, color: C.gold, y: H - 22 })
      this.textRight(this.continuation, W - M, 9, { color: C.goldLight, y: H - 22, maxWidth: CW - 120 })
      this.y = H - 36 - 22
    }
  }

  /** Start a new page unless [h] points still fit above the footer. */
  ensure(h: number) {
    if (this.y - h < M + FOOTER) this.newPage()
  }

  fit(t: string, size: number, font: PDFFont, maxWidth?: number): string {
    const s = this.sanitize(t)
    const pair = this.pairFor(font)
    if (!maxWidth || s.length <= 1 || measureShaped(s, size, pair.latin, pair.tamil) <= maxWidth) return s
    // Split on grapheme clusters so Tamil base consonants and combining marks are never torn apart during truncation.
    const chars = splitGraphemes(s)
    const ellW = measureShaped('…', size, pair.latin, pair.tamil)
    let lo = 0
    let hi = chars.length - 1
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1
      if (measureShaped(chars.slice(0, mid).join(''), size, pair.latin, pair.tamil) + ellW <= maxWidth) lo = mid
      else hi = mid - 1
    }
    return lo <= 0 ? chars[0] : chars.slice(0, lo).join('') + '…'
  }

  text(t: string, x: number, size: number, opts: { font?: PDFFont; color?: RGB; y?: number; maxWidth?: number } = {}) {
    const font = opts.font ?? this.regular
    const pair = this.pairFor(font)
    const s = this.fit(t, size, font, opts.maxWidth)
    drawShapedText(this.page, s, x, opts.y ?? this.y, size, opts.color ?? C.ink, pair.latin, pair.tamil)
  }

  textRight(t: string, right: number, size: number, opts: { font?: PDFFont; color?: RGB; y?: number; maxWidth?: number } = {}) {
    const font = opts.font ?? this.regular
    const pair = this.pairFor(font)
    const s = this.fit(t, size, font, opts.maxWidth)
    drawShapedText(this.page, s, right - measureShaped(s, size, pair.latin, pair.tamil), opts.y ?? this.y, size, opts.color ?? C.ink, pair.latin, pair.tamil)
  }

  textCenter(t: string, cx: number, size: number, opts: { font?: PDFFont; color?: RGB; y: number; maxWidth?: number }) {
    const font = opts.font ?? this.regular
    const pair = this.pairFor(font)
    const s = this.fit(t, size, font, opts.maxWidth)
    drawShapedText(this.page, s, cx - measureShaped(s, size, pair.latin, pair.tamil) / 2, opts.y, size, opts.color ?? C.ink, pair.latin, pair.tamil)
  }

  /** Word-wrapped lines of [t] within [width]. */
  wrap(t: string, size: number, width: number, font = this.regular): string[] {
    const pair = this.pairFor(font)
    const lines: string[] = []
    for (const para of this.sanitize(t).split(/\n+/)) {
      let line = ''
      for (const word of para.split(/\s+/).filter(Boolean)) {
        const next = line ? `${line} ${word}` : word
        if (line && measureShaped(next, size, pair.latin, pair.tamil) > width) {
          lines.push(line)
          line = word
        } else line = next
      }
      if (line) lines.push(line)
    }
    return lines
  }

  /** Section title: a gold tick and an uppercase label. */
  heading(t: string, minBody = 60) {
    this.ensure(22 + minBody)
    this.y -= 7
    this.page.drawRectangle({ x: M, y: this.y - 2, width: 3, height: 12, color: C.gold })
    this.text(t.toUpperCase(), M + 9, 10, { font: this.bold, color: C.ink })
    this.page.drawLine({ start: { x: M + 9 + this.width(t.toUpperCase(), 10, this.bold) + 8, y: this.y + 3 }, end: { x: W - M, y: this.y + 3 }, thickness: 0.5, color: C.line })
    this.y -= 13
  }

  /** Horizontal bar: track + fill (0..1) + optional marker (0..1). [y] is the bar's vertical centre. */
  bar(x: number, y: number, w: number, fill: number | null, color: RGB, marker?: number | null, h = 6) {
    roundRect(this.page, x, y + h / 2, w, h, h / 2, { fill: C.line })
    if (fill != null && fill > 0) roundRect(this.page, x, y + h / 2, Math.max(h, w * Math.min(1, fill)), h, h / 2, { fill: color })
    if (marker != null) {
      const mx = x + w * Math.min(1, Math.max(0, marker))
      this.page.drawRectangle({ x: mx - 0.75, y: y - h / 2 - 2.5, width: 1.5, height: h + 5, color: C.ink })
    }
  }
}

let cachedLogoBytes: Uint8Array | null = null
function getLogoBytes(): Uint8Array {
  if (!cachedLogoBytes) {
    const buf = Buffer.from(SVR_LOGO_JPEG_BASE64, 'base64')
    // Copy out of Node's pooled Buffer so byteOffset is 0 (pdf-lib's JpegEmbedder reads bytes.buffer directly).
    const copy = new Uint8Array(buf.byteLength)
    copy.set(buf)
    cachedLogoBytes = copy
  }
  return cachedLogoBytes
}

/** A4 monthly report card for one student. */
export async function buildReportCardPdf(d: ReportCardData, generatedOn = new Date()): Promise<Uint8Array> {
  const doc = await PDFDocument.create()
  const fontBytes = getReportFonts()
  const hasTamil =
    TAMIL_RUN_CHECK.test(d.studentName) ||
    d.batchNames.some((b) => TAMIL_RUN_CHECK.test(b)) ||
    d.assessments.some((a) => TAMIL_RUN_CHECK.test(a.name)) ||
    d.remarks.some((r) => TAMIL_RUN_CHECK.test(r)) ||
    TAMIL_RUN_CHECK.test(d.summary)

  let unicode = false
  let regular: PDFFont
  let bold: PDFFont
  let tamilRegular: PDFFont | null = null
  let tamilBold: PDFFont | null = null
  if (fontBytes) {
    try {
      doc.registerFontkit(subsettableFontkit as unknown as Parameters<typeof doc.registerFontkit>[0])
      // Subset via fontkit v3 encodeStream() adapter so PDFs stay small, fast, and preserve clean /ToUnicode CMaps.
      regular = await doc.embedFont(fontBytes.regular, { subset: true })
      bold = await doc.embedFont(fontBytes.bold, { subset: true })
      assertSubsetAdapter(regular)
      assertSubsetAdapter(bold)
      if (hasTamil) {
        tamilRegular = await doc.embedFont(fontBytes.tamilRegular, { subset: true })
        tamilBold = await doc.embedFont(fontBytes.tamilBold, { subset: true })
        assertSubsetAdapter(tamilRegular)
        assertSubsetAdapter(tamilBold)
      }
      unicode = true
    } catch (err) {
      console.error('[report-card/pdf] Falling back to Helvetica:', err)
      tamilRegular = null
      tamilBold = null
      regular = await doc.embedFont(StandardFonts.Helvetica)
      bold = await doc.embedFont(StandardFonts.HelveticaBold)
    }
  } else {
    regular = await doc.embedFont(StandardFonts.Helvetica)
    bold = await doc.embedFont(StandardFonts.HelveticaBold)
  }

  doc.setTitle((unicode ? unicodeSafe : pdfSafe)(`${d.studentName} - Report Card ${d.monthLabel}`))
  doc.setAuthor('SVR Tuition')
  doc.setSubject((unicode ? unicodeSafe : pdfSafe)(`Monthly progress report - ${d.monthLabel}`))
  doc.setCreator('SVR Tuition')
  let logo: PDFImage | null = null
  try {
    logo = await doc.embedJpg(getLogoBytes())
  } catch {
    logo = null // a broken asset must never stop the report card
  }
  const w = new Writer(doc, regular, bold, `${d.studentName} · ${d.monthLabel}`, unicode, tamilRegular, tamilBold)
  const p = () => w.page

  // ── Header band ───────────────────────────────────────────────────────────────────────────────────────
  const bandH = 98
  p().drawRectangle({ x: 0, y: H - bandH, width: W, height: bandH, color: C.black })
  p().drawRectangle({ x: 0, y: H - bandH - 3, width: W, height: 3, color: C.gold })
  const logoSize = 66
  if (logo) p().drawImage(logo, { x: M, y: H - bandH / 2 - logoSize / 2, width: logoSize, height: logoSize })
  const tx = M + (logo ? logoSize + 16 : 0)
  w.text('SVR TUITION', tx, 22, { font: bold, color: C.white, y: H - 42 })
  w.text('Monthly Progress Report', tx, 11.5, { color: C.gold, y: H - 59 })
  w.text('Confidential  ·  For the student and parents', tx, 8.5, { color: C.goldLight, y: H - 74 })
  w.textRight(d.monthLabel.toUpperCase(), W - M, 13, { font: bold, color: C.white, y: H - 42 })
  w.textRight(`Report No. ${reportNumber(d)}`, W - M, 8.5, { color: C.goldLight, y: H - 59 })
  w.textRight(`Issued ${dateIST(generatedOn)}`, W - M, 8.5, { color: C.goldLight, y: H - 72 })
  w.y = H - bandH - 3 - 14

  // ── Student card + grade medallion ────────────────────────────────────────────────────────────────────
  const cardH = 76
  roundRect(p(), M, w.y, CW, cardH, 10, { fill: C.soft, border: C.line })
  const medR = 27
  const medCx = W - M - 22 - medR
  const medCy = w.y - cardH / 2 + 6
  p().drawCircle({ x: medCx, y: medCy, size: medR + 3, color: C.goldSoft, borderColor: C.gold, borderWidth: 1.2 })
  p().drawCircle({ x: medCx, y: medCy, size: medR - 2, color: gradeColor(d.grade) })
  w.textCenter(d.grade, medCx, d.grade.length > 1 ? 18 : 21, { font: bold, color: C.white, y: medCy - 7 })
  w.textCenter('OVERALL GRADE', medCx, 6.5, { font: bold, color: C.muted, y: w.y - cardH + 7 })

  const infoW = medCx - medR - 20 - (M + 16)
  w.text('STUDENT', M + 16, 7.5, { font: bold, color: C.gold, y: w.y - 18 })
  w.text(d.studentName, M + 16, 17, { font: bold, y: w.y - 37, maxWidth: infoW })
  const batches = d.batchNames.length ? `Batch: ${d.batchNames.join(', ')}` : 'Batch: -'
  w.text(batches, M + 16, 9, { color: C.body, y: w.y - 52, maxWidth: infoW })
  w.text(d.studentEmail ?? '', M + 16, 8.5, { color: C.muted, y: w.y - 65, maxWidth: infoW })
  w.y -= cardH + 14

  // ── KPI tiles ─────────────────────────────────────────────────────────────────────────────────────────
  const hwRate = d.homework.assigned ? Math.round((d.homework.submitted / d.homework.assigned) * 100) : null
  const tiles: Array<{ label: string; value: string; sub: string; color: RGB }> = [
    {
      label: 'ATTENDANCE',
      value: pctText(d.attendance.percent),
      sub: d.attendance.total ? `${d.attendance.present + d.attendance.late} of ${d.attendance.total} classes` : 'No classes recorded',
      color: toneColor(toneFor(d.attendance.percent)),
    },
    {
      label: 'AVERAGE SCORE',
      value: pctText(d.overallPercent),
      sub: d.assessments.length ? `${d.assessments.length} assessment${d.assessments.length === 1 ? '' : 's'}` : 'No tests this month',
      color: toneColor(toneFor(d.overallPercent)),
    },
    {
      label: 'HOMEWORK',
      value: d.homework.assigned ? `${d.homework.submitted}/${d.homework.assigned}` : '-',
      sub: d.homework.assigned ? `${d.homework.onTime} on time` : 'None assigned',
      color: toneColor(toneFor(hwRate)),
    },
    {
      label: 'FEE',
      value: d.fee.status === 'pending' ? 'Pending' : d.fee.label,
      sub: [d.fee.status === 'pending' ? 'Awaiting approval' : null, d.fee.amountPaise ? rupees(d.fee.amountPaise, unicode) : null, d.fee.method, d.fee.paidAt ? ddmmm(d.fee.paidAt) : null].filter(Boolean).join(' · ') || d.monthLabel,
      color: feeColor(d.fee.status),
    },
  ]
  const gap = 10
  const tileW = (CW - gap * (tiles.length - 1)) / tiles.length
  const tileH = 58
  tiles.forEach((t, i) => {
    const x = M + i * (tileW + gap)
    roundRect(p(), x, w.y, tileW, tileH, 8, { fill: C.white, border: C.line })
    roundRect(p(), x, w.y, tileW, 3.5, 1.75, { fill: t.color })
    w.text(t.label, x + 10, 7, { font: bold, color: C.muted, y: w.y - 16, maxWidth: tileW - 20 })
    w.text(t.value, x + 10, t.value.length > 9 ? 12.5 : 17, { font: bold, color: t.color, y: w.y - 35, maxWidth: tileW - 20 })
    w.text(t.sub, x + 10, 7.5, { color: C.muted, y: w.y - 48, maxWidth: tileW - 20 })
  })
  w.y -= tileH + 6

  // ── Academic performance ──────────────────────────────────────────────────────────────────────────────
  w.heading('Academic performance', d.assessments.length ? 60 : 24)
  if (d.assessments.length) {
    const cols = { name: CW - 54 - 64 - 150 - 50 - 40, date: 54, score: 64, perf: 150, avg: 50, grade: 40 }
    const rowH = 22
    const header = () => {
      roundRect(p(), M, w.y, CW, 20, 5, { fill: C.charcoal })
      const hy = w.y - 13.5
      let x = M + 10
      w.text('ASSESSMENT', x, 7.5, { font: bold, color: C.goldLight, y: hy })
      x = M + cols.name
      w.text('DATE', x, 7.5, { font: bold, color: C.goldLight, y: hy })
      x += cols.date
      w.textRight('SCORE', x + cols.score - 8, 7.5, { font: bold, color: C.goldLight, y: hy })
      x += cols.score
      w.text('PERFORMANCE  (| = CLASS AVG)', x + 6, 7.5, { font: bold, color: C.goldLight, y: hy, maxWidth: cols.perf - 6 })
      x += cols.perf
      w.textRight('CLASS', x + cols.avg - 6, 7.5, { font: bold, color: C.goldLight, y: hy })
      x += cols.avg
      w.textRight('GRADE', x + cols.grade - 8, 7.5, { font: bold, color: C.goldLight, y: hy })
      w.y -= 20
    }
    w.ensure(20 + rowH * Math.min(3, d.assessments.length))
    header()
    d.assessments.forEach((a, i) => {
      if (w.y - rowH < M + FOOTER) {
        w.newPage()
        header()
      }
      if (i % 2 === 1) p().drawRectangle({ x: M, y: w.y - rowH, width: CW, height: rowH, color: C.soft })
      const ty = w.y - 14.5
      let x = M + 10
      w.text(a.name, x, 9, { font: bold, y: ty, maxWidth: cols.name - 16 })
      x = M + cols.name
      w.text(ddmmm(a.date), x, 8.5, { color: C.body, y: ty, maxWidth: cols.date - 4 })
      x += cols.date
      w.textRight(a.score == null ? 'Not marked' : `${num(a.score)} / ${num(a.total)}`, x + cols.score - 8, 9, { color: a.score == null ? C.muted : C.ink, y: ty })
      x += cols.score
      const tone = toneColor(toneFor(a.percent))
      w.bar(x + 6, w.y - rowH / 2, cols.perf - 44, a.percent == null ? null : a.percent / 100, tone, a.classAverage == null ? null : a.classAverage / 100)
      w.textRight(pctText(a.percent), x + cols.perf - 4, 8.5, { font: bold, color: tone, y: ty })
      x += cols.perf
      w.textRight(pctText(a.classAverage), x + cols.avg - 6, 8.5, { color: C.body, y: ty })
      x += cols.avg
      w.textRight(a.grade, x + cols.grade - 8, 9.5, { font: bold, color: gradeColor(a.grade), y: ty })
      w.y -= rowH
    })
    p().drawLine({ start: { x: M, y: w.y }, end: { x: W - M, y: w.y }, thickness: 0.6, color: C.line })
    w.y -= 6
  } else {
    w.y -= 4
    w.text('No tests or exams were held this month.', M, 9.5, { color: C.muted })
    w.y -= 14
  }

  // ── Attendance + Work & practice (two columns) ────────────────────────────────────────────────────────
  const colW = (CW - 16) / 2
  const boxH = 104
  w.heading('Attendance & practice', boxH)
  const top = w.y
  // Attendance box
  roundRect(p(), M, top, colW, boxH, 8, { fill: C.white, border: C.line })
  w.text('Attendance', M + 12, 9.5, { font: bold, y: top - 18 })
  w.textRight(pctText(d.attendance.percent), M + colW - 12, 9.5, { font: bold, color: toneColor(toneFor(d.attendance.percent)), y: top - 18 })
  const att = d.attendance
  const barX = M + 12
  const barW = colW - 24
  roundRect(p(), barX, top - 30, barW, 10, 5, { fill: C.line })
  if (att.total > 0) {
    let bx = barX
    for (const [n, color] of [
      [att.present, C.good],
      [att.late, C.warn],
      [att.absent, C.bad],
    ] as Array<[number, RGB]>) {
      if (n <= 0) continue
      const segW = (n / att.total) * barW
      p().drawRectangle({ x: bx, y: top - 40, width: segW, height: 10, color })
      bx += segW
    }
  }
  const legend: Array<[string, number, RGB]> = [
    ['Present', att.present, C.good],
    ['Late', att.late, C.warn],
    ['Absent', att.absent, C.bad],
  ]
  legend.forEach(([label, n, color], i) => {
    const ly = top - 56 - i * 13
    p().drawCircle({ x: M + 16, y: ly + 3, size: 3, color })
    w.text(label, M + 24, 8.5, { color: C.body, y: ly })
    w.textRight(String(n), M + colW - 12, 8.5, { font: bold, y: ly })
  })
  w.text(att.late ? `Late arrivals: ${lateArrivalsLabel(att)}` : `${att.total} class${att.total === 1 ? '' : 'es'} this month`, M + 12, 7.5, { color: C.muted, y: top - boxH + 9, maxWidth: colW - 24 })

  // Work & practice box
  const rx = M + colW + 16
  roundRect(p(), rx, top, colW, boxH, 8, { fill: C.white, border: C.line })
  w.text('Work & practice', rx + 12, 9.5, { font: bold, y: top - 18 })
  const work: Array<[string, number, number, string]> = [
    ['Homework', d.homework.submitted, d.homework.assigned, d.homework.assigned ? `${d.homework.onTime} on time` : 'None assigned'],
    ['Test papers', d.testPapers.submitted, d.testPapers.assigned, d.testPapers.assigned ? `${d.testPapers.graded} graded` : 'None assigned'],
    ['Online quizzes', d.quizzes.attempted, 0, d.quizzes.averagePercent == null ? (d.quizzes.attempted ? 'Attempted' : 'None attempted') : `Avg ${d.quizzes.averagePercent}%`],
  ]
  work.forEach(([label, done, of, result], i) => {
    const ry = top - 35 - i * 23
    w.text(label, rx + 12, 8.5, { color: C.body, y: ry })
    w.textRight(of ? `${done} / ${of}` : String(done), rx + colW - 12, 8.5, { font: bold, y: ry })
    const rate = of ? done / of : label === 'Online quizzes' && d.quizzes.averagePercent != null ? d.quizzes.averagePercent / 100 : null
    w.bar(rx + 12, ry - 8, colW - 24 - 70, rate, toneColor(toneFor(rate == null ? null : Math.round(rate * 100))), null, 4)
    w.textRight(result, rx + colW - 12, 7, { color: C.muted, y: ry - 10.5, maxWidth: 66 })
  })
  w.y = top - boxH - 6

  // ── Remarks + summary ────────────────────────────────────────────────────────────────────────────────
  const calloutLines = (body: string[], empty: string) => (body.length ? body.flatMap((b) => w.wrap(b, 9.5, CW - 34)) : [empty])
  const calloutH = (lines: string[]) => 26 + lines.length * 13
  const callout = (title: string, body: string[], fill: RGB, accent: RGB, empty: string) => {
    const lines = calloutLines(body, empty)
    const h = calloutH(lines)
    w.ensure(h + 8)
    roundRect(p(), M, w.y, CW, h, 8, { fill })
    p().drawRectangle({ x: M, y: w.y - h + 6, width: 3, height: h - 12, color: accent })
    w.text(title.toUpperCase(), M + 16, 7.5, { font: bold, color: accent, y: w.y - 16 })
    lines.forEach((l, i) => w.text(l, M + 16, 9.5, { color: body.length ? C.body : C.muted, y: w.y - 30 - i * 13 }))
    w.y -= h + 8
  }
  const remarks = d.remarks.map((r) => `• ${r}`)
  w.heading("Teacher's remarks & summary", calloutH(calloutLines(remarks, '-')) + 4)
  callout('Remarks', remarks, C.goldSoft, C.gold, 'No remarks were recorded this month.')
  callout(`${d.monthLabel} at a glance`, [d.summary], C.soft, C.ink, '-')

  // Grade scale
  w.ensure(16)
  w.text('Grade scale:  A+ 90-100  ·  A 75-89  ·  B 60-74  ·  C 40-59  ·  D below 40.   Class average = mean score of all students who took the test.', M, 7.5, {
    color: C.muted,
    maxWidth: CW,
  })
  w.y -= 10

  // ── Signatures ───────────────────────────────────────────────────────────────────────────────────────
  w.ensure(56)
  w.y -= 32
  const sigW = (CW - 2 * 28) / 3
  ;['Class Teacher', 'Director', 'Parent / Guardian'].forEach((label, i) => {
    const x = M + i * (sigW + 28)
    p().drawLine({ start: { x, y: w.y }, end: { x: x + sigW, y: w.y }, thickness: 0.7, color: C.muted })
    w.textCenter(label, x + sigW / 2, 8, { color: C.muted, y: w.y - 12 })
  })

  // ── Footer on every page ─────────────────────────────────────────────────────────────────────────────
  const pages = doc.getPages()
  const footerNote = (unicode ? unicodeSafe : pdfSafe)(`SVR Tuition  ·  Computer-generated report  ·  ${reportNumber(d)}  ·  Generated ${dateIST(generatedOn)}`)
  pages.forEach((pg, i) => {
    pg.drawLine({ start: { x: M, y: M + 14 }, end: { x: W - M, y: M + 14 }, thickness: 0.5, color: C.line })
    drawShapedText(pg, footerNote, M, M, 7.5, C.muted, regular, tamilRegular)
    const label = `Page ${i + 1} of ${pages.length}`
    const labelW = measureShaped(label, 7.5, regular, tamilRegular)
    drawShapedText(pg, label, W - M - labelW, M, 7.5, C.muted, regular, tamilRegular)
  })

  return doc.save()
}
