import { NextRequest, NextResponse } from 'next/server'
import { signup } from '@/app/auth/actions'

/**
 * JSON wrapper around the existing `signup` server action so native clients
 * (React Native app) can create accounts without Server Action wire format.
 */
export async function POST(request: NextRequest) {
  let body: Record<string, unknown>
  try {
    body = await request.json()
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }

  const formData = new FormData()
  const fields = ['email', 'password', 'fullName', 'phone', 'fatherName', 'fatherPhone', 'motherName', 'motherPhone', 'address', 'dateOfBirth'] as const
  for (const key of fields) {
    const value = body[key]
    if (typeof value === 'string') formData.set(key, value)
  }

  const result = await signup(formData)
  if ('error' in result && result.error) {
    return NextResponse.json({ error: result.error }, { status: 400 })
  }
  return NextResponse.json(result)
}
