import ProfilePage from '@/components/profile/ProfilePage'

export const metadata = { title: 'Profile' }

export default function AdminProfileRoute() {
  return <ProfilePage role="admin" />
}
