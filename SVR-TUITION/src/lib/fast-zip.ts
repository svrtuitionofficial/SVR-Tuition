import { promisify } from 'node:util'
import * as zlib from 'node:zlib'

const deflateRawAsync = promisify(zlib.deflateRaw)

const PRECOMPRESSED_EXTENSIONS = new Set([
  'pdf',
  'jpg',
  'jpeg',
  'png',
  'webp',
  'gif',
  'avif',
  'heic',
  'zip',
  'gz',
  'tgz',
  'bz2',
  'xz',
  '7z',
  'rar',
  'mp3',
  'mp4',
  'm4a',
  'aac',
  'ogg',
  'webm',
  'docx',
  'xlsx',
  'pptx',
  'odt',
  'ods',
  'odp',
  'woff',
  'woff2',
])

// Standard IEEE 802.3 CRC-32 fallback for Node versions without zlib.crc32 (< 22.15).
let crcTable: Uint32Array | null = null
function getCrcTable(): Uint32Array {
  if (crcTable) return crcTable
  const table = new Uint32Array(256)
  for (let i = 0; i < 256; i++) {
    let c = i
    for (let j = 0; j < 8; j++) {
      c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1
    }
    table[i] = c >>> 0
  }
  crcTable = table
  return table
}

export function crc32(buf: Buffer): number {
  if (typeof zlib.crc32 === 'function') {
    return zlib.crc32(buf) >>> 0
  }
  const table = getCrcTable()
  let c = 0xffffffff
  for (let i = 0; i < buf.length; i++) {
    c = table[(c ^ buf[i]) & 0xff] ^ (c >>> 8)
  }
  return (c ^ 0xffffffff) >>> 0
}

function isPrecompressed(filename: string): boolean {
  const dot = filename.lastIndexOf('.')
  if (dot < 0 || dot === filename.length - 1) return false
  return PRECOMPRESSED_EXTENSIONS.has(filename.slice(dot + 1).toLowerCase())
}

function toDosDateTime(date: Date): { dosTime: number; dosDate: number } {
  const year = Math.max(1980, Math.min(2107, date.getUTCFullYear()))
  const month = date.getUTCMonth() + 1
  const day = date.getUTCDate()
  const hours = date.getUTCHours()
  const minutes = date.getUTCMinutes()
  const seconds = Math.floor(date.getUTCSeconds() / 2)
  return {
    dosTime: (hours << 11) | (minutes << 5) | seconds,
    dosDate: ((year - 1980) << 9) | (month << 5) | day,
  }
}

export interface ZipEntry {
  name: string
  data: string | Uint8Array | Buffer
  /** Override compression. Defaults to DEFLATE for compressible types and STORE for already-compressed files. */
  compress?: boolean
}

export interface ZipOptions {
  /** zlib DEFLATE level (0-9). Defaults to 6. */
  level?: number
  /** Timestamp written to ZIP headers (UTC). Defaults to now. */
  date?: Date
  /** Max concurrent zlib deflate tasks. Defaults to 4 (matches Node's default libuv threadpool). */
  concurrency?: number
}

interface PreparedEntry {
  nameBytes: Buffer
  rawSize: number
  payload: Buffer
  method: 0 | 8
  checksum: number
}

const FLAG_UTF8 = 0x0800
const VERSION_NEEDED = 20 // 2.0 (supports DEFLATE + UTF-8)

/**
 * Builds a PKZIP 2.0 archive using Node's native C++ zlib on the libuv threadpool.
 * Already-compressed formats (PDF, JPEG, PNG, ZIP, etc.) automatically use STORE mode
 * to avoid wasting CPU, and any entry whose deflated output isn't smaller falls back to STORE.
 */
