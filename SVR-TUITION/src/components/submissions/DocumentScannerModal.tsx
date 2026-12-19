'use client'

import React, { useCallback, useEffect, useRef, useState } from 'react'
import { Camera, FilePlus2, RotateCw, ScanLine, Trash2, Check } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { buildPdfFromJpegs, dataUrlToBytes } from '@/lib/scan-to-pdf'
import { cn } from '@/lib/utils'

type ScanFilter = 'bw' | 'grayscale' | 'original'

interface RawPage {
  id: string
  dataUrl: string
  rotation: number
}

interface DocumentScannerModalProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  onComplete: (file: File) => void
  title?: string
  maxPages?: number
}

const MAX_SCAN_EDGE = 1600

function renderFilteredCanvas(
  img: HTMLImageElement,
  rotation: number,
  filter: ScanFilter,
): HTMLCanvasElement {
  const rotated = rotation % 180 !== 0
  const srcW = rotated ? img.naturalHeight : img.naturalWidth
  const srcH = rotated ? img.naturalWidth : img.naturalHeight
  const scale = Math.min(1, MAX_SCAN_EDGE / Math.max(srcW, srcH))
  const outW = Math.max(1, Math.round(srcW * scale))
  const outH = Math.max(1, Math.round(srcH * scale))

  const canvas = document.createElement('canvas')
  canvas.width = outW
  canvas.height = outH
  const ctx = canvas.getContext('2d')
  if (!ctx) return canvas

  ctx.save()
  ctx.translate(outW / 2, outH / 2)
  ctx.rotate((rotation * Math.PI) / 180)
  const drawW = rotated ? outH : outW
  const drawH = rotated ? outW : outH
  ctx.drawImage(img, -drawW / 2, -drawH / 2, drawW, drawH)
  ctx.restore()

  if (filter !== 'original') {
    const imageData = ctx.getImageData(0, 0, outW, outH)
    const d = imageData.data
    for (let i = 0; i < d.length; i += 4) {
      const lum = 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2]
      if (filter === 'grayscale') {
        // Gentle contrast boost so handwritten ink stands out against paper.
        const v = Math.min(255, Math.max(0, (lum - 128) * 1.2 + 136))
        d[i] = d[i + 1] = d[i + 2] = v
      } else {
        // Clean document scan look: brighten light paper, darken pen ink.
        const v = lum > 168 ? 255 : Math.max(0, (lum - 45) * 1.55)
        d[i] = d[i + 1] = d[i + 2] = v
      }
    }
    ctx.putImageData(imageData, 0, 0)
  }

  return canvas
}

function loadImage(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image()
    img.onload = () => resolve(img)
    img.onerror = () => reject(new Error('Could not decode image'))
    img.src = src
  })
}

