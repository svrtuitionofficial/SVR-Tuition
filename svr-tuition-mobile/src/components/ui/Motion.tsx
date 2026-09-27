import React, { useEffect, useMemo, useRef, useState } from 'react'
import { AccessibilityInfo, Animated, Easing, Pressable, StyleSheet, type PressableProps, type StyleProp, type ViewStyle } from 'react-native'
import { haptics } from '../../lib/haptics'
import { isLowEnd, motionScale, staggerLimit } from '../../lib/device-tier'

// Honour the OS "reduce motion" setting: animations collapse to their end state.
let reduceMotion = false
AccessibilityInfo.isReduceMotionEnabled().then((v) => { reduceMotion = v }).catch(() => {})
AccessibilityInfo.addEventListener('reduceMotionChanged', (v) => { reduceMotion = v })
export const prefersReducedMotion = () => reduceMotion

/** Duration/delay budget scaled by device tier (low-end phones get shorter, less staggered motion). */
export const ms = (base: number) => Math.round(base * motionScale)

/** Smooth Apple/Material deceleration curve (cubic-bezier(0.16, 1, 0.3, 1)). */
export const FLUID_EASING = Easing.bezier(0.16, 1, 0.3, 1)

type RevealProps = {
  children: React.ReactNode
  delay?: number
  from?: number
  scaleFrom?: number
  direction?: 'up' | 'down' | 'left' | 'right' | 'none'
  style?: StyleProp<ViewStyle>
}

/**
 * Organic fade + subtle scale + directional slide on mount.
 * Runs 100% on the native render thread (60/120 FPS).
 */
export function Reveal({
  children,
  delay = 0,
  from = 12,
  scaleFrom = 0.98,
  direction = 'up',
  style,
}: RevealProps) {
  const v = useRef(new Animated.Value(reduceMotion ? 1 : 0)).current

  useEffect(() => {
    if (reduceMotion) {
      v.setValue(1)
      return
    }
    const a = Animated.timing(v, {
      toValue: 1,
      duration: ms(300),
      delay: ms(delay),
      easing: FLUID_EASING,
      useNativeDriver: true,
    })
    a.start()
    return () => a.stop()
  }, [v, delay])

  const transform: any[] = []

  if (scaleFrom < 1) {
    transform.push({
      scale: v.interpolate({ inputRange: [0, 1], outputRange: [scaleFrom, 1] }),
    })
  }

  if (direction === 'up') {
    transform.push({
      translateY: v.interpolate({ inputRange: [0, 1], outputRange: [from, 0] }),
    })
  } else if (direction === 'down') {
    transform.push({
      translateY: v.interpolate({ inputRange: [0, 1], outputRange: [-from, 0] }),
    })
  } else if (direction === 'left') {
    transform.push({
      translateX: v.interpolate({ inputRange: [0, 1], outputRange: [from, 0] }),
    })
  } else if (direction === 'right') {
    transform.push({
      translateX: v.interpolate({ inputRange: [0, 1], outputRange: [-from, 0] }),
    })
  }

  return (
    <Animated.View style={[style, { opacity: v, transform }]}>
      {children}
    </Animated.View>
  )
}

/** Staggers sibling children by incrementing delay per item. */
export function Stagger({
  children,
  staggerMs = 45,
  initialDelay = 0,
  from = 10,
  scaleFrom = 0.98,
}: {
  children: React.ReactNode
  staggerMs?: number
  initialDelay?: number
  from?: number
  scaleFrom?: number
}) {
  const arr = React.Children.toArray(children)
  return (
    <>
      {arr.map((child, idx) =>
        // Past the tier's budget items mount plainly: a 40-row stagger is 40 native animation nodes on a 2 GB phone.
        idx < staggerLimit ? (
          <Reveal
            key={idx}
            delay={initialDelay + idx * staggerMs}
            from={from}
            scaleFrom={scaleFrom}
          >
            {child}
          </Reveal>
        ) : (
          <React.Fragment key={idx}>{child}</React.Fragment>
        ),
      )}
    </>
  )
}

