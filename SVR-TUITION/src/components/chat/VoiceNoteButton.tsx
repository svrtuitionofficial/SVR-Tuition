'use client'

import React, { useCallback, useEffect, useRef, useState } from 'react'
import { Mic, Square, X } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'

const MAX_DURATION_SEC = 120

function pickMimeType(): { mimeType: string; ext: string } {
  if (typeof MediaRecorder === 'undefined') return { mimeType: 'audio/webm', ext: 'webm' }
  const candidates = [
    { mimeType: 'audio/webm;codecs=opus', ext: 'webm' },
    { mimeType: 'audio/webm', ext: 'webm' },
    { mimeType: 'audio/mp4', ext: 'm4a' },
    { mimeType: 'audio/ogg;codecs=opus', ext: 'ogg' },
  ]
  for (const c of candidates) {
    if (MediaRecorder.isTypeSupported(c.mimeType)) return c
  }
  return { mimeType: '', ext: 'webm' }
}

function formatTimer(sec: number): string {
  const m = Math.floor(sec / 60)
  const s = sec % 60
  return `${m}:${String(s).padStart(2, '0')}`
}

interface VoiceNoteButtonProps {
  disabled?: boolean
  onRecorded: (file: File) => void | Promise<void>
  className?: string
  compact?: boolean
}

export function VoiceNoteButton({ disabled, onRecorded, className, compact = true }: VoiceNoteButtonProps) {
  const [recording, setRecording] = useState(false)
  const [seconds, setSeconds] = useState(0)
  const recorderRef = useRef<MediaRecorder | null>(null)
  const streamRef = useRef<MediaStream | null>(null)
  const chunksRef = useRef<Blob[]>([])
  const timerRef = useRef<number | null>(null)
  const cancelledRef = useRef(false)
  const mounted = useRef(false)
  const requesting = useRef(false)

  const cleanup = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearInterval(timerRef.current)
      timerRef.current = null
    }
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop())
      streamRef.current = null
    }
    recorderRef.current = null
    if (mounted.current) {
      setRecording(false)
      setSeconds(0)
    }
  }, [])

  useEffect(() => {
    mounted.current = true
    return () => {
      mounted.current = false
      cancelledRef.current = true
      const recorder = recorderRef.current
      if (recorder) {
        recorder.onstop = null
        recorder.ondataavailable = null
      }
      cleanup()
    }
  }, [cleanup])

  const stop = useCallback((cancel: boolean) => {
    cancelledRef.current = cancel
    const rec = recorderRef.current
    if (rec && rec.state !== 'inactive') {
      rec.stop()
    } else {
      cleanup()
    }
  }, [cleanup])

  const start = async () => {
    if (disabled || recorderRef.current || requesting.current) return
    if (!navigator.mediaDevices?.getUserMedia || typeof MediaRecorder === 'undefined') {
      toast.error('Voice recording is not supported in this browser.')
      return
    }
    requesting.current = true
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true })
      if (!mounted.current) {
        stream.getTracks().forEach(track => track.stop())
        return
      }
      streamRef.current = stream
      const picked = pickMimeType()
      const recorder = picked.mimeType
        ? new MediaRecorder(stream, { mimeType: picked.mimeType, audioBitsPerSecond: 32000 })
        : new MediaRecorder(stream)

      chunksRef.current = []
      cancelledRef.current = false
      recorderRef.current = recorder

      recorder.ondataavailable = (ev) => {
        if (ev.data && ev.data.size > 0) chunksRef.current.push(ev.data)
      }
      recorder.onstop = () => {
        const shouldSend = !cancelledRef.current && chunksRef.current.length > 0
        const blobType = recorder.mimeType || picked.mimeType || 'audio/webm'
        const blob = new Blob(chunksRef.current, { type: blobType })
        const ext = blobType.includes('mp4') ? 'm4a' : blobType.includes('ogg') ? 'ogg' : picked.ext
        cleanup()
        if (!shouldSend || blob.size === 0) return
        const file = new File([blob], `voice-note-${Date.now()}.${ext}`, { type: blobType.split(';')[0] })
        void onRecorded(file)
      }

      recorder.start()
      setRecording(true)
      setSeconds(0)
      const startedAt = performance.now()
      timerRef.current = window.setInterval(() => {
        const elapsed = Math.floor((performance.now() - startedAt) / 1000)
        setSeconds(Math.min(elapsed, MAX_DURATION_SEC))
        if (elapsed >= MAX_DURATION_SEC) stop(false)
      }, 1000)
    } catch (err) {
      cleanup()
      if (!mounted.current) return
      const name = err instanceof DOMException || err instanceof Error ? err.name : ''
      if (name === 'NotAllowedError' || name === 'PermissionDeniedError') {
        toast.error('Microphone access was blocked. Allow microphone permission in your browser/app settings and try again.')
      } else if (name === 'NotFoundError' || name === 'DevicesNotFoundError') {
        toast.error('No microphone found on this device.')
      } else if (name === 'NotReadableError' || name === 'TrackStartError') {
        toast.error('Microphone is busy or could not be started. Close other apps using the mic and try again.')
      } else if (name === 'SecurityError') {
        toast.error('Microphone access requires a secure (HTTPS) connection and allowed site policy.')
      } else {
        toast.error('Could not access microphone. Please check your device settings and try again.')
      }
    } finally {
      requesting.current = false
    }
  }

  if (recording) {
    return (
      <div className={cn('inline-flex items-center gap-1.5 rounded-full bg-rose-50 dark:bg-rose-950/50 border border-rose-200 dark:border-rose-800 px-2 py-1 shrink-0', className)}>
        <span className="h-2 w-2 rounded-full bg-rose-500 animate-pulse" aria-hidden="true" />
        <span className="text-[11px] font-bold tabular-nums text-rose-700 dark:text-rose-300">{formatTimer(seconds)}</span>
        <button
          type="button"
          onClick={() => stop(true)}
          aria-label="Cancel voice note"
          className="p-1 rounded-full text-slate-500 hover:text-slate-800 dark:hover:text-white cursor-pointer"
        >
          <X className="w-3.5 h-3.5" />
        </button>
        <button
          type="button"
          onClick={() => stop(false)}
          aria-label="Finish voice note"
          className="p-1 rounded-full bg-rose-600 text-white hover:bg-rose-700 cursor-pointer"
        >
          <Square className="w-3 h-3 fill-current" />
        </button>
      </div>
    )
  }

  return (
    <Button
      type="button"
      variant="outline"
      size={compact ? 'icon' : 'sm'}
      onClick={start}
      disabled={disabled}
      aria-label="Record voice note"
      title="Record voice note (max 2 min)"
      className={cn(compact ? 'h-10 w-10 rounded-full shrink-0' : 'gap-1.5 rounded-xl shrink-0', 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300', className)}
    >
      <Mic className="w-4 h-4" />
      {!compact && 'Voice note'}
    </Button>
  )
}
