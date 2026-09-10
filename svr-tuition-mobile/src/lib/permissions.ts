/**
 * Native permission flow shared by camera, photo library and notifications:
 * granted → true · askable → system prompt · blocked ("Don't ask again") → alert with "Open Settings".
 */
import { Alert, Linking } from 'react-native'
import * as ImagePicker from 'expo-image-picker'
import * as Notifications from 'expo-notifications'

export type PermissionKind = 'camera' | 'photos' | 'notifications'

type Status = { granted: boolean; canAskAgain: boolean }

const get: Record<PermissionKind, () => Promise<Status>> = {
  camera: () => ImagePicker.getCameraPermissionsAsync(),
  photos: () => ImagePicker.getMediaLibraryPermissionsAsync(),
  notifications: () => Notifications.getPermissionsAsync(),
}
const ask: Record<PermissionKind, () => Promise<Status>> = {
  camera: () => ImagePicker.requestCameraPermissionsAsync(),
  photos: () => ImagePicker.requestMediaLibraryPermissionsAsync(),
  notifications: () => Notifications.requestPermissionsAsync(),
}
const COPY: Record<PermissionKind, { title: string; body: string }> = {
  camera: { title: 'Camera access needed', body: 'Allow SVR Tuition to use the camera in Settings to scan homework and answer sheets.' },
  photos: { title: 'Photos access needed', body: 'Allow SVR Tuition to access photos in Settings to upload homework and answer sheets.' },
  notifications: { title: 'Notifications are turned off', body: 'Enable notifications for SVR Tuition in Settings to get homework, exam and fee alerts.' },
}

export async function ensurePermission(kind: PermissionKind): Promise<boolean> {
  let p = await get[kind]()
  if (p.granted) return true
  if (p.canAskAgain) p = await ask[kind]()
  if (p.granted) return true
  Alert.alert(COPY[kind].title, COPY[kind].body, [
    { text: 'Not now', style: 'cancel' },
    { text: 'Open Settings', onPress: () => { Linking.openSettings().catch(() => {}) } },
  ])
  return false
}
