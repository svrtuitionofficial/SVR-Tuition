import React, { useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import Svg, { Circle, Defs, G, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import {
  BookOpen,
  Check,
  CheckCheck,
  ChevronRight,
  GraduationCap,
  MessageSquare,
  Search,
  Sparkles,
  X,
} from 'lucide-react-native'
import { Avatar, Card, EmptyState, ErrorState, Input, Reveal, Screen, SkeletonList, Tap, Text } from '../../components/ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePresence } from '../../lib/chat-presence'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import type { StudentTabProps } from '../../navigation/types'

type Tutor = {
  id: string
  full_name: string | null
  email: string | null
  role: string
  avatar_url?: string | null
  batchName?: string | null
  subject?: string | null
  isPrimary?: boolean
  lastMessage?: {
    text: string | null
    attachmentName: string | null
    createdAt: string
    isMe: boolean
    isRead: boolean
    /** Tutor used "delete for everyone" (content cleared). */
    deleted?: boolean
  } | null
  unreadCount?: number
}

function formatChatTime(isoString: string): string {
  try {
    const d = new Date(isoString)
    const now = new Date()
    const isToday =
      d.getDate() === now.getDate() &&
      d.getMonth() === now.getMonth() &&
      d.getFullYear() === now.getFullYear()

    if (isToday) {
      return d.toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true })
    }

    const yesterday = new Date(now)
    yesterday.setDate(now.getDate() - 1)
    const isYesterday =
      d.getDate() === yesterday.getDate() &&
      d.getMonth() === yesterday.getMonth() &&
      d.getFullYear() === yesterday.getFullYear()

    if (isYesterday) {
      return 'Yesterday'
    }

    return d.toLocaleDateString('en-IN', { month: 'short', day: 'numeric' })
  } catch {
    return ''
  }
}

/** Sleek 3D Messenger Vector SVG */
function MessengerHeroIllustration() {
  return (
    <Svg width={80} height={68} viewBox="0 0 110 95" fill="none">
      <Defs>
        <LinearGradient id="heroChatGrad1" x1="10" y1="15" x2="70" y2="65" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#818CF8" />
          <Stop offset="100%" stopColor="#4F46E5" />
        </LinearGradient>
        <LinearGradient id="heroChatGrad2" x1="35" y1="40" x2="95" y2="85" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#34D399" />
          <Stop offset="100%" stopColor="#059669" />
        </LinearGradient>
        <LinearGradient id="planeGrad" x1="50" y1="10" x2="85" y2="45" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#FFFFFF" />
          <Stop offset="100%" stopColor="#E0E7FF" />
        </LinearGradient>
      </Defs>

      <Circle cx="60" cy="50" r="38" fill="#6366F1" fillOpacity="0.12" />

      {/* Left/Back Speech Bubble */}
      <G transform="translate(8, 26) rotate(-6)">
        <Rect x="0" y="0" width="52" height="36" rx="14" fill="url(#heroChatGrad2)" opacity="0.9" />
        <Path d="M12 36 L6 43 L18 36 Z" fill="#059669" />
        <Rect x="10" y="11" width="32" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.85" />
        <Rect x="10" y="19" width="22" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.65" />
      </G>

      {/* Right/Front Speech Bubble */}
      <G transform="translate(42, 38)">
        <Rect x="0" y="0" width="58" height="40" rx="15" fill="url(#heroChatGrad1)" />
        <Path d="M42 40 L48 47 L36 40 Z" fill="#4F46E5" />
        <Rect x="12" y="12" width="34" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.95" />
        <Rect x="12" y="20" width="24" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.75" />
        <Circle cx="44" cy="22" r="7" fill="#FFFFFF" />
        <Path d="M41 22 L43 24 L47 20" stroke="#4F46E5" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
      </G>

      {/* Floating Origami Paper Airplane */}
      <G transform="translate(56, 4) rotate(12)">
        <Path d="M30 0 L0 18 L12 20 L30 0 Z" fill="url(#planeGrad)" />
        <Path d="M30 0 L12 20 L16 28 L19 22 Z" fill="#C7D2FE" />
        <Path d="M30 0 L19 22 L30 0 Z" fill="#A5B4FC" />
      </G>

      <Path d="M22 14 L24 8 L26 14 L32 16 L26 18 L24 24 L22 18 L16 16 Z" fill="#F59E0B" />
      <Circle cx="96" cy="28" r="2.5" fill="#38BDF8" />
    </Svg>
  )
}

