'use client'

import React, { useRef, useState } from 'react'
import { Download, Eye, Loader2, Paperclip, Trash2 } from 'lucide-react'
import { toast } from 'sonner'

import { Button } from '@/components/ui/button'
import { validateFile } from '@/lib/file-validation'
import { uploadFile } from '@/lib/upload-file'

interface CorrectedFilePickerProps {
  studentId: string
  fileUrl: string | null
  fileName: string | null
  viewEndpoint?: string
  onChange: (next: { url: string | null; name: string | null }) => void
}

/**
 * Shared tutor/admin picker for attaching a corrected PDF, text note, image,
 * or any non-executable file to a student submission evaluation.
 */
export function CorrectedFilePicker({
  studentId,
  fileUrl,
  fileName,
  viewEndpoint,
  onChange,
}: CorrectedFilePickerProps) {
  const inputRef = useRef<HTMLInputElement>(null)
  const [uploading, setUploading] = useState(false)

  const handleSelect = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    e.target.value = ''
    if (!file) return

    const validation = validateFile(file, 'corrected_submission')
    if (!validation.valid) {
      toast.error(validation.error || 'Invalid corrected file')
      return
    }

    setUploading(true)
    try {
      const result = await uploadFile(file, 'corrected_submission', studentId || 'general')
      onChange({
        url: result.url,
        name: result.fileName || file.name,
      })
      toast.success('Corrected file uploaded. Click Save to send it to the student.')
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to upload corrected file')
    } finally {
      setUploading(false)
    }
  }

  return (
    <div className="space-y-1.5">
      <input
        ref={inputRef}
        type="file"
        className="hidden"
        onChange={handleSelect}
        disabled={uploading}
      />

      <div className="flex flex-wrap items-center gap-2">
        <Button
          type="button"
          variant="outline"
          size="sm"
          disabled={uploading}
          onClick={() => inputRef.current?.click()}
          className="text-xs"
        >
          {uploading ? (
            <Loader2 className="h-3.5 w-3.5 mr-1.5 animate-spin" />
          ) : (
            <Paperclip className="h-3.5 w-3.5 mr-1.5" />
          )}
          {uploading ? 'Uploading...' : fileUrl ? 'Replace Corrected File' : 'Attach Corrected File (PDF / Any File)'}
        </Button>

        {fileUrl && (
          <div className="inline-flex items-center gap-1.5 rounded-lg border border-emerald-200 dark:border-emerald-800 bg-emerald-50/70 dark:bg-emerald-950/30 px-2.5 py-1 text-xs">
            <span className="font-medium text-emerald-800 dark:text-emerald-200 truncate max-w-[200px]">
              {fileName || 'Corrected file'}
            </span>
            {viewEndpoint && (
              <>
                <a
                  href={`${viewEndpoint}?kind=corrected`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="text-indigo-600 dark:text-indigo-400 hover:underline inline-flex items-center gap-0.5 font-semibold"
                  title="Preview corrected file"
                >
                  <Eye className="h-3.5 w-3.5" />
                  View
                </a>
                <a
                  href={`${viewEndpoint}?kind=corrected&mode=download`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="text-emerald-700 dark:text-emerald-300 hover:underline inline-flex items-center gap-0.5 font-semibold"
                  title="Download corrected file"
                >
                  <Download className="h-3.5 w-3.5" />
                </a>
              </>
            )}
            <button
              type="button"
              onClick={() => onChange({ url: null, name: null })}
              className="text-rose-600 hover:text-rose-700 ml-0.5 cursor-pointer"
              aria-label="Remove corrected file"
              title="Remove corrected file"
            >
              <Trash2 className="h-3.5 w-3.5" />
            </button>
          </div>
        )}
      </div>
    </div>
  )
}
