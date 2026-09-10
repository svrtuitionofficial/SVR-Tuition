import * as Haptics from 'expo-haptics'

// Replaces src/hooks/use-vibration.ts (navigator.vibrate patterns).
export const haptics = {
  lightClick: () => Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => {}),
  mediumClick: () => Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium).catch(() => {}),
  heavyClick: () => Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Heavy).catch(() => {}),
  successPattern: () => Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {}),
  errorPattern: () => Haptics.notificationAsync(Haptics.NotificationFeedbackType.Error).catch(() => {}),
  selection: () => Haptics.selectionAsync().catch(() => {}),
}
