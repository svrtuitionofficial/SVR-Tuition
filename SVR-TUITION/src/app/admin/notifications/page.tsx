import { NotificationPageClient } from '@/components/notifications/NotificationPageClient'

export const metadata = {
  title: 'Admin Notifications | SVR Tuition',
  description: 'View administrative alerts, payment updates, and notices.',
}

export default function AdminNotificationsPage() {
  return <NotificationPageClient role="admin" />
}