async function loadStudentTutors(uid: string): Promise<Tutor[]> {
  let rawTutors: Tutor[] = []

  try {
    const res = await api<{ data: Tutor[] }>('/api/student/chat/tutors')
    if (res?.data && res.data.length > 0) {
      rawTutors = res.data
    }
  } catch {
    // API fallback
  }

  if (rawTutors.length === 0) {
    try {
      const { data: enr } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', uid)
        .eq('is_active', true)

      const batchIds = (enr ?? []).map((e) => e.batch_id).filter(Boolean)
      if (batchIds.length > 0) {
        const { data: bt } = await supabase
          .from('batch_tutors')
          .select('tutor_id, is_primary, batch:batches(name, subject)')
          .in('batch_id', batchIds)

        if (bt && bt.length > 0) {
          const tutorIds = [...new Set((bt as any[]).map((r) => r.tutor_id).filter(Boolean))]
          const { data: profiles } = await supabase
            .from('profiles')
            .select('id, full_name, email, role, avatar_url')
            .in('id', tutorIds)

          const profileMap = new Map<string, any>((profiles ?? []).map((p) => [p.id, p]))
          const seen = new Set<string>()

          for (const row of bt as any[]) {
            if (!row.tutor_id || seen.has(row.tutor_id)) continue
            seen.add(row.tutor_id)
            const p = profileMap.get(row.tutor_id)
            const batchName = row.batch?.name || 'Academic'
            rawTutors.push({
              id: row.tutor_id,
              full_name: p?.full_name || (row.is_primary ? `${batchName} Lead Faculty` : `${batchName} Faculty Tutor`),
              email: p?.email || 'Assigned Faculty',
              role: 'tutor',
              avatar_url: p?.avatar_url || null,
              batchName: row.batch?.name || null,
              subject: row.batch?.subject || null,
              isPrimary: !!row.is_primary,
            })
          }
        }
      }
    } catch {
      // ignore
    }
  }

  if (rawTutors.length > 0) {
    try {
      const tutorIds = rawTutors.map((t) => t.id)
      const { data: msgs } = await supabase
        .from('messages')
        .select('id, sender_id, receiver_id, text, attachment_url, attachment_name, is_read, created_at')
        .or(`sender_id.eq.${uid},receiver_id.eq.${uid}`)
        .order('created_at', { ascending: false })
        // ponytail: last-message preview only needs the newest rows; unread badges cap out past 500 messages.
        .limit(500)

      if (msgs && msgs.length > 0) {
        const tutorMsgMap = new Map<string, { lastMessage: any; unreadCount: number }>()

        for (const m of msgs) {
          const otherId = m.sender_id === uid ? m.receiver_id : m.sender_id
          if (!otherId || !tutorIds.includes(otherId)) continue

          let entry = tutorMsgMap.get(otherId)
          if (!entry) {
            entry = {
              lastMessage: {
                text: m.text,
                attachmentName: m.attachment_name,
                createdAt: m.created_at,
                isMe: m.sender_id === uid,
                isRead: m.is_read,
                deleted: !m.text && !m.attachment_url,
              },
              unreadCount: 0,
            }
            tutorMsgMap.set(otherId, entry)
          }

          if (m.sender_id === otherId && m.receiver_id === uid && !m.is_read) {
            entry.unreadCount += 1
          }
        }

        rawTutors = rawTutors.map((t) => {
          const info = tutorMsgMap.get(t.id)
          return {
            ...t,
            lastMessage: info?.lastMessage ?? null,
            unreadCount: info?.unreadCount ?? 0,
          }
        })

        rawTutors.sort((a, b) => {
          if ((b.unreadCount ?? 0) !== (a.unreadCount ?? 0)) {
            return (b.unreadCount ?? 0) - (a.unreadCount ?? 0)
          }
          if (a.lastMessage && b.lastMessage) {
            return new Date(b.lastMessage.createdAt).getTime() - new Date(a.lastMessage.createdAt).getTime()
          }
          if (a.lastMessage) return -1
          if (b.lastMessage) return 1
          return (a.full_name || '').localeCompare(b.full_name || '')
        })
      }
    } catch {
      // ignore
    }
  }

  return rawTutors
}

