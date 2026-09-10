import { useEffect, useState } from 'react'
import NetInfo from '@react-native-community/netinfo'

/** window.online/offline replacement. */
export function useOnline(): boolean {
  const [online, setOnline] = useState(true)
  useEffect(() => {
    const unsub = NetInfo.addEventListener((state) => {
      setOnline(Boolean(state.isConnected && state.isInternetReachable !== false))
    })
    return unsub
  }, [])
  return online
}

export async function isOnlineNow(): Promise<boolean> {
  const s = await NetInfo.fetch()
  return Boolean(s.isConnected && s.isInternetReachable !== false)
}
