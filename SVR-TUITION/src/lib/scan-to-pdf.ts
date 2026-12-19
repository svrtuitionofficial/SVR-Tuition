/**
 * Zero-dependency JPEG-to-PDF builder for scanned answer scripts.
 * Embeds each JPEG directly as a DCTDecode XObject so pages stay small and sharp.
 */
export interface ScannedJpegPage {
  bytes: Uint8Array
  width: number
  height: number
}

function asciiBytes(text: string): Uint8Array {
  const out = new Uint8Array(text.length)
  for (let i = 0; i < text.length; i++) out[i] = text.charCodeAt(i) & 0xff
  return out
}

function concatBytes(chunks: Uint8Array[]): Uint8Array {
  const total = chunks.reduce((sum, c) => sum + c.length, 0)
  const out = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    out.set(chunk, offset)
    offset += chunk.length
  }
  return out
}

/** Builds a valid multi-page PDF fitting each page onto A4 portrait/landscape proportions (pt). */
export function buildPdfFromJpegs(pages: ScannedJpegPage[]): Uint8Array {
  if (pages.length === 0) throw new Error('At least one scanned page is required.')

  const parts: Uint8Array[] = [asciiBytes('%PDF-1.4\n%\xFF\xFF\xFF\xFF\n')]
  const offsets: number[] = [0]
  let byteLength = parts[0].length

  const pushBytes = (data: Uint8Array) => {
    parts.push(data)
    byteLength += data.length
  }

  const startObj = (id: number) => {
    offsets[id] = byteLength
    pushBytes(asciiBytes(`${id} 0 obj\n`))
  }

  const endObj = () => pushBytes(asciiBytes('\nendobj\n'))

  // Object layout:
  // 1: Catalog, 2: Pages
  // For page i (0-based):
  //   pageObj = 3 + i*3
  //   contentObj = 4 + i*3
  //   imageObj = 5 + i*3
  const pageIds: number[] = pages.map((_, i) => 3 + i * 3)

  startObj(1)
  pushBytes(asciiBytes('<< /Type /Catalog /Pages 2 0 R >>'))
  endObj()

  startObj(2)
  pushBytes(asciiBytes(`<< /Type /Pages /Kids [${pageIds.map((id) => `${id} 0 R`).join(' ')}] /Count ${pages.length} >>`))
  endObj()

  const A4_SHORT = 595.28
  const A4_LONG = 841.89

  pages.forEach((page, i) => {
    const safeW = Math.max(1, Math.round(page.width))
    const safeH = Math.max(1, Math.round(page.height))
    const landscape = safeW > safeH
    const boxW = landscape ? A4_LONG : A4_SHORT
    const boxH = landscape ? A4_SHORT : A4_LONG
    const scale = Math.min(boxW / safeW, boxH / safeH)
    const drawW = (safeW * scale).toFixed(2)
    const drawH = (safeH * scale).toFixed(2)
    const offsetX = ((boxW - safeW * scale) / 2).toFixed(2)
    const offsetY = ((boxH - safeH * scale) / 2).toFixed(2)

    const pageId = 3 + i * 3
    const contentId = 4 + i * 3
    const imageId = 5 + i * 3

    startObj(pageId)
    pushBytes(
      asciiBytes(
        `<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${boxW.toFixed(2)} ${boxH.toFixed(2)}] ` +
          `/Resources << /XObject << /Im${i} ${imageId} 0 R >> >> /Contents ${contentId} 0 R >>`
      )
    )
    endObj()

    const stream = `q\n${drawW} 0 0 ${drawH} ${offsetX} ${offsetY} cm\n/Im${i} Do\nQ\n`
    startObj(contentId)
    pushBytes(asciiBytes(`<< /Length ${stream.length} >>\nstream\n${stream}endstream`))
    endObj()

    startObj(imageId)
    pushBytes(
      asciiBytes(
        `<< /Type /XObject /Subtype /Image /Width ${safeW} /Height ${safeH} ` +
          `/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${page.bytes.length} >>\nstream\n`
      )
    )
    pushBytes(page.bytes)
    pushBytes(asciiBytes('\nendstream'))
    endObj()
  })

  const totalObjects = offsets.length
  const xrefStart = byteLength
  let xref = `xref\n0 ${totalObjects}\n0000000000 65535 f \n`
  for (let id = 1; id < totalObjects; id++) {
    xref += `${String(offsets[id]).padStart(10, '0')} 00000 n \n`
  }
  xref += `trailer\n<< /Size ${totalObjects} /Root 1 0 R >>\nstartxref\n${xrefStart}\n%%EOF`
  pushBytes(asciiBytes(xref))

  return concatBytes(parts)
}

export function dataUrlToBytes(dataUrl: string): Uint8Array {
  const base64 = dataUrl.split(',')[1] ?? ''
  const binary = atob(base64)
  const out = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i)
  return out
}