export default function ChatListScreen({ navigation }: StudentTabProps<'StudentMessages'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(
    () => loadStudentTutors(uid),
    { cacheKey: `student-chat-tutors:${uid}`, deps: [uid] }
  )

  const [q, setQ] = useState('')
  const [selectedFilter, setSelectedFilter] = useState<string>('all')
  // Tutors who hid their online status never broadcast presence, so they simply show no dot.
  const online = usePresence(uid, profile?.show_online_status ?? true)

  const availableSubjects = useMemo(() => {
    const subs = new Set<string>()
    for (const t of data ?? []) {
      if (t.subject) subs.add(t.subject)
    }
    return Array.from(subs)
  }, [data])

  const totalUnread = useMemo(() => {
    return (data ?? []).reduce((acc, t) => acc + (t.unreadCount ?? 0), 0)
  }, [data])

  const tutors = useMemo(() => {
    const s = q.trim().toLowerCase()
    return (data ?? []).filter((t) => {
      if (selectedFilter === 'unread' && (!t.unreadCount || t.unreadCount <= 0)) {
        return false
      }
      if (selectedFilter !== 'all' && selectedFilter !== 'unread') {
        if ((t.subject || '').toLowerCase() !== selectedFilter.toLowerCase()) {
          return false
        }
      }

      if (!s) return true
      return (
        (t.full_name || '').toLowerCase().includes(s) ||
        (t.email || '').toLowerCase().includes(s) ||
        (t.subject || '').toLowerCase().includes(s) ||
        (t.batchName || '').toLowerCase().includes(s) ||
        (t.lastMessage?.text || '').toLowerCase().includes(s)
      )
    })
  }, [data, q, selectedFilter])

  return (
    <Screen refreshing={refreshing} onRefresh={refresh} scrollProps={{ keyboardShouldPersistTaps: 'handled' }}>
      {/* 1. Sleek, Compact Hero Banner */}
      <Reveal>
        <View
          style={[
            styles.heroCard,
            {
              backgroundColor: isDark ? 'rgba(30,27,75,0.4)' : '#f6f7fe',
              borderColor: isDark ? 'rgba(99,102,241,0.22)' : '#e0e7ff',
            },
          ]}
        >
          <View style={[styles.ambientOrb, styles.heroOrbRight, { backgroundColor: '#6366F1' }]} />
          <View style={[styles.ambientOrb, styles.heroOrbLeft, { backgroundColor: '#10B981' }]} />

          <View style={styles.heroRow}>
            {/* Left Content */}
            <View style={styles.heroContentLeft}>
              <View style={styles.heroTitleRow}>
                <View style={[styles.heroIconSquircle, { backgroundColor: '#5B4DF0' }]}>
                  <MessageSquare size={17} color="#ffffff" />
                </View>
                <Text style={[styles.heroTitle, { color: colors.foreground }]}>Faculty Messages</Text>
              </View>

              {/* Status Chips */}
              <View style={styles.heroChipsRow}>
                <View
                  style={[
                    styles.heroChip,
                    {
                      backgroundColor: isDark ? 'rgba(16,185,129,0.14)' : palette.emerald[50],
                      borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                    },
                  ]}
                >
                  <View style={styles.pulseDot} />
                  <Text style={[styles.heroChipText, { color: isDark ? '#34d399' : '#059669' }]}>
                    Realtime Active
                  </Text>
                </View>

                <View
                  style={[
                    styles.heroChip,
                    {
                      backgroundColor: isDark ? 'rgba(99,102,241,0.14)' : palette.indigo[50],
                      borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
                    },
                  ]}
                >
                  <GraduationCap size={11} color={isDark ? '#818cf8' : '#4f46e5'} />
                  <Text style={[styles.heroChipText, { color: isDark ? '#818cf8' : '#4f46e5' }]}>
                    {data?.length ?? 0} Assigned Mentors
                  </Text>
                </View>

                {totalUnread > 0 ? (
                  <View
                    style={[
                      styles.heroChip,
                      {
                        backgroundColor: isDark ? 'rgba(244,63,94,0.14)' : palette.rose[50],
                        borderColor: isDark ? 'rgba(244,63,94,0.3)' : palette.rose[200],
                      },
                    ]}
                  >
                    <Text style={[styles.heroChipText, { color: isDark ? '#fb7185' : '#e11d48' }]}>
                      ● {totalUnread} Unread
                    </Text>
                  </View>
                ) : null}
              </View>
            </View>

            {/* Right Vector Illustration */}
            <View style={styles.heroArtworkWrap}>
              <MessengerHeroIllustration />
            </View>
          </View>
        </View>
      </Reveal>

      {/* 2. Filter Tabs & Search Bar */}
      <Reveal delay={60}>
        <View style={styles.filterSection}>
          <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap' }}>
            <Tap
              onPress={() => setSelectedFilter('all')}
              style={[
                styles.filterPill,
                {
                  backgroundColor: selectedFilter === 'all' ? '#5B4DF0' : colors.card,
                  borderColor: selectedFilter === 'all' ? '#5B4DF0' : colors.cardBorder,
                },
              ]}
            >
              <Text
                style={[
                  styles.filterPillText,
                  { color: selectedFilter === 'all' ? '#ffffff' : colors.foreground },
                ]}
              >
                All Mentors ({data?.length ?? 0})
              </Text>
            </Tap>

            {totalUnread > 0 ? (
              <Tap
                onPress={() => setSelectedFilter('unread')}
                style={[
                  styles.filterPill,
                  {
                    backgroundColor: selectedFilter === 'unread' ? '#5B4DF0' : colors.card,
                    borderColor: selectedFilter === 'unread' ? '#5B4DF0' : colors.cardBorder,
                  },
                ]}
              >
                <Text
                  style={[
                    styles.filterPillText,
                    { color: selectedFilter === 'unread' ? '#ffffff' : colors.foreground },
                  ]}
                >
                  ● Unread ({totalUnread})
                </Text>
              </Tap>
            ) : null}

            {availableSubjects.map((sub) => {
              const isSel = selectedFilter.toLowerCase() === sub.toLowerCase()
              return (
                <Tap
                  key={sub}
                  onPress={() => setSelectedFilter(isSel ? 'all' : sub)}
                  style={[
                    styles.filterPill,
                    {
                      backgroundColor: isSel ? '#5B4DF0' : colors.card,
                      borderColor: isSel ? '#5B4DF0' : colors.cardBorder,
                    },
                  ]}
                >
                  <Text
                    style={[
                      styles.filterPillText,
                      { color: isSel ? '#ffffff' : colors.foreground },
                    ]}
                  >
                    {sub}
                  </Text>
                </Tap>
              )
            })}
          </View>

          {/* Search Box */}
          <Input
            placeholder="Search mentor by name, subject, or message..."
            value={q}
            onChangeText={setQ}
            boxStyle={{ minHeight: 40, height: 40, borderRadius: 12 }}
            left={<Search size={15} color={colors.mutedForeground} />}
            right={
              q ? (
                <Pressable onPress={() => setQ('')} hitSlop={8} style={{ padding: 4 }}>
                  <X size={14} color={colors.mutedForeground} />
                </Pressable>
              ) : undefined
            }
          />
        </View>
      </Reveal>

      {/* 3. Conversations List */}
      <Reveal delay={90}>
        <Card padded={false} style={{ borderRadius: radius.xxl, overflow: 'hidden', marginTop: 4 }}>
          <View style={{ padding: spacing.sm, gap: 5 }}>
            {loading && !data ? (
              <SkeletonList count={3} lines={2} />
            ) : error && !data ? (
              <ErrorState error={error} onRetry={refetch} />
            ) : tutors.length === 0 ? (
              <EmptyState
                title={q || selectedFilter !== 'all' ? 'No mentors found' : 'Select a Faculty Tutor'}
                description={
                  q || selectedFilter !== 'all'
                    ? 'Try clearing the search query or selecting a different filter tab.'
                    : 'Choose an assigned faculty member from the directory to ask doubts, submit homework questions, or view past messages.'
                }
                icon={<MessageSquare size={24} color={colors.mutedForeground} />}
              />
            ) : (
              tutors.map((t, i) => {
                const hasUnread = Boolean(t.unreadCount && t.unreadCount > 0)
                return (
                  <Reveal key={t.id} delay={100 + i * 30}>
                    <Tap
                      onPress={() =>
                        navigation.getParent()?.navigate('StudentChat', {
                          tutorId: t.id,
                          tutorName: t.full_name,
                          tutorEmail: t.email,
                        })
                      }
                      accessibilityRole="button"
                      style={[
                        styles.tutorCard,
                        {
                          backgroundColor: hasUnread
                            ? isDark
                              ? 'rgba(99,102,241,0.08)'
                              : '#f5f7ff'
                            : isDark
                              ? 'rgba(255,255,255,0.02)'
                              : '#ffffff',
                          borderColor: hasUnread
                            ? isDark
                              ? 'rgba(99,102,241,0.3)'
                              : '#c7d2fe'
                            : colors.cardBorder,
                        },
                      ]}
                    >
                      {/* Avatar with Online Pulse Dot */}
                      <View style={styles.avatarWrap}>
                        <Avatar name={t.full_name} email={t.email} uri={t.avatar_url} size={48} />
                        {online.has(t.id) ? (
                          <View
                            style={[
                              styles.onlineDot,
                              {
                                borderColor: hasUnread
                                  ? isDark ? '#1e1b4b' : '#f5f7ff'
                                  : colors.card,
                              },
                            ]}
                          />
                        ) : null}
                      </View>

                      {/* Middle Details Column */}
                      <View style={styles.tutorInfoCol}>
                        {/* Top: Name & Timestamp */}
                        <View style={styles.tutorNameRow}>
                          <Text
                            style={[
                              styles.tutorName,
                              { color: colors.foreground },
                            ]}
                            numberOfLines={1}
                          >
                            {t.full_name || 'Academic Tutor'}
                          </Text>
                          {t.lastMessage ? (
                            <Text
                              style={[
                                styles.msgTime,
                                {
                                  color: hasUnread ? '#5B4DF0' : colors.mutedForeground,
                                  fontWeight: hasUnread ? '700' : '500',
                                },
                              ]}
                            >
                              {formatChatTime(t.lastMessage.createdAt)}
                            </Text>
                          ) : null}
                        </View>

                        {/* Badges: Subject & Role Tags */}
                        <View style={styles.tutorBadgesRow}>
                          <View
                            style={[
                              styles.roleBadge,
                              {
                                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                              },
                            ]}
                          >
                            <Text
                              style={[
                                styles.roleBadgeText,
                                { color: colors.mutedForeground },
                              ]}
                            >
                              {t.isPrimary ? 'Lead Faculty' : 'Faculty Mentor'}
                            </Text>
                          </View>

                          {t.subject || t.batchName ? (
                            <View
                              style={[
                                styles.subjectBadge,
                                {
                                  backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : '#eef2ff',
                                  borderColor: isDark ? 'rgba(99,102,241,0.25)' : '#c7d2fe',
                                },
                              ]}
                            >
                              <Text
                                style={[styles.subjectBadgeText, { color: isDark ? '#a5b4fc' : '#4f46e5' }]}
                                numberOfLines={1}
                              >
                                {t.subject ? `${t.subject}${t.batchName ? ` • ${t.batchName}` : ''}` : t.batchName}
                              </Text>
                            </View>
                          ) : null}
                        </View>

                        {/* Bottom: Last Message snippet + Unread Pill / Arrow */}
                        <View style={styles.lastMsgRow}>
                          <View style={{ flex: 1, flexDirection: 'row', alignItems: 'center', gap: 4, minWidth: 0 }}>
                            {t.lastMessage ? (
                              <>
                                {t.lastMessage.isMe ? (
                                  <CheckCheck
                                    size={13}
                                    color={t.lastMessage.isRead ? '#38bdf8' : colors.mutedForeground}
                                  />
                                ) : null}
                                <Text
                                  style={[
                                    styles.snippetText,
                                    {
                                      color: hasUnread ? colors.foreground : colors.mutedForeground,
                                      fontWeight: hasUnread ? '700' : '400',
                                    },
                                  ]}
                                  numberOfLines={1}
                                >
                                  {t.lastMessage.isMe ? 'You: ' : ''}
                                  {t.lastMessage.text ||
                                    (t.lastMessage.attachmentName
                                      ? `📎 ${t.lastMessage.attachmentName}`
                                      : t.lastMessage.deleted
                                        ? '🚫 Message deleted'
                                        : 'Attachment')}
                                </Text>
                              </>
                            ) : (
                              <View style={[styles.newChatPrompt, { backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : '#eef2ff' }]}>
                                <Text style={[styles.newChatText, { color: '#5B4DF0' }]}>
                                  💬 Tap to ask your doubt
                                </Text>
                              </View>
                            )}
                          </View>

                          {/* Unread Pill or Chevron */}
                          {hasUnread ? (
                            <View style={styles.unreadBadge}>
                              <Text style={styles.unreadBadgeText}>{t.unreadCount}</Text>
                            </View>
                          ) : (
                            <View style={[styles.chevronSquircle, { backgroundColor: isDark ? 'rgba(255,255,255,0.05)' : palette.slate[100] }]}>
                              <ChevronRight size={13} color={colors.mutedForeground} />
                            </View>
                          )}
                        </View>
                      </View>
                    </Tap>
                  </Reveal>
                )
              })
            )}
          </View>
        </Card>
      </Reveal>
    </Screen>
  )
}

