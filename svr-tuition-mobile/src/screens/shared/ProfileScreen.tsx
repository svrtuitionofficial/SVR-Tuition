import React, { useEffect, useState } from 'react'
import { Pressable, StyleSheet, Switch, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Camera, CheckCheck, Fingerprint, LogOut, Trash2, User, Wifi } from 'lucide-react-native'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { pickImage, uploadFile } from '../../lib/upload'
import { authenticateBiometric, getBiometricInfo, isBiometricLockEnabled, markBiometricPromptShown, setBiometricLockEnabled, type BiometricInfo } from '../../lib/biometrics'
import AsyncStorage from '@react-native-async-storage/async-storage'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Avatar, Button, Card, Input, Screen, Segmented, Text, useToast } from '../../components/ui'
import { DeleteAccountDialog } from '../../components/auth/DeleteAccountDialog'
import { resolveAvatarGender, type CharacterGender } from '../../lib/avatar-gender'

/** Ported from UserProfileDialog: photo upload, name, phone, theme. */
export default function ProfileScreen() {
  const navigation = useNavigation<any>()
  const { profile, refreshProfile, signOut, role } = useAuth()
  const { colors, preference, setPreference } = useTheme()
  const toast = useToast()
  const [fullName, setFullName] = useState(profile?.full_name ?? '')
  const [phone, setPhone] = useState(profile?.phone ?? '')
  const [avatarUrl, setAvatarUrl] = useState<string | null>(profile?.avatar_url ?? null)
  const [gender, setGender] = useState<CharacterGender>(() => resolveAvatarGender(profile?.full_name, profile?.email))
  const [uploading, setUploading] = useState(false)
  const [saving, setSaving] = useState(false)
  const [showDelete, setShowDelete] = useState(false)
  const [bio, setBio] = useState<BiometricInfo>({ available: false, label: 'Biometrics' })
  const [bioEnabled, setBioEnabled] = useState(false)
  const [bioBusy, setBioBusy] = useState(false)
  // Tutor chat privacy (WhatsApp-style): optimistic toggle, revert on failure.
  const [privacy, setPrivacy] = useState({ show_read_receipts: profile?.show_read_receipts ?? true, show_online_status: profile?.show_online_status ?? true })
  const [privacyBusy, setPrivacyBusy] = useState(false)
  const savePrivacy = async (key: 'show_read_receipts' | 'show_online_status', value: boolean) => {
    const prev = privacy
    setPrivacy({ ...prev, [key]: value })
    setPrivacyBusy(true)
    const patch: { show_read_receipts?: boolean; show_online_status?: boolean; updated_at: string } = { updated_at: new Date().toISOString() }
    patch[key] = value
    const { error } = await supabase.from('profiles').update(patch).eq('id', profile!.id)
    setPrivacyBusy(false)
    if (error) { setPrivacy(prev); toast.error('Could not save privacy setting', error.message); return }
    refreshProfile().catch(() => {})
  }

  useEffect(() => {
    if (profile?.id) {
      AsyncStorage.getItem(`user_gender_${profile.id}`).then((stored) => {
        if (stored === 'male' || stored === 'female') {
          setGender(stored)
        }
      })
    }
  }, [profile?.id])

  useEffect(() => {
    Promise.all([getBiometricInfo(), isBiometricLockEnabled()]).then(([i, on]) => { setBio(i); setBioEnabled(on) })
  }, [])

  const toggleBiometric = async (next: boolean) => {
    if (bioBusy) return
    setBioBusy(true)
    try {
      if (next) {
        const r = await authenticateBiometric(`Enable ${bio.label} unlock`)
        if (!r.success) { if (r.error && !['user_cancel', 'system_cancel', 'app_cancel'].includes(r.error)) toast.error(`Could not verify ${bio.label}`); return }
      }
      await setBiometricLockEnabled(next)
      await markBiometricPromptShown()
      setBioEnabled(next)
      toast.success(next ? `${bio.label} unlock enabled` : `${bio.label} unlock disabled`)
    } finally {
      setBioBusy(false)
    }
  }

  const upload = async () => {
    const file = await pickImage('library')
    if (!file) return
    const ext = file.name.split('.').pop()?.toLowerCase()
    if (!file.mimeType?.startsWith('image/') || !['jpg', 'jpeg', 'png', 'webp'].includes(ext || '')) {
      toast.error('Please select an image file (JPG, PNG, or WebP)')
      return
    }
    if ((file.size ?? 0) > 5 * 1024 * 1024) {
      toast.error('Image size must be less than 5MB')
      return
    }
    setUploading(true)
    try {
      const userFolder = profile?.id ? `user_${profile.id}` : 'avatar'
      const result = await uploadFile(file, 'avatar', userFolder, { silent: true })
      setAvatarUrl(result.url)

      // Auto-save the avatar URL to the profile immediately
      if (profile?.id) {
        const { error } = await (supabase as any)
          .from('profiles')
          .update({ avatar_url: result.url, updated_at: new Date().toISOString() })
          .eq('id', profile.id)
        if (error) throw error
        await refreshProfile()
        toast.success('Profile photo updated successfully!')
      } else {
        toast.success('Photo uploaded! Tap "Save Changes" to apply.')
      }
    } catch (e: any) {
      toast.error(e?.message || 'Failed to upload photo')
    } finally {
      setUploading(false)
    }
  }

  const save = async () => {
    if (!profile) return
    if (!fullName.trim()) { toast.error('Full name is required'); return }
    setSaving(true)
    try {
      const { error } = await (supabase as any).from('profiles').update({ full_name: fullName.trim(), phone: phone.trim() || null, avatar_url: avatarUrl, updated_at: new Date().toISOString() }).eq('id', profile.id)
      if (error) throw error
      await refreshProfile()
      toast.success('Profile updated successfully!')
      navigation.goBack()
    } catch (e: any) {
      toast.error(e?.message || 'Failed to update profile')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Screen>
      <Card>
        <View style={styles.head}>
          <View style={[styles.chip, { backgroundColor: palette.indigo[600] }]}><User size={20} color="#fff" /></View>
          <View style={{ flex: 1 }}>
            <Text variant="heading">Profile & Avatar</Text>
            <Text variant="caption" tone="muted">Upload your photo or use your default profile avatar</Text>
          </View>
        </View>
        <View style={styles.avatarWrap}>
          <View>
            <Avatar name={fullName || profile?.email} email={profile?.email} uri={avatarUrl} gender={gender} size={96} />
            <Pressable accessibilityRole="button" accessibilityLabel="Change photo" onPress={upload} disabled={uploading} style={[styles.camera, { backgroundColor: colors.primary, borderColor: colors.card }]}>
              <Camera size={16} color="#fff" />
            </Pressable>
          </View>
          <Text variant="label" style={{ marginTop: spacing.md }}>
            {avatarUrl ? 'Custom Profile Photo Active' : `Default Photo Active (${gender === 'female' ? 'Girl' : 'Boy'})`}
          </Text>
          <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>
            {avatarUrl
              ? 'Your uploaded photo is visible across your classes and chat'
              : `Default profile image based on gender. Upload a photo to customize anytime.`}
          </Text>
          <View style={{ flexDirection: 'row', gap: spacing.sm, marginTop: spacing.md }}>
            <Button title={uploading ? 'Uploading…' : avatarUrl ? 'Change Photo' : 'Upload Photo'} size="sm" variant="outline" loading={uploading} onPress={upload} />
            {avatarUrl ? (
              <Button
                title="Remove Photo (Use Default)"
                size="sm"
                variant="ghost"
                onPress={async () => {
                  setAvatarUrl(null)
                  if (profile?.id) {
                    try {
                      await (supabase as any)
                        .from('profiles')
                        .update({ avatar_url: null, updated_at: new Date().toISOString() })
                        .eq('id', profile.id)
                      await refreshProfile()
                    } catch {}
                  }
                  toast.info('Reverted to default profile avatar')
                }}
              />
            ) : null}
          </View>

          <View style={{ gap: 6, marginTop: spacing.lg, width: '100%' }}>
            <Text variant="label" tone="muted">Default Avatar Gender</Text>
            <Segmented
              value={gender}
              options={[
                { value: 'male', label: 'Boy Avatar' },
                { value: 'female', label: 'Girl Avatar' },
              ]}
              onChange={async (v) => {
                const nextG = v as CharacterGender
                setGender(nextG)
                if (profile?.id) {
                  await AsyncStorage.setItem(`user_gender_${profile.id}`, nextG)
                  supabase.auth.updateUser({ data: { gender: nextG } }).catch(() => {})
                }
                toast.info(`Default profile set to ${nextG === 'female' ? 'Girl' : 'Boy'}`)
              }}
            />
          </View>
        </View>
      </Card>
      <Card style={{ gap: spacing.md }}>
        <Input label="Full Name" placeholder="Your full name" value={fullName} onChangeText={setFullName} autoCapitalize="words" />
        <Input label="Phone Number (Optional)" placeholder="e.g. +91 9876543210" value={phone} onChangeText={setPhone} keyboardType="phone-pad" />
        <View style={{ gap: 6 }}>
          <Text variant="label">Theme Appearance</Text>
          <Segmented value={preference} options={[{ value: 'light', label: 'Light' }, { value: 'dark', label: 'Dark' }, { value: 'system', label: 'System' }]} onChange={(v) => setPreference(v)} />
        </View>
        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <Button title="Cancel" variant="outline" onPress={() => navigation.goBack()} style={{ flex: 1 }} />
          <Button title={saving ? 'Saving...' : 'Save Changes'} loading={saving} disabled={uploading} onPress={save} style={{ flex: 1 }} />
        </View>
      </Card>
      <Card style={{ gap: spacing.sm }}>
        <Text variant="subheading">Security</Text>
        <View style={styles.switchRow}>
          <View style={[styles.chip, { backgroundColor: colors.muted }]}><Fingerprint size={20} color={colors.primary} /></View>
          <View style={{ flex: 1 }}>
            <Text variant="label">Unlock with {bio.label}</Text>
            <Text variant="small" tone="muted">{bio.available ? 'Ask for biometrics when the app reopens after a while. Your sign-in stays on this device.' : 'No biometrics enrolled on this device.'}</Text>
          </View>
          <Switch value={bioEnabled} onValueChange={toggleBiometric} disabled={!bio.available || bioBusy} trackColor={{ true: colors.primary }} accessibilityLabel={`Unlock with ${bio.label}`} />
        </View>
      </Card>
      {role === 'tutor' ? (
        <Card style={{ gap: spacing.sm }}>
          <Text variant="subheading">Privacy</Text>
          <View style={styles.switchRow}>
            <View style={[styles.chip, { backgroundColor: colors.muted }]}><CheckCheck size={20} color={colors.primary} /></View>
            <View style={{ flex: 1 }}>
              <Text variant="label">Read receipts</Text>
              <Text variant="small" tone="muted">Students see blue ticks when you read their messages. If you turn this off, you won't see theirs either.</Text>
            </View>
            <Switch value={privacy.show_read_receipts} onValueChange={(v) => savePrivacy('show_read_receipts', v)} disabled={privacyBusy} trackColor={{ true: colors.primary }} accessibilityLabel="Read receipts" />
          </View>
          <View style={styles.switchRow}>
            <View style={[styles.chip, { backgroundColor: colors.muted }]}><Wifi size={20} color={colors.primary} /></View>
            <View style={{ flex: 1 }}>
              <Text variant="label">Online status</Text>
              <Text variant="small" tone="muted">Show students when you are online. If you turn this off, you won't see who is online either.</Text>
            </View>
            <Switch value={privacy.show_online_status} onValueChange={(v) => savePrivacy('show_online_status', v)} disabled={privacyBusy} trackColor={{ true: colors.primary }} accessibilityLabel="Online status" />
          </View>
        </Card>
      ) : null}
      <Card style={{ gap: spacing.sm }}>
        <Text variant="subheading">Account</Text>
        <Text variant="caption" tone="muted">{profile?.email} · {role}</Text>
        <Button title="Sign Out" variant="secondary" onPress={signOut} icon={<LogOut size={16} color={colors.secondaryForeground} />} />
        {role !== 'admin' ? <Button title="Delete account" variant="ghost" onPress={() => setShowDelete(true)} icon={<Trash2 size={16} color={colors.destructive} />} style={{ alignSelf: 'flex-start' }} /> : null}
      </Card>
      <DeleteAccountDialog visible={showDelete} onClose={() => setShowDelete(false)} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  chip: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  avatarWrap: { alignItems: 'center', marginTop: spacing.lg },
  switchRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  camera: { position: 'absolute', right: -4, bottom: -4, width: 32, height: 32, borderRadius: 16, alignItems: 'center', justifyContent: 'center', borderWidth: 2 },
})
