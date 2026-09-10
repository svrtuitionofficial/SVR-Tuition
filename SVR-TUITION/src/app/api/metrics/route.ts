import { NextRequest, NextResponse } from 'next/server'

function normalizeMetricPayload(raw: unknown) {
  if (!raw || typeof raw !== 'object') {
    return null
  }

  const payload = raw as Record<string, unknown>
  const name = typeof payload.name === 'string' ? payload.name.slice(0, 120) : 'unknown'
  const value = typeof payload.value === 'number' ? payload.value : Number(payload.value)

  return {
    name,
    value: Number.isFinite(value) ? value : 0,
    delta: typeof payload.delta === 'number' ? payload.delta : null,
    id: typeof payload.id === 'string' ? payload.id.slice(0, 120) : null,
    rating: typeof payload.rating === 'string' ? payload.rating.slice(0, 20) : null,
    timestamp: typeof payload.timestamp === 'number' ? payload.timestamp : Date.now(),
    path: typeof payload.path === 'string' ? payload.path.slice(0, 200) : null,
    unit: typeof payload.unit === 'string' ? payload.unit.slice(0, 20) : null,
    extra: payload.extra ?? null,
  }
}

export async function POST(request: NextRequest) {
  let rawBody: unknown

  try {
    rawBody = await request.json()
  } catch {
    return NextResponse.json({ error: 'Invalid JSON payload' }, { status: 400 })
  }

  const metric = normalizeMetricPayload(rawBody)
  if (!metric) {
    return NextResponse.json({ error: 'Invalid metric payload' }, { status: 400 })
  }

  console.info('[client-metric]', metric)

  return new NextResponse(null, {
    status: 204,
    headers: {
      'Cache-Control': 'no-store',
    },
  })
}
