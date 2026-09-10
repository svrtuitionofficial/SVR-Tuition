import React from 'react'
import * as Lucide from 'lucide-react-native'

/** Resolve a lucide icon by string name (mirrors the web IconMap). */
export function Icon({ name, size = 18, color, strokeWidth = 2 }: { name: string; size?: number; color?: string; strokeWidth?: number }) {
  const Cmp = (Lucide as unknown as Record<string, React.ComponentType<any>>)[name] ?? Lucide.LayoutDashboard
  return <Cmp size={size} color={color} strokeWidth={strokeWidth} />
}