const styles = StyleSheet.create({
  // Sleek Hero Card
  heroCard: {
    position: 'relative',
    paddingHorizontal: 14,
    paddingVertical: 12,
    borderRadius: 18,
    borderWidth: 1,
    overflow: 'hidden',
  },
  ambientOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  heroOrbRight: {
    top: -20,
    right: -15,
    width: 120,
    height: 120,
    opacity: 0.14,
  },
  heroOrbLeft: {
    bottom: -25,
    left: -15,
    width: 100,
    height: 100,
    opacity: 0.1,
  },
  heroRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
    position: 'relative',
    zIndex: 1,
  },
  heroContentLeft: {
    flex: 1,
    gap: 8,
    minWidth: 0,
  },
  heroArtworkWrap: {
    width: 80,
    height: 68,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  heroTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  heroIconSquircle: {
    width: 32,
    height: 32,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    shadowColor: '#5B4DF0',
    shadowOpacity: 0.3,
    shadowRadius: 6,
    shadowOffset: { width: 0, height: 2 },
    elevation: 2,
  },
  heroTitle: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.2,
  },
  heroChipsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
    gap: 5,
  },
  heroChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  heroChipText: {
    fontSize: 10,
    fontWeight: '700',
  },
  pulseDot: {
    width: 6,
    height: 6,
    borderRadius: 3,
    backgroundColor: palette.emerald[500],
  },

  // Filter Section
  filterSection: {
    gap: 8,
    marginTop: 10,
  },
  filterPill: {
    paddingHorizontal: 11,
    paddingVertical: 5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  filterPillText: {
    fontSize: 11,
    fontWeight: '700',
  },

  // Tutor Card
  tutorCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 11,
    padding: 11,
    borderRadius: 16,
    borderWidth: 1,
  },
  avatarWrap: {
    position: 'relative',
  },
  onlineDot: {
    position: 'absolute',
    right: 0,
    bottom: 0,
    width: 12,
    height: 12,
    borderRadius: 6,
    borderWidth: 2,
    backgroundColor: palette.emerald[500],
  },
  tutorInfoCol: {
    flex: 1,
    gap: 3,
    minWidth: 0,
  },
  tutorNameRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  tutorName: {
    fontSize: 14.5,
    fontWeight: '800',
    flex: 1,
  },
  msgTime: {
    fontSize: 11,
    fontWeight: '500',
  },
  tutorBadgesRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexWrap: 'wrap',
  },
  roleBadge: {
    paddingHorizontal: 6,
    paddingVertical: 1,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  roleBadgeText: {
    fontSize: 9.5,
    fontWeight: '700',
  },
  subjectBadge: {
    paddingHorizontal: 6,
    paddingVertical: 1,
    borderRadius: radius.sm,
    borderWidth: 1,
    maxWidth: 180,
  },
  subjectBadgeText: {
    fontSize: 9.5,
    fontWeight: '700',
  },
  lastMsgRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 6,
    marginTop: 1,
  },
  snippetText: {
    fontSize: 11.5,
  },
  newChatPrompt: {
    paddingHorizontal: 7,
    paddingVertical: 1.5,
    borderRadius: radius.full,
  },
  newChatText: {
    fontSize: 10,
    fontWeight: '700',
  },
  unreadBadge: {
    minWidth: 18,
    height: 18,
    paddingHorizontal: 5,
    borderRadius: 9,
    backgroundColor: '#5B4DF0',
    alignItems: 'center',
    justifyContent: 'center',
  },
  unreadBadgeText: {
    fontSize: 10,
    fontWeight: '900',
    color: '#ffffff',
  },
  chevronSquircle: {
    width: 24,
    height: 24,
    borderRadius: 7,
    alignItems: 'center',
    justifyContent: 'center',
  },
})
