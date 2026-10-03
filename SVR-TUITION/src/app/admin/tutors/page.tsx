'use client'

import { UserManager } from '@/components/admin/UserManager'

/**
 * /admin/tutors (port of the Flutter `AdminTutorsScreen`): the shared `UserManager` with server-side search +
 * paging, bulk selection (activate / deactivate / export CSV), add / edit / reset password. Reads `?q=`
 * (global search "See all") to seed the search box.
 */
export default function TutorsPage() {
  return <UserManager role="tutor" />
}
