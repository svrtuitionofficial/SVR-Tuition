import type { ReactNode } from 'react'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'

export default function LoginLayout({ children }: { children: ReactNode }) {
  return <MotionRouteChrome>{children}</MotionRouteChrome>
}
