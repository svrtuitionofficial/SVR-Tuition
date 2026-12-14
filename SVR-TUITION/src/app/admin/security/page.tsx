import { SecurityBackups } from '@/components/workspaces/AdminControl'
import { requireFullAdmin } from '@/lib/admin-control/auth'
import { NextResponse } from 'next/server'
import { redirect } from 'next/navigation'

export const metadata = { title: 'Security & Backups' }

export default async function Page() {
  if (await requireFullAdmin() instanceof NextResponse) redirect('/admin')
  return <SecurityBackups />
}
