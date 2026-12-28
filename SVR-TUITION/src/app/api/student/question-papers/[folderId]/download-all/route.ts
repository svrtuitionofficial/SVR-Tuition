import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { listFolderContents, isDescendantOfAny, downloadFileBufferFromDrive } from '@/lib/google-drive'
import { buildZipBuffer, type ZipEntry } from '@/lib/fast-zip'

export const dynamic = 'force-dynamic'
export const maxDuration = 60 // Allow sufficient time for bundling multiple files

export async function GET(
  req: NextRequest,
  { params }: { params: Promise<{ folderId: string }> }
) {
  try {
    const { folderId } = await params
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }

    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    // 1. Get the student's active batches
    const { data: enrollments } = await supabase
      .from('enrollments')
      .select('batch_id')
      .eq('student_id', user.id)
      .eq('is_active', true)

    const batchIds = enrollments?.map((e: { batch_id: string | null }) => e.batch_id).filter(Boolean) || []

    // 2. Get all assigned root folder Drive IDs for this student
    let query = supabase
      .from('question_paper_assignments')
      .select('folder:question_paper_folders!inner(drive_folder_id)')

    if (batchIds.length > 0) {
      query = query.or(`student_id.eq.${user.id},batch_id.in.(${batchIds.join(',')})`)
    } else {
      query = query.eq('student_id', user.id)
    }

    const { data: assignments, error: assignError } = await query
    if (assignError) throw assignError

    const rootFolderIds = (assignments || [])
      .map((a: any) => a.folder?.drive_folder_id)
      .filter(Boolean) as string[]

    if (rootFolderIds.length === 0) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    // 3. Security: verify the requested folderId is an assigned root or a descendant of one
    const hasAccess = await isDescendantOfAny(folderId, rootFolderIds)
    if (!hasAccess) {
      return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
    }

    // 4. List files inside this folder
    const contents = await listFolderContents(folderId)
    const files = contents.files || []

    if (files.length === 0) {
      return NextResponse.json({ error: 'No documents found in this folder' }, { status: 404 })
    }

    const entries: ZipEntry[] = []
    const url = new URL(req.url)
    const rawFolderName = url.searchParams.get('name') || 'Question-Papers'
    const safeFolderName = rawFolderName.replace(/[^a-zA-Z0-9_\- ]/g, '_').trim() || 'Question-Papers'

    // 5. Download files in batches to prevent rate limits while bounding serverless RAM usage
    const MAX_ZIP_INPUT_BYTES = 100 * 1024 * 1024 // 100 MiB safety ceiling
    const BATCH_SIZE = 5
    const usedNames = new Set<string>()
    let totalBytes = 0
    let tooLarge = false

    for (let i = 0; i < files.length && !tooLarge; i += BATCH_SIZE) {
      const batch = files.slice(i, i + BATCH_SIZE)
      const downloaded = await Promise.all(
        batch.map(async (file) => {
          try {
            const buffer = await downloadFileBufferFromDrive(file.id!)
            return { file, buffer }
          } catch (fileErr) {
            console.warn(`[Download All] Failed to download file ${file.id} (${file.name}):`, fileErr)
            return null
          }
        })
      )
      for (const item of downloaded) {
        if (!item) continue
        totalBytes += item.buffer.byteLength
        if (totalBytes > MAX_ZIP_INPUT_BYTES) {
          tooLarge = true
          break
        }
        const fileName = item.file.name || `document-${item.file.id}.pdf`
        let uniqueName = fileName
        let counter = 1
        while (usedNames.has(uniqueName)) {
          const dotIdx = fileName.lastIndexOf('.')
          if (dotIdx > 0) {
            uniqueName = `${fileName.substring(0, dotIdx)} (${counter})${fileName.substring(dotIdx)}`
          } else {
            uniqueName = `${fileName} (${counter})`
          }
          counter++
        }
        usedNames.add(uniqueName)
        entries.push({ name: uniqueName, data: item.buffer })
      }
    }

    if (tooLarge) {
      return NextResponse.json(
        { error: 'This folder is too large to download as one ZIP. Please download files individually.' },
        { status: 413 }
      )
    }

    // 6. Generate ZIP buffer via native zlib (STORE mode automatically skips wasted DEFLATE on PDFs/images)
    const zipBuffer = await buildZipBuffer(entries, { level: 6 })

    const encodedFileName = encodeURIComponent(`${safeFolderName}-Papers.zip`)

    const zipUint8 = new Uint8Array(zipBuffer.buffer, zipBuffer.byteOffset, zipBuffer.byteLength) as unknown as BodyInit

    return new NextResponse(zipUint8, {
      status: 200,
      headers: {
        'Content-Type': 'application/zip',
        'Content-Disposition': `attachment; filename="${safeFolderName}-Papers.zip"; filename*=UTF-8''${encodedFileName}`,
        'Content-Length': zipBuffer.length.toString(),
        'Cache-Control': 'no-cache, no-store, must-revalidate',
      },
    })
  } catch (error: any) {
    console.error('[API] Error in download-all question papers:', error)
    return NextResponse.json({ error: error.message || 'Failed to download zip' }, { status: 500 })
  }
}
