import { NotificationPageClient } from '@/components/notifications/NotificationPageClient'

export const metadata = {
  title: 'Parent Notifications | SVR Tuition',
  description: 'View student attendance updates, exam results, and fee notices.',
}

export default function ParentNotificationsPage() {
  return <NotificationPageClient role="parent" />
}
