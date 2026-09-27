import React from 'react'
import * as Lucide from '../../lib/lucide-icons'

/** Resolve a lucide icon by string name (mirrors the web IconMap). Names must appear in the generated shim. */
export function Icon({ name, size = 18, color, strokeWidth = 2 }: { name: string; size?: number; color?: string; strokeWidth?: number }) {
  const Cmp = (Lucide as unknown as Record<string, React.ComponentType<any>>)[name] ?? Lucide.LayoutDashboard
  return <Cmp size={size} color={color} strokeWidth={strokeWidth} />
}
