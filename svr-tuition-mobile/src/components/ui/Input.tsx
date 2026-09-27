import React, { forwardRef, useState } from 'react'
import { Pressable, StyleSheet, TextInput, View, type StyleProp, type TextInputProps, type ViewStyle } from 'react-native'
import { Eye, EyeOff } from 'lucide-react-native'
import { fontSize, radius, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { Text } from './Text'

export type InputProps = TextInputProps & {
  label?: string
  error?: string
  hint?: string
  left?: React.ReactNode
  right?: React.ReactNode
  containerStyle?: StyleProp<ViewStyle>
  /** Style for the bordered box (e.g. pill radius). */
  boxStyle?: StyleProp<ViewStyle>
  required?: boolean
}

export const Input = forwardRef<TextInput, InputProps>(function Input({ label, error, hint, left, right, containerStyle, boxStyle, required, secureTextEntry, multiline, style, onFocus, onBlur, ...rest }, ref) {
  const { colors } = useTheme()
  const [focused, setFocused] = useState(false)
  const [hidden, setHidden] = useState(!!secureTextEntry)
  const borderColor = error ? colors.destructive : focused ? colors.primary : colors.inputBorder
  return (
    <View style={[{ gap: 6 }, containerStyle]}>
      {label ? (
        <Text variant="label">
          {label}
          {required ? <Text tone="destructive"> *</Text> : null}
        </Text>
      ) : null}
      <View style={[styles.box, { borderColor, backgroundColor: colors.input, minHeight: multiline ? 100 : TOUCH_TARGET, alignItems: multiline ? 'flex-start' : 'center' }, boxStyle]}>
        {left ? <View style={styles.adorn}>{left}</View> : null}
        <TextInput
          ref={ref}
          placeholderTextColor={colors.mutedForeground}
          maxFontSizeMultiplier={1.6}
          onFocus={(e) => { setFocused(true); onFocus?.(e) }}
          onBlur={(e) => { setFocused(false); onBlur?.(e) }}
          secureTextEntry={hidden}
          multiline={multiline}
          textAlignVertical={multiline ? 'top' : 'center'}
          style={[styles.input, { color: colors.foreground, paddingTop: multiline ? spacing.md : 0, paddingBottom: multiline ? spacing.md : 0 }, style]}
          {...rest}
        />
        {secureTextEntry ? (
          <Pressable onPress={() => setHidden((h) => !h)} hitSlop={10} style={styles.adorn} accessibilityLabel={hidden ? 'Show password' : 'Hide password'}>
            {hidden ? <Eye size={20} color={colors.mutedForeground} /> : <EyeOff size={20} color={colors.mutedForeground} />}
          </Pressable>
        ) : right ? <View style={styles.adorn}>{right}</View> : null}
      </View>
      {error ? <Text variant="small" tone="destructive">{error}</Text> : hint ? <Text variant="small" tone="muted">{hint}</Text> : null}
    </View>
  )
})

const styles = StyleSheet.create({
  box: { flexDirection: 'row', borderWidth: 1, borderRadius: radius.lg, paddingHorizontal: spacing.md },
  input: { flex: 1, fontSize: fontSize.md, paddingVertical: 0, minHeight: TOUCH_TARGET - 2 },
  adorn: { paddingHorizontal: 4, justifyContent: 'center', minHeight: TOUCH_TARGET - 2 },
})
