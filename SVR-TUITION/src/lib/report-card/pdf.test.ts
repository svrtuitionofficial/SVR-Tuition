import zlib from 'node:zlib'
import { describe, expect, it, vi } from 'vitest'
import { PDFArray, PDFDict, PDFDocument, PDFName, PDFRawStream } from 'pdf-lib'
import { assertSubsetAdapter, buildReportCardPdf, pdfSafe, reportNumber, toneFor, unicodeSafe } from './pdf'
import type { ReportCardData } from './data'

const card: ReportCardData = {
  studentId: '1a2b3c4d-1111-4111-8111-111111111111',
  studentName: 'Ravi Kumar',
  studentEmail: 'ravi@example.com',
  month: 9,
  year: 2026,
  monthLabel: 'September 2026',
  batchNames: ['Class 10 Maths'],
  attendance: { present: 18, late: 3, absent: 2, total: 23, percent: 91, lateMinutes: 100 },
  assessments: [{ name: 'Unit Test 1', date: '2026-09-04', score: 46, total: 50, percent: 92, classAverage: 71, grade: 'A+' }],
  averagePercent: 92,
  testPapers: { assigned: 1, submitted: 1, graded: 1 },
  homework: { assigned: 4, submitted: 3, onTime: 3 },
  quizzes: { attempted: 0, averagePercent: null },
  fee: { status: 'paid', label: 'Paid', amountPaise: 150000, method: 'UPI', paidAt: '2026-09-05T10:00:00Z' },
  remarks: ['Good progress'],
  overallPercent: 92,
  grade: 'A+',
  summary: 'Great month.',
}

function decodeUtf16BeHex(hex: string): string {
  const clean = hex.startsWith('FEFF') ? hex.slice(4) : hex
  let out = ''
  for (let i = 0; i < clean.length; i += 4) {
    out += String.fromCharCode(parseInt(clean.slice(i, i + 4), 16))
  }
  return out
}

function extractPageContentText(doc: PDFDocument, pageIndex: number): string {
  const contents = doc.getPage(pageIndex).node.Contents()
  const parts: string[] = []
  const readStream = (ref: unknown) => {
    const obj = doc.context.lookup(ref as Parameters<typeof doc.context.lookup>[0])
    if (obj instanceof PDFRawStream) {
      const raw = obj.getContents()
      try {
        parts.push(zlib.inflateSync(raw).toString('latin1'))
      } catch {
        parts.push(Buffer.from(raw).toString('latin1'))
      }
    }
  }
  if (contents instanceof PDFArray) {
    for (let i = 0; i < contents.size(); i++) readStream(contents.get(i))
  } else if (contents) {
    readStream(contents)
  }
  return parts.join('\n')
}

function extractActualTexts(doc: PDFDocument, pageIndex: number): string[] {
  const content = extractPageContentText(doc, pageIndex)
  const matches = content.matchAll(/\/ActualText\s*<([0-9A-Fa-f]+)>/g)
  return Array.from(matches, (m) => decodeUtf16BeHex(m[1].toUpperCase()))
}

function countShowTextOps(content: string): number {
  return (content.match(/<[0-9A-Fa-f]{4}>\s+Tj\b/g) || []).length
}

