import React from 'react'
import { spacing } from '../../theme'
import { Button } from './Button'

/** "Show N more (M left)" footer for useWindowed lists. Renders nothing when the list is fully shown. */
export function ShowMore({ remaining, pageSize, onPress }: { remaining: number; pageSize: number; onPress: () => void }) {
  if (remaining <= 0) return null
  return <Button title={`Show ${Math.min(remaining, pageSize)} more (${remaining} left)`} variant="outline" size="sm" onPress={onPress} style={{ marginTop: spacing.md }} />
}
