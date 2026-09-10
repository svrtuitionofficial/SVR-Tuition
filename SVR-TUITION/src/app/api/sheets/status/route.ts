import { NextResponse } from 'next/server'
import { isGoogleConfigured, isDriveConfigured } from '@/lib/google-auth'
import { getSpreadsheetMeta } from '@/lib/google-sheets'
import { getConfiguredSpreadsheetId } from '@/lib/google-config'
import { createClient } from '@/lib/supabase/server'

export async function GET(): Promise<NextResponse> {
  // Verify admin authentication
  const supabase = await createClient()
  if (!supabase) {
    return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  }
  const { data: { user } } = await supabase.auth.getUser()

  if (!user) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'admin') {
    return NextResponse.json({ error: 'Forbidden' }, { status: 403 })
  }

  const sheetsConfigured = isGoogleConfigured()
  const driveConfigured = isDriveConfigured()
  const spreadsheetId = getConfiguredSpreadsheetId()

  if (!sheetsConfigured) {
    return NextResponse.json({
      configured: false,
      driveConfigured,
      spreadsheetId,
      spreadsheetUrl: spreadsheetId ? `https://docs.google.com/spreadsheets/d/${spreadsheetId}` : null,
    })
  }

  try {
    const meta = await getSpreadsheetMeta()
    return NextResponse.json({
      configured: true,
      driveConfigured,
      spreadsheetId,
      spreadsheetUrl: `https://docs.google.com/spreadsheets/d/${spreadsheetId}`,
      title: meta.title,
      sheets: meta.sheets,
    })
  } catch (error) {
    return NextResponse.json(
      {
        configured: true,
        driveConfigured,
        spreadsheetId,
        spreadsheetUrl: `https://docs.google.com/spreadsheets/d/${spreadsheetId}`,
        error: error instanceof Error ? error.message : String(error),
      },
      { status: 200 }
    )
  }
}
