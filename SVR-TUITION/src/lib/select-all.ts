/**
 * Paged reads of a growing table (port of the Flutter `lib/screens/admin/components/paged_select.dart`).
 * PostgREST caps one response at 1000 rows, so a bare select of a large table (students, enrollments)
 * silently truncated; below 1000 rows this is still one round trip.
 */

const PAGE = 1000

export interface PagedResult<T> {
  data: T[] | null
  error: unknown
}

/** Every row of an ordered query. `page(from, to)` must apply `.range(from, to)` on a stable order. */
export async function selectAll<T>(
  page: (from: number, to: number) => PromiseLike<PagedResult<T>>,
  cap = 20000
): Promise<T[]> {
  const rows: T[] = []
  for (let from = 0; from < cap; from += PAGE) {
    const { data, error } = await page(from, from + PAGE - 1)
    if (error) throw error
    const batch = data ?? []
    rows.push(...batch)
    if (batch.length < PAGE) break
  }
  return rows
}

/** `.in()` id lists split at 200 so the request URL stays well under proxy limits. */
export function idChunks<T>(ids: T[], size = 200): T[][] {
  const out: T[][] = []
  for (let i = 0; i < ids.length; i += size) out.push(ids.slice(i, i + size))
  return out
}
