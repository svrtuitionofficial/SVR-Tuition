import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { downloadFileBufferFromDrive } from '@/lib/google-drive'

export const dynamic = 'force-dynamic'

function resolveFileMime(inputFileName: string): string {
  const lower = inputFileName.toLowerCase().trim()

  if (lower.endsWith('.pdf')) return 'application/pdf'
  if (lower.endsWith('.docx')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
  if (lower.endsWith('.doc')) return 'application/msword'
  if (lower.endsWith('.xlsx')) return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
  if (lower.endsWith('.xls')) return 'application/vnd.ms-excel'
  if (lower.endsWith('.png')) return 'image/png'
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg'
  if (lower.endsWith('.zip')) return 'application/zip'

  return 'application/pdf'
}

export async function GET(
  req: NextRequest,
  { params }: { params: Promise<{ fileName: string }> }
) {
  try {
    const { fileName: rawPathFileName } = await params
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const { searchParams } = new URL(req.url)
    const fileId = searchParams.get('fileId')

    if (!fileId) {
      return NextResponse.json({ error: 'Missing fileId' }, { status: 400 })
    }

    const decodedFileName = decodeURIComponent(rawPathFileName || searchParams.get('fileName') || 'question-paper.pdf')
    const finalFileName = /\.[a-zA-Z0-9]+$/.test(decodedFileName) ? decodedFileName : `${decodedFileName}.pdf`
    const mimeType = resolveFileMime(finalFileName)

    const buffer = await downloadFileBufferFromDrive(fileId)
    const safeHeaderFileName = finalFileName.replace(/["\r\n]/g, '_').trim()

    const body = new Uint8Array(buffer.buffer, buffer.byteOffset, buffer.byteLength) as unknown as BodyInit
    return new NextResponse(body, {
      status: 200,
      headers: {
        'Content-Type': mimeType,
        'Content-Disposition': `attachment; filename="${safeHeaderFileName}"`,
        'Content-Length': buffer.length.toString(),
        'Cache-Control': 'no-cache, no-store, must-revalidate',
      },
    })
  } catch (error: any) {
    console.error('[API] Error downloading question paper file by name:', error)
    return NextResponse.json({ error: error.message || 'Download failed' }, { status: 500 })
  }
}
