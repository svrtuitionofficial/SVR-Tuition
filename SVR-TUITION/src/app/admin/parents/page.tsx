import { redirect } from 'next/navigation'

/** Student and parent accounts are combined; keep old bookmarks redirecting to Students. */
export default function AdminParentsRedirectPage() {
  redirect('/admin/students')
}
