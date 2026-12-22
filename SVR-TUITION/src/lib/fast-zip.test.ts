import JSZip from 'jszip'
import { randomBytes } from 'node:crypto'
import { describe, expect, it } from 'vitest'
import { buildZipBuffer, crc32 } from './fast-zip'

function readCompressionMethods(buf: Buffer): Record<string, number> {
  const methods: Record<string, number> = {}
  let offset = 0
  while (offset + 30 <= buf.length && buf.readUInt32LE(offset) === 0x04034b50) {
    const method = buf.readUInt16LE(offset + 8)
    const compSize = buf.readUInt32LE(offset + 18)
    const nameLen = buf.readUInt16LE(offset + 26)
    const extraLen = buf.readUInt16LE(offset + 28)
    const name = buf.subarray(offset + 30, offset + 30 + nameLen).toString('utf8')
    methods[name] = method
    offset += 30 + nameLen + extraLen + compSize
  }
  return methods
}

describe('fast-zip', () => {
  it('computes the standard IEEE CRC-32 check value', () => {
    expect(crc32(Buffer.from('123456789', 'ascii'))).toBe(0xcbf43926)
    expect(crc32(Buffer.alloc(0))).toBe(0)
  })

  it('round-trips text, UTF-8 names, empty files, and binary entries through JSZip', async () => {
    const repeatedJson = JSON.stringify(Array.from({ length: 200 }, (_, i) => ({ id: i, status: 'present' })))
    const pdfBytes = randomBytes(4096)
    const incompressibleTxt = randomBytes(2048)

    const archive = await buildZipBuffer(
      [
        { name: '/data.json', data: repeatedJson },
        { name: 'தமிழ்-notes.txt', data: 'Vanakkam SVR Tuition' },
        { name: 'empty.txt', data: '' },
        { name: 'paper.pdf', data: pdfBytes },
        { name: 'noise.txt', data: incompressibleTxt },
      ],
      { date: new Date('2026-10-06T05:30:00Z') }
    )

    const methods = readCompressionMethods(archive)
    expect(methods['data.json']).toBe(8) // DEFLATE
    expect(methods['paper.pdf']).toBe(0) // STORE (already compressed extension)
    expect(methods['empty.txt']).toBe(0) // STORE (empty)
    expect(methods['noise.txt']).toBe(0) // STORE fallback (deflate did not shrink it)

    const loaded = await JSZip.loadAsync(archive)
    expect(Object.keys(loaded.files).sort()).toEqual(['data.json', 'empty.txt', 'noise.txt', 'paper.pdf', 'தமிழ்-notes.txt'])
    expect(await loaded.file('data.json')!.async('string')).toBe(repeatedJson)
    expect(await loaded.file('தமிழ்-notes.txt')!.async('string')).toBe('Vanakkam SVR Tuition')
    expect(await loaded.file('empty.txt')!.async('string')).toBe('')
    expect(Buffer.from(await loaded.file('paper.pdf')!.async('uint8array')).equals(pdfBytes)).toBe(true)
    expect(Buffer.from(await loaded.file('noise.txt')!.async('uint8array')).equals(incompressibleTxt)).toBe(true)
  })

  it('builds a valid empty archive', async () => {
    const loaded = await JSZip.loadAsync(await buildZipBuffer([]))
    expect(Object.keys(loaded.files)).toEqual([])
  })
})
