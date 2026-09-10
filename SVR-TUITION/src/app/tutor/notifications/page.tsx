import { NotificationPageClient } from '@/components/notifications/NotificationPageClient'

export const metadata = {
  title: 'Tutor Notifications | SVR Tuition',
  description: 'View tutor updates, student submissions, and inquiries.',
}

export default function TutorNotificationsPage() {
  return <NotificationPageClient role="tutor" />
}
