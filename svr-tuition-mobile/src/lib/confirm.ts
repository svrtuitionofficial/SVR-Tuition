import { Alert } from 'react-native'

/** `window.confirm` replacement. */
export function confirm(message: string, opts: { title?: string; confirmLabel?: string; cancelLabel?: string; destructive?: boolean } = {}): Promise<boolean> {
  return new Promise((resolve) => {
    Alert.alert(opts.title ?? 'Please confirm', message, [
      { text: opts.cancelLabel ?? 'Cancel', style: 'cancel', onPress: () => resolve(false) },
      { text: opts.confirmLabel ?? 'OK', style: opts.destructive ? 'destructive' : 'default', onPress: () => resolve(true) },
    ], { cancelable: true, onDismiss: () => resolve(false) })
  })
}