type TapProps = Omit<PressableProps, 'style'> & {
  /** Visual box (padding, background, border). Scales on press. */
  style?: StyleProp<ViewStyle>
  /** Layout only (flex, flexBasis, width). Applied to the hit area, never scaled. */
  containerStyle?: StyleProp<ViewStyle>
  scale?: number
  haptic?: boolean
  children?: React.ReactNode
}

/** Pressable with a fluid native spring scale-down on press and tactile haptic response. */
export function Tap({
  style,
  containerStyle,
  scale = 0.97,
  haptic = true,
  onPress,
  onPressIn,
  onPressOut,
  children,
  ...rest
}: TapProps) {
  const s = useRef(new Animated.Value(1)).current

  const to = (toValue: number) => {
    if (!reduceMotion) {
      Animated.spring(s, {
        toValue,
        useNativeDriver: true,
        speed: 50,
        bounciness: 3,
      }).start()
    }
  }

  const opacity = s.interpolate({
    inputRange: [scale, 1],
    outputRange: [0.92, 1],
  })

  // If containerStyle is not explicitly provided, pass through flex layout properties to Pressable so it doesn't collapse
  const resolvedContainerStyle = useMemo(() => {
    if (containerStyle) return containerStyle
    const flattened = StyleSheet.flatten(style)
    return flattened && (flattened.flex !== undefined || flattened.flexGrow !== undefined || flattened.width !== undefined)
      ? {
          flex: flattened.flex,
          flexGrow: flattened.flexGrow,
          flexShrink: flattened.flexShrink,
          flexBasis: flattened.flexBasis,
          width: flattened.width,
        }
      : undefined
  }, [containerStyle, style])

  return (
    <Pressable
      {...rest}
      style={resolvedContainerStyle}
      onPressIn={(e) => {
        to(scale)
        onPressIn?.(e)
      }}
      onPressOut={(e) => {
        to(1)
        onPressOut?.(e)
      }}
      onPress={(e) => {
        if (haptic) haptics.lightClick()
        onPress?.(e)
      }}
    >
      <Animated.View
        style={[style, { transform: [{ scale: s }], opacity }]}
      >
        {children}
      </Animated.View>
    </Pressable>
  )
}

/** Subtle breathing pulse animation (ideal for live alerts, online dots, badge indicators). */
export function Pulse({
  children,
  minScale = 0.92,
  maxScale = 1.08,
  minOpacity = 0.75,
  maxOpacity = 1,
  duration = 1800,
  style,
}: {
  children: React.ReactNode
  minScale?: number
  maxScale?: number
  minOpacity?: number
  maxOpacity?: number
  duration?: number
  style?: StyleProp<ViewStyle>
}) {
  const anim = useRef(new Animated.Value(0)).current

  useEffect(() => {
    if (reduceMotion) return
    const loop = Animated.loop(
      Animated.sequence([
        Animated.timing(anim, {
          toValue: 1,
          duration: duration / 2,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
        Animated.timing(anim, {
          toValue: 0,
          duration: duration / 2,
          easing: Easing.inOut(Easing.ease),
          useNativeDriver: true,
        }),
      ])
    )
    loop.start()
    return () => loop.stop()
  }, [anim, duration])

  const scale = anim.interpolate({
    inputRange: [0, 1],
    outputRange: [minScale, maxScale],
  })
  const opacity = anim.interpolate({
    inputRange: [0, 1],
    outputRange: [minOpacity, maxOpacity],
  })

  return (
    <Animated.View
      style={[
        style,
        reduceMotion ? undefined : { transform: [{ scale }], opacity },
      ]}
    >
      {children}
    </Animated.View>
  )
}

/** Animates 0 → target once on mount / whenever target changes (dashboard stat numbers). */
export function useCountUp(target: number, duration = 650): number {
  // The only JS-thread animation in the app (setState per frame x every stat tile): low tier shows the number directly.
  const skip = reduceMotion || isLowEnd
  const [n, setN] = useState(skip ? target : 0)
  useEffect(() => {
    if (skip) {
      setN(target)
      return
    }
    const a = new Animated.Value(0)
    const id = a.addListener(({ value }) => setN(Math.round(value)))
    Animated.timing(a, {
      toValue: target,
      duration: ms(duration),
      easing: FLUID_EASING,
      useNativeDriver: false,
    }).start()
    return () => a.removeListener(id)
  }, [target, duration, skip])
  return n
}

