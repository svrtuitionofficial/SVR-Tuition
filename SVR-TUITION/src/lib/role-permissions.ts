import { UserRole } from '@/types/database'

export const ROLE_ROUTE_ACCESS: Record<string, UserRole[]> = {
  '/admin': ['admin'],
  '/tutor': ['admin', 'tutor'],
  '/student': ['admin', 'student', 'parent'],
  '/parent': ['admin', 'student', 'parent'],
}

/**
 * Student and parent share one unified account & portal.
 * Maps any legacy `/parent` URL to its `/student` equivalent while preserving query params.
 */
export function mapLegacyParentPath(path: string): string | null {
  const qIndex = path.search(/[?#]/)
  const pathname = qIndex === -1 ? path : path.slice(0, qIndex)
  const suffix = qIndex === -1 ? '' : path.slice(qIndex)
  if (pathname === '/parent' || pathname === '/parent/') return `/student${suffix}`
  if (!pathname.startsWith('/parent/')) return null
  const clean = pathname.replace(/\/+$/, '')
  const twin = clean.replace(/^\/parent/, '/student')
  if (/^\/student\/(attendance|calendar|results|payments|insights|rewards|doubts|notifications|profile|work-done)(\/[^/]+)?$/.test(twin)) {
    return `${twin}${suffix}`
  }
  return `/student${suffix}`
}

export function getDashboardPathForRole(role: string): string {
  switch (role) {
    case 'admin':
      return '/admin'
    case 'tutor':
      return '/tutor'
    case 'student':
    case 'parent':
      return '/student'
    default:
      return '/login'
  }
}

export function canRoleAccessPath(role: string, path: string): boolean {
  const matchedRoute = Object.keys(ROLE_ROUTE_ACCESS).find((route) => path.startsWith(route))
  if (!matchedRoute) return true

  return ROLE_ROUTE_ACCESS[matchedRoute].includes(role as UserRole)
}
