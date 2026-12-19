/**
 * Client-side image compression for chat & Doubt Desk uploads.
 * Keeps phone photos small (~200-400 KB) so they stay well under Vercel's 4.5 MB
 * request-body limit and stretch Google Drive storage 10x-20x longer.
 */

const COMPRESSIBLE_MIME_TYPES = new Set(['image/jpeg', 'image/png', 'image/webp'])
const SKIP_UNDER_BYTES = 400 * 1024
const MAX_DIMENSION_PX = 1600
const JPEG_QUALITY = 0.82
const MAX_PNG_KEEP_BYTES = 1.5 * 1024 * 1024

function replaceExtension(filename: string, ext: string): string {
  const dot = filename.lastIndexOf('.')
  const base = dot > 0 ? filename.slice(0, dot) : filename
  return `${base}.${ext}`
}

function hasTransparency(ctx: CanvasRenderingContext2D, width: number, height: number): boolean {
  try {
    // Sample a coarse grid instead of scanning every pixel of a 1600px image.
    const stepX = Math.max(1, Math.floor(width / 64))
    const stepY = Math.max(1, Math.floor(height / 64))
    const data = ctx.getImageData(0, 0, width, height).data
    for (let y = 0; y < height; y += stepY) {
      for (let x = 0; x < width; x += stepX) {
        if (data[(y * width + x) * 4 + 3] < 250) return true
      }
    }
    return false
  } catch {
    return false
  }
}

function loadImage(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const objectUrl = URL.createObjectURL(file)
    const img = new Image()
    img.onload = () => {
      URL.revokeObjectURL(objectUrl)
      resolve(img)
    }
    img.onerror = () => {
      URL.revokeObjectURL(objectUrl)
      reject(new Error('Image decode failed'))
    }
    img.src = objectUrl
  })
}

function canvasToBlob(canvas: HTMLCanvasElement, mimeType: string, quality?: number): Promise<Blob | null> {
  return new Promise((resolve) => canvas.toBlob(resolve, mimeType, quality))
}

/**
 * Resize and compress a JPEG/PNG/WebP image in the browser before upload.
 * Non-image files, GIFs/SVGs, small files (<= 400 KB), and undecodable formats
 * are returned untouched.
 */
export async function compressChatImage(file: File): Promise<File> {
  if (typeof window === 'undefined' || typeof document === 'undefined') return file
  const mime = (file.type || '').toLowerCase()
  if (!COMPRESSIBLE_MIME_TYPES.has(mime)) return file
  if (file.size <= SKIP_UNDER_BYTES) return file

  try {
    const img = await loadImage(file)
    const naturalW = img.naturalWidth || img.width
    const naturalH = img.naturalHeight || img.height
    if (!naturalW || !naturalH) return file

    const scale = Math.min(1, MAX_DIMENSION_PX / Math.max(naturalW, naturalH))
    const width = Math.max(1, Math.round(naturalW * scale))
    const height = Math.max(1, Math.round(naturalH * scale))

    const canvas = document.createElement('canvas')
    canvas.width = width
    canvas.height = height
    const ctx = canvas.getContext('2d')
    if (!ctx) return file

    ctx.imageSmoothingEnabled = true
    ctx.imageSmoothingQuality = 'high'
    ctx.drawImage(img, 0, 0, width, height)

    const isPng = mime === 'image/png'
    const transparent = isPng && hasTransparency(ctx, width, height)

    // Keep transparent PNGs as PNG when reasonably sized.
    if (transparent && file.size <= MAX_PNG_KEEP_BYTES && scale === 1) {
      return file
    }

    let targetMime = transparent ? 'image/png' : mime === 'image/webp' ? 'image/webp' : 'image/jpeg'
    let blob = await canvasToBlob(canvas, targetMime, targetMime === 'image/png' ? undefined : JPEG_QUALITY)

    // If a large transparent PNG is still huge, convert to JPEG on a white backdrop.
    if ((!blob || blob.size >= file.size) && isPng && file.size > MAX_PNG_KEEP_BYTES) {
      ctx.save()
      ctx.globalCompositeOperation = 'destination-over'
      ctx.fillStyle = '#ffffff'
      ctx.fillRect(0, 0, width, height)
      ctx.restore()
      targetMime = 'image/jpeg'
      blob = await canvasToBlob(canvas, targetMime, JPEG_QUALITY)
    }

    if (!blob || blob.size === 0 || blob.size >= file.size) return file

    const ext = targetMime === 'image/webp' ? 'webp' : targetMime === 'image/png' ? 'png' : 'jpg'
    const nextName = mime === targetMime ? file.name : replaceExtension(file.name, ext)
    return new File([blob], nextName, { type: targetMime, lastModified: file.lastModified })
  } catch {
    return file
  }
}