export async function buildZipBuffer(entries: ZipEntry[], options: ZipOptions = {}): Promise<Buffer> {
  const level = options.level ?? 6
  const { dosTime, dosDate } = toDosDateTime(options.date ?? new Date())
  const concurrency = Math.max(1, Math.floor(options.concurrency ?? 4))

  const prepared: PreparedEntry[] = new Array(entries.length)
  let nextIndex = 0
  const workerCount = Math.min(concurrency, entries.length)
  const workers = Array.from({ length: workerCount }, async () => {
    while (true) {
      const i = nextIndex++
      if (i >= entries.length) return
      const entry = entries[i]
      const name = entry.name.replace(/^\/+/, '')
      const nameBytes = Buffer.from(name, 'utf8')
      const raw =
        typeof entry.data === 'string'
          ? Buffer.from(entry.data, 'utf8')
          : Buffer.isBuffer(entry.data)
            ? entry.data
            : Buffer.from(entry.data.buffer, entry.data.byteOffset, entry.data.byteLength)

      const checksum = crc32(raw)
      const shouldCompress = raw.length > 0 && level > 0 && (entry.compress ?? !isPrecompressed(name))

      if (shouldCompress) {
        const deflated = await deflateRawAsync(raw, { level })
        if (deflated.length < raw.length) {
          prepared[i] = { nameBytes, rawSize: raw.length, payload: deflated, method: 8 as const, checksum }
          continue
        }
      }
      prepared[i] = { nameBytes, rawSize: raw.length, payload: raw, method: 0 as const, checksum }
    }
  })
  await Promise.all(workers)

  // Compute exact output size up front so we do a single Buffer allocation.
  let centralSize = 0
  let localTotalSize = 0
  for (const e of prepared) {
    localTotalSize += 30 + e.nameBytes.length + e.payload.length
    centralSize += 46 + e.nameBytes.length
  }
  const totalSize = localTotalSize + centralSize + 22
  const out = Buffer.allocUnsafe(totalSize)

  let offset = 0
  const localOffsets: number[] = new Array(prepared.length)

  // Local file headers + file data
  for (let i = 0; i < prepared.length; i++) {
    const e = prepared[i]
    localOffsets[i] = offset

    out.writeUInt32LE(0x04034b50, offset) // Local file header signature
    out.writeUInt16LE(VERSION_NEEDED, offset + 4)
    out.writeUInt16LE(FLAG_UTF8, offset + 6)
    out.writeUInt16LE(e.method, offset + 8)
    out.writeUInt16LE(dosTime, offset + 10)
    out.writeUInt16LE(dosDate, offset + 12)
    out.writeUInt32LE(e.checksum, offset + 14)
    out.writeUInt32LE(e.payload.length, offset + 18)
    out.writeUInt32LE(e.rawSize, offset + 22)
    out.writeUInt16LE(e.nameBytes.length, offset + 26)
    out.writeUInt16LE(0, offset + 28) // extra field length
    offset += 30

    e.nameBytes.copy(out, offset)
    offset += e.nameBytes.length

    e.payload.copy(out, offset)
    offset += e.payload.length
  }

  // Central directory
  const centralStart = offset
  for (let i = 0; i < prepared.length; i++) {
    const e = prepared[i]

    out.writeUInt32LE(0x02014b50, offset) // Central directory header signature
    out.writeUInt16LE(VERSION_NEEDED, offset + 4) // version made by
    out.writeUInt16LE(VERSION_NEEDED, offset + 6) // version needed
    out.writeUInt16LE(FLAG_UTF8, offset + 8)
    out.writeUInt16LE(e.method, offset + 10)
    out.writeUInt16LE(dosTime, offset + 12)
    out.writeUInt16LE(dosDate, offset + 14)
    out.writeUInt32LE(e.checksum, offset + 16)
    out.writeUInt32LE(e.payload.length, offset + 20)
    out.writeUInt32LE(e.rawSize, offset + 24)
    out.writeUInt16LE(e.nameBytes.length, offset + 28)
    out.writeUInt16LE(0, offset + 30) // extra length
    out.writeUInt16LE(0, offset + 32) // comment length
    out.writeUInt16LE(0, offset + 34) // disk number start
    out.writeUInt16LE(0, offset + 36) // internal file attrs
    out.writeUInt32LE(0, offset + 38) // external file attrs
    out.writeUInt32LE(localOffsets[i], offset + 42)
    offset += 46

    e.nameBytes.copy(out, offset)
    offset += e.nameBytes.length
  }

  // End of central directory record
  out.writeUInt32LE(0x06054b50, offset)
  out.writeUInt16LE(0, offset + 4) // disk number
  out.writeUInt16LE(0, offset + 6) // central dir start disk
  out.writeUInt16LE(prepared.length, offset + 8)
  out.writeUInt16LE(prepared.length, offset + 10)
  out.writeUInt32LE(centralSize, offset + 12)
  out.writeUInt32LE(centralStart, offset + 16)
  out.writeUInt16LE(0, offset + 20) // comment length

  return out
}
