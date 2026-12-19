import { describe, expect, it } from 'vitest'
import { buildPdfFromJpegs } from './scan-to-pdf'

describe('buildPdfFromJpegs', () => {
  it('throws when no pages are provided', () => {
    expect(() => buildPdfFromJpegs([])).toThrow(/At least one scanned page/)
  })

  it('produces a valid multi-page PDF header, object count, and EOF marker', () => {
    const fakeJpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0xff, 0xd9])
    const pdf = buildPdfFromJpegs([
      { bytes: fakeJpeg, width: 1200, height: 1600 },
      { bytes: fakeJpeg, width: 1600, height: 1200 },
    ])
    const text = new TextDecoder('latin1').decode(pdf)
    expect(text.startsWith('%PDF-1.4')).toBe(true)
    expect(text).toContain('/Count 2')
    expect(text).toContain('/Filter /DCTDecode')
    expect(text).toContain('/Im0 5 0 R')
    expect(text).toContain('/Im1 8 0 R')
    expect(text.endsWith('%%EOF')).toBe(true)
  })
})
