import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { downloadFileBufferFromDrive } from '@/lib/google-drive'

export const dynamic = 'force-dynamic'

function resolveFileMimeAndName(inputFileName: string): { mimeType: string; finalFileName: string } {
  const name = inputFileName.trim() || 'Question-Paper.pdf'
  const lower = name.toLowerCase()

  if (lower.endsWith('.pdf')) {
    return { mimeType: 'application/pdf', finalFileName: name }
  }
  if (lower.endsWith('.docx')) {
    return { mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', finalFileName: name }
  }
  if (lower.endsWith('.doc')) {
    return { mimeType: 'application/msword', finalFileName: name }
  }
  if (lower.endsWith('.xlsx')) {
    return { mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', finalFileName: name }
  }
  if (lower.endsWith('.xls')) {
    return { mimeType: 'application/vnd.ms-excel', finalFileName: name }
  }
  if (lower.endsWith('.png')) {
    return { mimeType: 'image/png', finalFileName: name }
  }
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
    return { mimeType: 'image/jpeg', finalFileName: name }
  }
  if (lower.endsWith('.zip')) {
    return { mimeType: 'application/zip', finalFileName: name }
  }

  // Default to PDF for question papers if no extension is present
  return {
    mimeType: 'application/pdf',
    finalFileName: `${name}.pdf`,
  }
}

export async function GET(req: NextRequest) {
  try {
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
    const rawFileName = searchParams.get('fileName') || 'question-paper.pdf'

    if (!fileId) {
      return NextResponse.json({ error: 'Missing fileId' }, { status: 400 })
    }

    const buffer = await downloadFileBufferFromDrive(fileId)
    const { mimeType, finalFileName } = resolveFileMimeAndName(rawFileName)

    // Clean safe filename for standard ASCII and encoded UTF-8 for international characters
    const safeAsciiName = finalFileName.replace(/[^\w\s\-\.\(\)\[\]]/g, '_').trim() || 'question-paper.pdf'
    const encodedFileName = encodeURIComponent(finalFileName)

    const body = new Uint8Array(buffer.buffer, buffer.byteOffset, buffer.byteLength) as unknown as BodyInit
    return new NextResponse(body, {
      status: 200,
      headers: {
        'Content-Type': mimeType,
        'Content-Disposition': `attachment; filename="${safeAsciiName}"`,
        'Content-Length': buffer.length.toString(),
        'Cache-Control': 'no-cache, no-store, must-revalidate',
      },
    })
  } catch (error: any) {
    console.error('[API] Error downloading question paper file:', error)
    return NextResponse.json({ error: error.message || 'Download failed' }, { status: 500 })
  }
}
