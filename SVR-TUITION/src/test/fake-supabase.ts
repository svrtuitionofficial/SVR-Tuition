/**
 * Minimal chainable Supabase stand-in for route tests. Every query records its table, operation, payload and
 * filters; `resolve` decides the `{ data, error }` it settles with.
 */
export type FakeCall = {
  table: string
  op: 'select' | 'insert' | 'upsert' | 'update' | 'delete'
  payload?: unknown
  options?: unknown
  filters: Array<[string, ...unknown[]]>
  single: boolean
}

export type FakeResult = { data?: unknown; error?: unknown; count?: number | null }

export function fakeSupabase(resolve: (call: FakeCall) => FakeResult | undefined, user: { id: string } | null = { id: 'user-1' }) {
  const calls: FakeCall[] = []

  function builder(table: string) {
    const call: FakeCall = { table, op: 'select', filters: [], single: false }
    let opSet = false
    const settle = () => {
      calls.push(call)
      const r = resolve(call) ?? {}
      return { data: r.data ?? null, error: r.error ?? null, count: r.count ?? null }
    }
    const proxy: any = new Proxy(
      {},
      {
        get(_t, prop: string) {
          if (prop === 'then') return (ok: any, fail: any) => Promise.resolve().then(settle).then(ok, fail)
          if (['insert', 'upsert', 'update', 'delete'].includes(prop)) {
            return (payload?: unknown, options?: unknown) => {
              call.op = prop as FakeCall['op']
              call.payload = payload
              call.options = options
              opSet = true
              return proxy
            }
          }
          if (prop === 'select') {
            return () => {
              if (!opSet) call.op = 'select'
              return proxy
            }
          }
          if (prop === 'single' || prop === 'maybeSingle') {
            return () => {
              call.single = true
              return proxy
            }
          }
          return (...args: unknown[]) => {
            call.filters.push([prop, ...args])
            return proxy
          }
        },
      }
    )
    return proxy
  }

  const client = {
    from: (table: string) => builder(table),
    auth: {
      getUser: async () => ({ data: { user }, error: null }),
      admin: {
        deleteUser: async () => ({ error: null }),
        listUsers: async () => ({ data: { users: [] }, error: null }),
      },
    },
  }
  return { client, calls }
}

/** Value of the first `.eq(column, value)` filter on a call. */
export function eqOf(call: FakeCall, column: string): unknown {
  return call.filters.find((f) => f[0] === 'eq' && f[1] === column)?.[2]
}
