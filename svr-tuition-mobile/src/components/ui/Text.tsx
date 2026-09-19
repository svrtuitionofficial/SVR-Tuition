import React from 'react'
import { Text as RNText, StyleSheet, type TextProps, type TextStyle } from 'react-native'
import { fontSize, useTheme } from '../../theme'

type Variant = 'display' | 'title' | 'heading' | 'subheading' | 'body' | 'label' | 'caption' | 'small'
type Tone = 'default' | 'muted' | 'primary' | 'destructive' | 'success' | 'warning' | 'inverse'

const variants: Record<Variant, TextStyle> = {
  display: { fontSize: fontSize.xxxl, fontWeight: '800', letterSpacing: -0.5, lineHeight: 36 },
  title: { fontSize: fontSize.xxl, fontWeight: '700', letterSpacing: -0.3, lineHeight: 30 },
  heading: { fontSize: fontSize.lg, fontWeight: '700', lineHeight: 24 },
  subheading: { fontSize: fontSize.md, fontWeight: '600', lineHeight: 22 },
  body: { fontSize: fontSize.md, fontWeight: '400', lineHeight: 22 },
  label: { fontSize: fontSize.sm, fontWeight: '600', lineHeight: 20 },
  caption: { fontSize: fontSize.sm, fontWeight: '400', lineHeight: 20 },
  small: { fontSize: fontSize.xs, fontWeight: '500', lineHeight: 16 },
}

export type AppTextProps = TextProps & { variant?: Variant; tone?: Tone }

export function Text({ variant = 'body', tone = 'default', style, ...rest }: AppTextProps) {
  const { colors } = useTheme()
  const color =
    tone === 'muted' ? colors.mutedForeground
    : tone === 'primary' ? colors.primary
    : tone === 'destructive' ? colors.destructive
    : tone === 'success' ? colors.success
    : tone === 'warning' ? colors.warning
    : tone === 'inverse' ? '#ffffff'
    : colors.foreground
  // A caller overriding fontSize without a lineHeight would inherit the variant's fixed line box and clip
  // (worse under Android font scaling): keep the variant's ratio instead.
  const flat = style ? StyleSheet.flatten(style) : undefined
  const v = variants[variant]
  const lineHeight = flat?.fontSize && flat.lineHeight == null ? Math.round(flat.fontSize * (v.lineHeight! / v.fontSize!)) : undefined
  return (
    <RNText
      maxFontSizeMultiplier={MAX_FONT_SCALE}
      {...rest}
      style={[styles.base, v, { color }, style, lineHeight ? { lineHeight } : null]}
    />
  )
}

/** Honour the system font size (Android allows up to 200%) but stop before fixed-height rows/chips break. */
const MAX_FONT_SCALE = 1.6

const styles = StyleSheet.create({ base: { includeFontPadding: false } })