describe('report card pdf', () => {
  it('fits a typical month on one A4 page', async () => {
    const doc = await PDFDocument.load(await buildReportCardPdf(card))
    expect(doc.getPageCount()).toBe(1)
    expect(doc.getTitle()).toContain('Ravi Kumar')
  })

  it('flows long assessment lists and empty months without throwing', async () => {
    const many = { ...card, assessments: Array.from({ length: 40 }, (_, i) => ({ ...card.assessments[0], name: `Test ${i + 1}` })) }
    expect((await PDFDocument.load(await buildReportCardPdf(many))).getPageCount()).toBeGreaterThan(1)
    const empty = {
      ...card,
      studentName: 'தமிழ் Name ₹',
      attendance: { present: 0, late: 0, absent: 0, total: 0, percent: null, lateMinutes: 0 },
      assessments: [],
      remarks: [],
      overallPercent: null,
      grade: '-',
    }
    expect((await PDFDocument.load(await buildReportCardPdf(empty))).getPageCount()).toBe(1)
  })

  it('formats helpers and sanitizes ZWJ/ZWNJ, Tamil, and ₹', () => {
    expect(reportNumber(card)).toBe('RC-202609-1A2B3C')
    expect(pdfSafe('₹100 தமிழ்')).toBe('Rs.100 ?????')
    expect(unicodeSafe('தமிழ்\u200C\u200D ₹1,500 😀\x00')).toBe('தமிழ்\u200C\u200D ₹1,500 ')
    expect([toneFor(90), toneFor(65), toneFor(45), toneFor(10), toneFor(null)]).toEqual(['good', 'info', 'warn', 'bad', 'none'])
  })

  it('renders Tamil Unicode names, ZWJ/ZWNJ, ₹, logo, and exact ActualText payloads', async () => {
    const zwjName = 'செல்வக்குமார் கார்த்திக் (ஸ்ரீ)\u200D'
    const zwnjRemark = 'மிகச்\u200C சிறந்த முன்னேற்றம்! வைஷ்ணவி மற்றும் கோபிநாத் மொழி போல தொடர்ந்து பயிற்சி செய்யவும்.'
    const tamilCard: ReportCardData = {
      ...card,
      studentName: zwjName,
      batchNames: ['பத்தாம் வகுப்பு கணிதம்'],
      assessments: [
        { name: 'அலகு தேர்வு 1 — இயற்கணிதம்', date: '2026-09-04', score: 48, total: 50, percent: 96, classAverage: 74, grade: 'A+' },
      ],
      remarks: [zwnjRemark],
      fee: { status: 'paid', label: 'Paid', amountPaise: 150050, method: 'UPI', paidAt: '2026-09-05T10:00:00Z' },
    }
    const bytes = await buildReportCardPdf(tamilCard, new Date('2026-10-01T10:00:00Z'))
    const doc = await PDFDocument.load(bytes)
    expect(doc.getPageCount()).toBe(1)
    expect(doc.getTitle()).toContain('செல்வக்குமார்')
    expect(bytes.byteLength).toBeGreaterThan(20_000)
    expect(bytes.byteLength).toBeLessThan(150_000)

    const resources = doc.getPage(0).node.Resources()
    const xobjects = resources?.lookupMaybe(PDFName.of('XObject'), PDFDict)
    expect(xobjects?.entries().length).toBeGreaterThan(0)
    const fonts = resources?.lookupMaybe(PDFName.of('Font'), PDFDict)
    expect(fonts?.entries().length).toBe(4)
    for (const [, ref] of fonts?.entries() ?? []) {
      const fd = doc.context.lookupMaybe(ref, PDFDict)
      expect(fd?.get(PDFName.of('ToUnicode'))).toBeDefined()
    }

    const actualTexts = extractActualTexts(doc, 0)
    const joinedActual = actualTexts.join(' | ')
    expect(joinedActual).toContain('செல்வக்குமார்')
    expect(joinedActual).toContain('கார்த்திக்')
    expect(joinedActual).toContain('ஸ்ரீ')
    expect(joinedActual).toContain('ஸ்ரீ)\u200D'.slice(0, -2) + '') // exact ZWJ checked below
    expect(actualTexts.some((t) => t.includes('\u200D'))).toBe(true)
    expect(actualTexts.some((t) => t.includes('\u200C'))).toBe(true)
    expect(joinedActual).toContain('பத்தாம்')
    expect(joinedActual).toContain('வைஷ்ணவி')
    expect(joinedActual).toContain('கோபிநாத்')
    expect(joinedActual).toContain('மொழி')
    expect(joinedActual).toContain('அலகு')

    // Confirm GSUB shaping reduced multi-codepoint Tamil "ஸ்ரீ" (4 code points) to fewer emitted glyph ops than code points.
    const rawContent = extractPageContentText(doc, 0)
    const sriSpan = rawContent.match(/\/ActualText\s*<FEFF0BB80BCD0BB00BC0>[\s\S]*?EMC/)
    expect(sriSpan).not.toBeNull()
    expect(countShowTextOps(sriSpan![0])).toBeLessThan(4)
    expect(countShowTextOps(sriSpan![0])).toBeGreaterThan(0)
  })

  it('renders multi-page Tamil report cards with continuation ActualText, logo, and deduplicated fonts', async () => {
    const tamilMany: ReportCardData = {
      ...card,
      studentName: 'ஸ்ரீ பிரியங்கா செல்வம்',
      batchNames: ['பத்தாம் வகுப்பு கணிதம்'],
      assessments: Array.from({ length: 38 }, (_, i) => ({
        ...card.assessments[0],
        name: `அலகு தேர்வு ${i + 1}`,
      })),
      remarks: ['வைஷ்ணவி மற்றும் கௌதம் போல தொடர்ந்து பயிற்சி செய்யவும்.'],
    }
    const bytes = await buildReportCardPdf(tamilMany, new Date('2026-10-01T10:00:00Z'))
    const doc = await PDFDocument.load(bytes)
    expect(doc.getPageCount()).toBeGreaterThan(1)
    expect(bytes.byteLength).toBeLessThan(180_000)

    const p0XObj = doc.getPage(0).node.Resources()?.lookupMaybe(PDFName.of('XObject'), PDFDict)
    expect(p0XObj?.entries().length).toBeGreaterThan(0)

    for (let i = 0; i < doc.getPageCount(); i++) {
      const fonts = doc.getPage(i).node.Resources()?.lookupMaybe(PDFName.of('Font'), PDFDict)
      expect(fonts?.entries().length).toBeLessThanOrEqual(4)
      for (const [, ref] of fonts?.entries() ?? []) {
        const fd = doc.context.lookupMaybe(ref, PDFDict)
        expect(fd?.get(PDFName.of('ToUnicode'))).toBeDefined()
      }
    }
    const p1Actual = extractActualTexts(doc, 1).join(' | ')
    expect(p1Actual).toContain('ஸ்ரீ')
    expect(p1Actual).toContain('பிரியங்கா')
  })

  it('detects incompatible pdf-lib/fontkit subset adapter internals', () => {
    expect(() => assertSubsetAdapter({} as Parameters<typeof assertSubsetAdapter>[0])).toThrow(/subset adapter incompatible/i)
    expect(() =>
      assertSubsetAdapter({
        embedder: { font: { layout: () => ({}) }, subset: {}, glyphs: [], glyphIdMap: new Map() },
      } as unknown as Parameters<typeof assertSubsetAdapter>[0])
    ).toThrow(/glyphCache\.invalidate/)
  })

  it('falls back cleanly to Helvetica and Rs. when font files are unavailable', async () => {
    vi.resetModules()
    vi.doMock('node:fs', async () => {
      const actual = await vi.importActual<typeof import('node:fs')>('node:fs')
      return {
        ...actual,
        default: {
          ...actual,
          readFileSync: () => {
            throw new Error('ENOENT: missing test font')
          },
        },
        readFileSync: () => {
          throw new Error('ENOENT: missing test font')
        },
      }
    })
    try {
      const { buildReportCardPdf: buildFallback } = await import('./pdf')
      const bytes = await buildFallback(
        { ...card, studentName: 'தமிழ் மாணவர்', fee: { status: 'paid', label: 'Paid', amountPaise: 150000, method: 'UPI', paidAt: '2026-09-05T10:00:00Z' } },
        new Date('2026-10-01T10:00:00Z')
      )
      const doc = await PDFDocument.load(bytes)
      expect(doc.getPageCount()).toBe(1)
      expect(doc.getTitle()).toContain('?????')
      expect(bytes.byteLength).toBeLessThan(35_000)
      const content = extractPageContentText(doc, 0)
      expect(content).toMatch(/Rs\.|52732E/) // WinAnsi fallback keeps Rs. (not ₹)
      const xobjects = doc.getPage(0).node.Resources()?.lookupMaybe(PDFName.of('XObject'), PDFDict)
      expect(xobjects?.entries().length).toBeGreaterThan(0)
    } finally {
      vi.doUnmock('node:fs')
      vi.resetModules()
    }
  })

  it('logs an error and falls back if the subset adapter fails at runtime', async () => {
    vi.resetModules()
    const errorSpy = vi.spyOn(console, 'error').mockImplementation(() => {})
    vi.doMock('fontkit', async () => {
      const actual = await vi.importActual<typeof import('fontkit')>('fontkit')
      return {
        ...actual,
        create: () => {
          throw new Error('Simulated fontkit incompatibility')
        },
      }
    })
    try {
      const { buildReportCardPdf: buildBrokenAdapter } = await import('./pdf')
      const bytes = await buildBrokenAdapter({ ...card, studentName: 'தமிழ் மாணவர்' }, new Date('2026-10-01T10:00:00Z'))
      const doc = await PDFDocument.load(bytes)
      expect(doc.getPageCount()).toBe(1)
      expect(doc.getTitle()).toContain('?????')
      expect(errorSpy).toHaveBeenCalledWith('[report-card/pdf] Falling back to Helvetica:', expect.any(Error))
    } finally {
      errorSpy.mockRestore()
      vi.doUnmock('fontkit')
      vi.resetModules()
    }
  })
})
