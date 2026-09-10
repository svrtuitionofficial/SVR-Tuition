import type { Metadata } from 'next'
import { OfflineRecovery } from './OfflineRecovery'

export const metadata: Metadata = {
  title: 'Offline',
  robots: {
    index: false,
    follow: false,
  },
}

export default function OfflinePage() {
  return (
    <main className="min-h-screen bg-background text-foreground flex items-center justify-center px-6 py-16">
      <OfflineRecovery />
    </main>
  )
}
