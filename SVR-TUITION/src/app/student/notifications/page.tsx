import { NotificationPageClient } from '@/components/notifications/NotificationPageClient'

export const metadata = {
  title: 'Notifications & Activity | SVR Tuition',
  description: 'View tuition announcements, homework alerts, and messages.',
}

export default function StudentNotificationsPage() {
  return <NotificationPageClient role="student" />
}
