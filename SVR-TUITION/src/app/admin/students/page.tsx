'use client'

import { UserManager } from '@/components/admin/UserManager'

/**
 * /admin/students (port of the Flutter `AdminStudentsScreen`): the shared `UserManager` with server-side
 * search + paging, bulk selection (activate / deactivate / export CSV / fee reminder / move to batch), add /
 * edit / reset password / delete. Reads `?q=` (global search "See all") to seed the search box.
 */
export default function StudentsPage() {
  return <UserManager role="student" />
}