export function DocumentScannerModal({
  open,
  onOpenChange,
  onComplete,
  title = 'Scan Answer Script',
  maxPages = 10,
}: DocumentScannerModalProps) {
  const [pages, setPages] = useState<RawPage[]>([])
  const [filter, setFilter] = useState<ScanFilter>('bw')
  const [cameraActive, setCameraActive] = useState(false)
  const [busy, setBusy] = useState(false)
  const videoRef = useRef<HTMLVideoElement | null>(null)
  const streamRef = useRef<MediaStream | null>(null)
  const fileInputRef = useRef<HTMLInputElement | null>(null)

  const stopCamera = useCallback(() => {
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop())
      streamRef.current = null
    }
    setCameraActive(false)
  }, [])

  useEffect(() => {
    if (!open) {
      stopCamera()
      setPages([])
    }
    return () => stopCamera()
  }, [open, stopCamera])

  const startCamera = async () => {
    if (!navigator.mediaDevices?.getUserMedia) {
      toast.error('Camera is unavailable here — use Add Photo instead.')
      return
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: 'environment' }, width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: false,
      })
      streamRef.current = stream
      setCameraActive(true)
      window.setTimeout(() => {
        if (videoRef.current) {
          videoRef.current.srcObject = stream
          void videoRef.current.play()
        }
      }, 0)
    } catch {
      toast.error('Could not open camera. Allow camera access or tap Add Photo.')
    }
  }

  const captureFrame = () => {
    const video = videoRef.current
    if (!video || video.videoWidth === 0) return
    if (pages.length >= maxPages) {
      toast.error(`You can scan up to ${maxPages} pages at a time.`)
      return
    }
    const canvas = document.createElement('canvas')
    canvas.width = video.videoWidth
    canvas.height = video.videoHeight
    const ctx = canvas.getContext('2d')
    if (!ctx) return
    ctx.drawImage(video, 0, 0, canvas.width, canvas.height)
    const dataUrl = canvas.toDataURL('image/jpeg', 0.92)
    setPages((prev) => [...prev, { id: crypto.randomUUID(), dataUrl, rotation: 0 }])
  }

  const addFiles = (e: React.ChangeEvent<HTMLInputElement>) => {
    const files = Array.from(e.target.files ?? [])
    e.target.value = ''
    if (files.length === 0) return
    const room = maxPages - pages.length
    if (room <= 0) {
      toast.error(`Maximum ${maxPages} pages allowed.`)
      return
    }
    files.slice(0, room).forEach((f) => {
      const reader = new FileReader()
      reader.onload = () => {
        if (typeof reader.result === 'string') {
          setPages((prev) => (prev.length >= maxPages ? prev : [...prev, { id: crypto.randomUUID(), dataUrl: reader.result as string, rotation: 0 }]))
        }
      }
      reader.readAsDataURL(f)
    })
  }

  const rotatePage = (id: string) => {
    setPages((prev) => prev.map((p) => (p.id === id ? { ...p, rotation: (p.rotation + 90) % 360 } : p)))
  }

  const removePage = (id: string) => {
    setPages((prev) => prev.filter((p) => p.id !== id))
  }

  const finish = async () => {
    if (pages.length === 0) return
    setBusy(true)
    try {
      const rendered = []
      for (const p of pages) {
        const img = await loadImage(p.dataUrl)
        const canvas = renderFilteredCanvas(img, p.rotation, filter)
        const dataUrl = canvas.toDataURL('image/jpeg', filter === 'bw' ? 0.78 : 0.84)
        rendered.push({ bytes: dataUrlToBytes(dataUrl), width: canvas.width, height: canvas.height })
      }
      const stamp = new Date().toISOString().slice(0, 10)
      const pdfBytes = buildPdfFromJpegs(rendered)
      const pdfBuffer = pdfBytes.buffer.slice(pdfBytes.byteOffset, pdfBytes.byteOffset + pdfBytes.byteLength) as ArrayBuffer
      const file = new File([pdfBuffer], `scanned-answer-script-${stamp}.pdf`, { type: 'application/pdf' })
      stopCamera()
      onComplete(file)
      onOpenChange(false)
    } catch {
      toast.error('Could not build scanned PDF. Try again.')
    } finally {
      setBusy(false)
    }
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent className="sm:max-w-lg rounded-[28px] p-5 max-h-[90vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle className="flex items-center gap-2 text-base font-bold">
            <ScanLine className="w-5 h-5 text-amber-600" />
            {title}
          </DialogTitle>
          <DialogDescription className="text-xs">
            Capture or add pages on-device — free, private, and exported as one clean PDF.
          </DialogDescription>
        </DialogHeader>

        <div className="space-y-4">
          {/* Controls */}
          <div className="flex flex-wrap items-center gap-2">
            {cameraActive ? (
              <>
                <Button type="button" size="sm" onClick={captureFrame} className="gap-1.5 rounded-xl bg-amber-600 hover:bg-amber-700 text-white">
                  <Camera className="w-4 h-4" /> Capture Page
                </Button>
                <Button type="button" size="sm" variant="outline" onClick={stopCamera} className="rounded-xl">
                  Stop Camera
                </Button>
              </>
            ) : (
              <Button type="button" size="sm" variant="outline" onClick={startCamera} className="gap-1.5 rounded-xl">
                <Camera className="w-4 h-4" /> Open Camera
              </Button>
            )}
            <Button type="button" size="sm" variant="outline" onClick={() => fileInputRef.current?.click()} className="gap-1.5 rounded-xl">
              <FilePlus2 className="w-4 h-4" /> Add Photo
            </Button>
            <input ref={fileInputRef} type="file" accept="image/*" multiple className="hidden" onChange={addFiles} />
          </div>

          {cameraActive && (
            <div className="relative overflow-hidden rounded-2xl border border-slate-200 dark:border-slate-700 bg-black">
              <video ref={videoRef} playsInline muted className="w-full max-h-[260px] object-contain" />
            </div>
          )}

          {/* Filter pills */}
          <div className="flex items-center gap-1.5 text-xs">
            <span className="font-semibold text-muted-foreground mr-1">Enhancement:</span>
            {([
              { id: 'bw', label: 'B&W Scan' },
              { id: 'grayscale', label: 'Grayscale' },
              { id: 'original', label: 'Original' },
            ] as const).map((opt) => (
              <button
                key={opt.id}
                type="button"
                onClick={() => setFilter(opt.id)}
                className={cn(
                  'px-2.5 py-1 rounded-full font-semibold border transition-colors cursor-pointer',
                  filter === opt.id
                    ? 'bg-amber-600 text-white border-amber-600'
                    : 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300'
                )}
              >
                {opt.label}
              </button>
            ))}
          </div>

          {/* Pages grid */}
          {pages.length === 0 ? (
            <div className="rounded-2xl border-2 border-dashed border-slate-200 dark:border-slate-700 p-6 text-center text-xs text-muted-foreground">
              No pages yet. Open the camera or add photos of your answer sheet.
            </div>
          ) : (
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
              {pages.map((p, i) => (
                <div key={p.id} className="rounded-xl border border-slate-200 dark:border-slate-700 overflow-hidden bg-slate-100 dark:bg-slate-800">
                  <div className="relative h-28 flex items-center justify-center overflow-hidden p-1">
                    {/* eslint-disable-next-line @next/next/no-img-element */}
                    <img
                      src={p.dataUrl}
                      alt={`Scanned page ${i + 1}`}
                      style={{ transform: `rotate(${p.rotation}deg)` }}
                      className={cn(
                        'max-h-full max-w-full object-contain transition-transform',
                        filter === 'grayscale' && 'grayscale contrast-125',
                        filter === 'bw' && 'grayscale contrast-200 brightness-110'
                      )}
                    />
                    <span className="absolute top-1 left-1 rounded-md bg-black/65 px-1.5 py-0.5 text-[10px] font-bold text-white">
                      {i + 1}
                    </span>
                  </div>
                  <div className="flex items-center justify-between px-1.5 py-1 bg-white dark:bg-slate-900 border-t border-slate-200 dark:border-slate-700">
                    <button
                      type="button"
                      onClick={() => rotatePage(p.id)}
                      className="p-1 rounded-lg text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 cursor-pointer"
                      aria-label={`Rotate page ${i + 1}`}
                    >
                      <RotateCw className="w-3.5 h-3.5" />
                    </button>
                    <button
                      type="button"
                      onClick={() => removePage(p.id)}
                      className="p-1 rounded-lg text-rose-600 hover:bg-rose-50 dark:hover:bg-rose-950/40 cursor-pointer"
                      aria-label={`Remove page ${i + 1}`}
                    >
                      <Trash2 className="w-3.5 h-3.5" />
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>

        <DialogFooter className="gap-2 pt-2">
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)} className="rounded-xl">
            Cancel
          </Button>
          <Button
            type="button"
            onClick={finish}
            disabled={pages.length === 0 || busy}
            className="gap-1.5 rounded-xl bg-amber-600 hover:bg-amber-700 text-white font-bold"
          >
            <Check className="w-4 h-4" />
            {busy ? 'Creating PDF…' : `Use PDF (${pages.length} page${pages.length === 1 ? '' : 's'})`}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
