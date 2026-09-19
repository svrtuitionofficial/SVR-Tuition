/**
 * Native push (replaces Web Push / service worker in src/lib/push-notifications.ts).
 * Registers an Expo push token with the existing `/api/push/subscribe` route:
 *   endpoint = https://exp.host/--/api/v2/push/send#<token>, keys.p256dh = <token>
 * The backend (src/lib/send-push.ts) delivers those rows through the Expo Push API.
 */
import * as Notifications from 'expo-notifications'
import * as Device from 'expo-device'
import Constants from 'expo-constants'
import { Platform } from 'react-native'
import { api } from './api'
import { storage, KEYS } from './storage'

export const EXPO_PUSH_ENDPOINT = 'https://exp.host/--/api/v2/push/send'

Notifications.setNotificationHandler({
  handleNotification: async () => ({ shouldShowAlert: true, shouldPlaySound: true, shouldSetBadge: true, shouldShowBanner: true, shouldShowList: true }),
})

export type PushStatus = 'granted' | 'denied' | 'undetermined' | 'unsupported'

export async function getPermissionStatus(): Promise<PushStatus> {
  if (!Device.isDevice) return 'unsupported'
  const { status } = await Notifications.getPermissionsAsync()
  return status === 'granted' ? 'granted' : status === 'denied' ? 'denied' : 'undetermined'
}

async function ensureAndroidChannel() {
  if (Platform.OS !== 'android') return
  await Notifications.setNotificationChannelAsync('default', {
    name: 'SVR Tuition',
    importance: Notifications.AndroidImportance.HIGH,
    vibrationPattern: [0, 250, 250, 250],
    lightColor: '#4f46e5',
  })
}

/** Ask permission + fetch the Expo push token. Returns null when unavailable. */
export async function subscribeToPush(): Promise<string | null> {
  if (!Device.isDevice) return null
  if (Constants.appOwnership === 'expo' && Platform.OS === 'android') return null
  await ensureAndroidChannel()
  let { status } = await Notifications.getPermissionsAsync()
  if (status !== 'granted') {
    status = (await Notifications.requestPermissionsAsync()).status
  }
  if (status !== 'granted') return null
  const projectId = (Constants.expoConfig?.extra as any)?.eas?.projectId || (Constants as any).easConfig?.projectId
  if (!projectId) {
    // Expo push tokens need an EAS project id (run `eas init`). Fail soft: app works without push.
    console.warn('Push disabled: no EAS projectId configured in app.json extra.eas.projectId')
    return null
  }
  try {
    return (await Notifications.getExpoPushTokenAsync({ projectId })).data
  } catch (e) {
    // Android: missing google-services.json / FCM credentials ("Default FirebaseApp is not initialized").
    console.warn('Push disabled: could not obtain Expo push token', e instanceof Error ? e.message : e)
    return null
  }
}

export async function saveSubscriptionToServer(token: string): Promise<boolean> {
  try {
    await api('/api/push/subscribe', {
      body: { subscription: { endpoint: `${EXPO_PUSH_ENDPOINT}#${token}`, keys: { p256dh: token, auth: 'expo' }, expirationTime: null }, enabled: true },
    })
    await storage.setJSON(KEYS.pushToken, token)
    return true
  } catch {
    return false
  }
}

export async function disablePushOnServer(): Promise<boolean> {
  try {
    const token = await storage.getJSON<string | null>(KEYS.pushToken, null)
    await api('/api/push/subscribe', { body: { enabled: false, subscription: token ? { endpoint: `${EXPO_PUSH_ENDPOINT}#${token}` } : undefined } })
    await storage.remove(KEYS.pushToken)
    return true
  } catch {
    return false
  }
}

export async function getServerPushStatus(): Promise<boolean | null> {
  try {
    const r = await api<{ enabled: boolean }>('/api/push/subscribe')
    return Boolean(r.enabled)
  } catch {
    return null
  }
}

/** Silent sync used after login when permission is already granted. */
export async function syncPushRegistration(): Promise<boolean> {
  const status = await getPermissionStatus()
  if (status !== 'granted') return false
  const token = await subscribeToPush()
  return token ? saveSubscriptionToServer(token) : false
}
