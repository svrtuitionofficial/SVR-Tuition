import { imagePerf } from '../../lib/device-tier'
import React, { useState } from 'react'
import { StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native'
import { Image } from 'expo-image'
import { palette } from '../../theme'
import { Text } from './Text'
import { getDefaultAvatar, resolveAvatarGender, type CharacterGender } from '../../lib/avatar-gender'

const GRADIENTS = ['#06b6d4', '#2563eb', '#7c3aed', '#059669', '#d97706', '#e11d48']

export function initialsOf(name?: string | null, email?: string | null): string {
  const src = (name || '').trim() || (email || '').trim()
  if (!src) return '?'
  const parts = src.split(/\s+/).filter(Boolean)
  if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase()
  return src.slice(0, 2).toUpperCase()
}

export type AvatarProps = {
  name?: string | null
  email?: string | null
  uri?: string | null
  gender?: CharacterGender | string | null
  size?: number
  shape?: 'circle' | 'rounded'
  style?: StyleProp<ViewStyle>
}

export function Avatar({
  name,
  email,
  uri,
  gender,
  size = 44,
  shape = 'circle',
  style,
}: AvatarProps) {
  const [loadError, setLoadError] = useState(false)
  const borderRadius = shape === 'circle' ? size / 2 : size / 3
  const resolvedGender = resolveAvatarGender(name, email, gender)
  const defaultSource = getDefaultAvatar(resolvedGender)

  const hasCustomUri = !!(uri && uri.trim().length > 0) && !loadError
  const source = hasCustomUri ? { uri } : defaultSource

  return (
    <View style={[styles.container, { width: size, height: size, borderRadius }, style]}>
      <Image
        source={source}
        style={{ width: size, height: size, borderRadius }}
        contentFit="cover"
        transition={imagePerf.transition}
        cachePolicy={imagePerf.cachePolicy}
        recyclingKey={hasCustomUri ? uri : undefined}
        onError={() => setLoadError(true)}
      />
    </View>
  )
}

const styles = StyleSheet.create({
  container: {
    overflow: 'hidden',
    backgroundColor: palette.indigo[50],
    alignItems: 'center',
    justifyContent: 'center',
  },
})
