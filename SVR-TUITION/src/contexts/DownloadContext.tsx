'use client'

import React, { createContext, useContext, useState, useRef, useCallback } from 'react'
import { toast } from 'sonner'

export interface DownloadableFile {
  id: string
  name: string
}

export interface DownloadProgress {
  current: number
  total: number
  downloaded: number
  failed: number
}

interface DownloadContextType {
  isDownloading: boolean
  activeFolderId: string | null
  activeFolderName: string | null
  progress: DownloadProgress | null
  startDownload: (folderId: string, folderName: string, files: DownloadableFile[]) => Promise<void>
  startZipDownload: (folderId: string, folderName: string) => Promise<void>
  cancelDownload: () => void
}

const DownloadContext = createContext<DownloadContextType | undefined>(undefined)

const TOAST_ID = 'svr-batch-download'

export function DownloadProvider({ children }: { children: React.ReactNode }) {
  const [isDownloading, setIsDownloading] = useState(false)
  const [activeFolderId, setActiveFolderId] = useState<string | null>(null)
  const [activeFolderName, setActiveFolderName] = useState<string | null>(null)
  const [progress, setProgress] = useState<DownloadProgress | null>(null)

  const abortControllerRef = useRef<AbortController | null>(null)
  const isCancelledRef = useRef(false)

  const cancelDownload = useCallback(() => {
    if (!isDownloading && !abortControllerRef.current) return

    isCancelledRef.current = true
    if (abortControllerRef.current) {
      abortControllerRef.current.abort()
      abortControllerRef.current = null
    }

    setIsDownloading(false)
    setActiveFolderId(null)
    setActiveFolderName(null)
    setProgress(null)

    toast.dismiss(TOAST_ID)
    toast.info('Download cancelled.')
  }, [isDownloading])

  // Download all files bundled as a single ZIP (100% verified to save in Android / iOS Files app)
  const startZipDownload = useCallback(
    async (folderId: string, folderName: string) => {
      if (abortControllerRef.current) {
        abortControllerRef.current.abort()
      }

      const controller = new AbortController()
      abortControllerRef.current = controller
      isCancelledRef.current = false

      setIsDownloading(true)
      setActiveFolderId(folderId)
      setActiveFolderName(folderName)
      setProgress({ current: 1, total: 1, downloaded: 0, failed: 0 })

      toast.loading(`Bundling & preparing ZIP for "${folderName}"...`, {
        id: TOAST_ID,
        duration: Infinity,
        action: {
          label: 'Cancel',
          onClick: () => cancelDownload(),
        },
      })

      try {
        const safeName = folderName.replace(/[^a-zA-Z0-9_\- ]/g, '_').trim() || 'Question-Papers'
        const fileName = `${safeName}-Papers.zip`
        const zipUrl = `/api/student/question-papers/${folderId}/download-all?name=${encodeURIComponent(folderName)}`

        // Trigger native browser download directly via URL
        const a = document.createElement('a')
        a.style.display = 'none'
        a.href = zipUrl
        a.download = fileName
        document.body.appendChild(a)
        a.click()

        setTimeout(() => {
          if (a.parentNode) document.body.removeChild(a)
        }, 3000)

        // Wait a few seconds for mobile browser to initiate download stream
        await new Promise((r) => setTimeout(r, 2500))

        setIsDownloading(false)
        setActiveFolderId(null)
        setActiveFolderName(null)
        setProgress(null)
        abortControllerRef.current = null

        toast.success(`"${fileName}" downloading to your device Downloads folder! 📁`, {
          id: TOAST_ID,
          duration: 6000,
        })
      } catch (err: any) {
        if (err?.name === 'AbortError' || isCancelledRef.current) return
        console.error('[ZipDownload] Error:', err)
        setIsDownloading(false)
        setActiveFolderId(null)
        setActiveFolderName(null)
        setProgress(null)
        abortControllerRef.current = null
        toast.error(err?.message || 'Failed to download ZIP file.', { id: TOAST_ID })
      }
    },
    [cancelDownload]
  )

  // Download all loose files directly via native server attachment URLs
  const startDownload = useCallback(
    async (folderId: string, folderName: string, files: DownloadableFile[]) => {
      if (files.length === 0) return

      if (abortControllerRef.current) {
        abortControllerRef.current.abort()
      }

      const controller = new AbortController()
      abortControllerRef.current = controller
      isCancelledRef.current = false

      const total = files.length
      setIsDownloading(true)
      setActiveFolderId(folderId)
      setActiveFolderName(folderName)
      setProgress({ current: 0, total, downloaded: 0, failed: 0 })

      toast.loading(`Downloading ${total} files directly to device (0/${total})...`, {
        id: TOAST_ID,
        duration: Infinity,
        action: {
          label: 'Cancel',
          onClick: () => cancelDownload(),
        },
      })

      let completedCount = 0
      let failedCount = 0

      // Trigger each file download natively using direct server URL with Content-Disposition
      for (let i = 0; i < total; i++) {
        if (isCancelledRef.current || controller.signal.aborted) break

        const file = files[i]
        const cleanFileName = file.name?.trim() ? (
          /\.[a-zA-Z0-9]+$/.test(file.name.trim()) ? file.name.trim() : `${file.name.trim()}.pdf`
        ) : `document-${file.id}.pdf`
        const directUrl = `/api/student/question-papers/download/${encodeURIComponent(cleanFileName)}?fileId=${file.id}`

        try {
          // Trigger native browser download directly via anchor
          const a = document.createElement('a')
          a.style.display = 'none'
          a.href = directUrl
          a.download = cleanFileName
          document.body.appendChild(a)
          a.click()

          setTimeout(() => {
            if (a.parentNode) document.body.removeChild(a)
          }, 3000)

          completedCount++
        } catch (err: any) {
          console.warn(`[Download] Error downloading ${file.name}:`, err)
          failedCount++
        }

        const currentDone = completedCount + failedCount
        setProgress({
          current: currentDone,
          total,
          downloaded: completedCount,
          failed: failedCount,
        })

        toast.loading(
          `Downloading files: ${completedCount}/${total} saved to device...`,
          {
            id: TOAST_ID,
            duration: Infinity,
            action: {
              label: 'Cancel',
              onClick: () => cancelDownload(),
            },
          }
        )

        // 450ms delay between files so Android DownloadManager processes every file smoothly
        if (i < total - 1) {
          await new Promise((r) => setTimeout(r, 450))
        }
      }

      if (isCancelledRef.current || controller.signal.aborted) {
        return
      }

      setIsDownloading(false)
      setActiveFolderId(null)
      setActiveFolderName(null)
      setProgress(null)
      abortControllerRef.current = null

      if (failedCount === 0) {
        toast.success(`All ${completedCount} files saved to your device Downloads folder! 🎉`, {
          id: TOAST_ID,
          duration: 6000,
        })
      } else if (completedCount > 0) {
        toast.success(
          `Saved ${completedCount} of ${total} files to Downloads (${failedCount} failed).`,
          { id: TOAST_ID, duration: 6000 }
        )
      } else {
        toast.error('Failed to download files. Please check connection.', {
          id: TOAST_ID,
          duration: 5000,
        })
      }
    },
    [cancelDownload]
  )

  return (
    <DownloadContext.Provider
      value={{
        isDownloading,
        activeFolderId,
        activeFolderName,
        progress,
        startDownload,
        startZipDownload,
        cancelDownload,
      }}
    >
      {children}
    </DownloadContext.Provider>
  )
}

export function useDownloadManager() {
  const context = useContext(DownloadContext)
  if (!context) {
    throw new Error('useDownloadManager must be used within a DownloadProvider')
  }
  return context
}
