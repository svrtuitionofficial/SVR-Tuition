'use client'

import type { ReactNode } from 'react'
import { Toaster } from 'sonner'
import { MotionProvider } from '@/lib/motion'
import { AppOpeningSplash } from '@/components/ui/AppOpeningSplash'

interface MotionRouteChromeProps {
  children: ReactNode
}

export function MotionRouteChrome({ children }: MotionRouteChromeProps) {
  return (
    <MotionProvider>
      <AppOpeningSplash />
      {children}
      <Toaster
        position="top-right"
        toastOptions={{
          style: {
            background: 'hsl(var(--card))',
            color: 'hsl(var(--card-foreground))',
            border: '1px solid hsl(var(--border))',
          },
          className: 'shadow-lg backdrop-blur-sm',
        }}
        closeButton
        richColors
        expand
      />
    </MotionProvider>
  )
}
