import React, { useRef } from 'react'
import { ActivityIndicator, Animated, Pressable, StyleSheet, View, type GestureResponderEvent, type PressableProps, type StyleProp, type ViewStyle } from 'react-native'
import { radius, spacing, TOUCH_TARGET, useTheme, palette } from '../../theme'
import { haptics } from '../../lib/haptics'
import { prefersReducedMotion } from './Motion'
import { Text } from './Text'

type Variant = 'primary' | 'secondary' | 'outline' | 'ghost' | 'destructive' | 'success'
type Size = 'sm' | 'md' | 'lg'

export type ButtonProps = Omit<PressableProps, 'style'> & {
  title?: string
  variant?: Variant
  size?: Size
  loading?: boolean
  icon?: React.ReactNode
  iconRight?: React.ReactNode
  fullWidth?: boolean
  haptic?: boolean
  style?: StyleProp<ViewStyle>
  children?: React.ReactNode
}

export function Button({
  title,
  variant = 'primary',
  size = 'md',
  loading,
  icon,
  iconRight,
  fullWidth,
  disabled,
  haptic = true,
  style,
  onPress,
  onPressIn,
  onPressOut,
  children,
  ...rest
}: ButtonProps) {
  const { colors, isDark } = useTheme()
  const isDisabled = disabled || loading
  const scale = useRef(new Animated.Value(1)).current

  const animateScale = (toValue: number) => {
    if (!prefersReducedMotion() && !isDisabled) {
      Animated.spring(scale, {
        toValue,
        useNativeDriver: true,
        speed: 55,
        bounciness: 3,
      }).start()
    }
  }

  const bg =
    variant === 'primary' ? colors.primary
    : variant === 'secondary' ? colors.secondary
    : variant === 'destructive' ? colors.destructive
    : variant === 'success' ? colors.success
    : 'transparent'

  const fg =
    variant === 'primary' ? '#ffffff'
    : variant === 'destructive' || variant === 'success' ? (isDark ? '#0b1220' : '#ffffff')
    : variant === 'secondary' ? colors.secondaryForeground
    : variant === 'outline' ? colors.foreground
    : colors.primary

  const height = size === 'sm' ? 40 : size === 'lg' ? 56 : TOUCH_TARGET

  const flatStyle = (StyleSheet.flatten(style) || {}) as ViewStyle
  const containerStyle: ViewStyle = {}
  const innerStyle: ViewStyle = { ...flatStyle }

  const CONTAINER_KEYS: (keyof ViewStyle)[] = [
    'flex',
    'flexGrow',
    'flexShrink',
    'flexBasis',
    'alignSelf',
    'margin',
    'marginTop',
    'marginBottom',
    'marginLeft',
    'marginRight',
    'marginHorizontal',
    'marginVertical',
    'position',
    'top',
    'bottom',
    'left',
    'right',
    'zIndex',
  ]

  for (const key of CONTAINER_KEYS) {
    if (key in innerStyle) {
      ;(containerStyle as any)[key] = innerStyle[key]
      delete (innerStyle as any)[key]
    }
  }

  const isFlexOrFull = fullWidth || containerStyle.flex !== undefined || containerStyle.flexGrow !== undefined

  return (
    <Animated.View
      style={[
        { transform: [{ scale }] },
        fullWidth && { width: '100%' },
        containerStyle,
      ]}
    >
      <Pressable
        accessibilityRole="button"
        accessibilityState={{ disabled: !!isDisabled, busy: !!loading }}
        disabled={isDisabled}
        android_ripple={{
          color: variant === 'primary' ? 'rgba(255,255,255,0.25)' : palette.slate[300],
          borderless: false,
        }}
        onPressIn={(e: GestureResponderEvent) => {
          animateScale(0.97)
          onPressIn?.(e)
        }}
        onPressOut={(e: GestureResponderEvent) => {
          animateScale(1)
          onPressOut?.(e)
        }}
        onPress={(e: GestureResponderEvent) => {
          if (haptic && !isDisabled) haptics.lightClick()
          onPress?.(e)
        }}
        style={({ pressed }) => [
          styles.base,
          {
            minHeight: height,
            backgroundColor: bg,
            opacity: isDisabled ? 0.55 : pressed ? 0.9 : 1,
            borderColor: variant === 'outline' ? colors.inputBorder : 'transparent',
            borderWidth: variant === 'outline' ? 1 : 0,
          },
          isFlexOrFull && { width: '100%', alignSelf: 'stretch' },
          size === 'sm' && { paddingHorizontal: spacing.md },
          innerStyle,
        ]}
        {...rest}
      >
        {loading ? (
          <ActivityIndicator color={fg} size={size === 'sm' ? 'small' : 'small'} />
        ) : (
          <View style={styles.row}>
            {icon}
            {title ? (
              <Text variant={size === 'sm' ? 'label' : 'subheading'} style={{ color: fg }}>
                {title}
              </Text>
            ) : (
              children
            )}
            {iconRight}
          </View>
        )}
      </Pressable>
    </Animated.View>
  )
}

export function IconButton({
  children,
  onPress,
  onPressIn,
  onPressOut,
  label,
  style,
  haptic = true,
  size = TOUCH_TARGET,
  ...rest
}: Omit<PressableProps, 'style'> & {
  children: React.ReactNode
  label: string
  haptic?: boolean
  style?: StyleProp<ViewStyle>
  size?: number
}) {
  const { colors } = useTheme()
  const scale = useRef(new Animated.Value(1)).current

  const animateScale = (toValue: number) => {
    if (!prefersReducedMotion()) {
      Animated.spring(scale, {
        toValue,
        useNativeDriver: true,
        speed: 55,
        bounciness: 3,
      }).start()
    }
  }

  return (
    <Animated.View style={{ transform: [{ scale }] }}>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={label}
        hitSlop={6}
        android_ripple={{ color: palette.slate[300], borderless: true }}
        onPressIn={(e) => {
          animateScale(0.92)
          onPressIn?.(e)
        }}
        onPressOut={(e) => {
          animateScale(1)
          onPressOut?.(e)
        }}
        onPress={(e) => {
          if (haptic) haptics.lightClick()
          onPress?.(e)
        }}
        style={({ pressed }) => [
          {
            width: size,
            height: size,
            borderRadius: size / 2,
            alignItems: 'center',
            justifyContent: 'center',
            backgroundColor: pressed ? colors.muted : 'transparent',
          },
          style,
        ]}
        {...rest}
      >
        {children}
      </Pressable>
    </Animated.View>
  )
}

const styles = StyleSheet.create({
  base: {
    borderRadius: radius.lg,
    paddingHorizontal: spacing.lg,
    alignItems: 'center',
    justifyContent: 'center',
    overflow: 'hidden',
  },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
})

