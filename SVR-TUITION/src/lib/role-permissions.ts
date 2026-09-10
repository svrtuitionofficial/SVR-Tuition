import { UserRole } from '@/types/database'

export const ROLE_ROUTE_ACCESS: Record<string, UserRole[]> = {
  '/admin': ['admin'],
  '/tutor': ['admin', 'tutor'],
  '/student': ['admin', 'student'],
  '/parent': ['admin', 'parent'],
}

export function getDashboardPathForRole(role: string): string {
  switch (role) {
    case 'admin':
      return '/admin'
    case 'tutor':
      return '/tutor'
    case 'student':
      return '/student'
    case 'parent':
      return '/parent'
    default:
      return '/login'
  }
}

export function canRoleAccessPath(role: string, path: string): boolean {
  const matchedRoute = Object.keys(ROLE_ROUTE_ACCESS).find((route) => path.startsWith(route))
  if (!matchedRoute) return true

  return ROLE_ROUTE_ACCESS[matchedRoute].includes(role as UserRole)
}
