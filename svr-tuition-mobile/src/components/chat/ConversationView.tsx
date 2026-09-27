import { listPerf } from '../../lib/device-tier'
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  ActivityIndicator,
  FlatList,
  KeyboardAvoidingView,
  Platform,
  Pressable,
  StyleSheet,
  TextInput,
  View,
} from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { Image } from 'expo-image'
import Svg, { Circle, Defs, G, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import {
  AlertCircle,
  ArrowLeft,
  Ban,
  Check,
  CheckCheck,
  ChevronRight,
  Clock,
  Download,
  Eye,
  FileText,
  GraduationCap,
  Info,
  Mail,
  MessageSquare,
  Paperclip,
  RefreshCw,
  Send,
  ShieldCheck,
  Sparkles,
  Trash2,
} from 'lucide-react-native'
import { Avatar, Button, Sheet, Tap, Text } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { downloadAndShare, openFile } from '../../lib/files'
import { absoluteApiUrl, isApiOrigin } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { getAccessToken } from '../../lib/supabase'
import { ENV } from '../../lib/env'

export type ChatMessage = {
  id: string
  sender_id: string
  receiver_id: string
  text: string | null
  attachment_url: string | null
  attachment_name: string | null
  is_read: boolean
  /** Set by the receiver's device once it has fetched the message (double grey tick). */
  delivered_at?: string | null
  /** Soft "delete for everyone": content is cleared and both sides show a placeholder. */
  deleted_at?: string | null
  created_at: string
  is_pending?: boolean
  is_failed?: boolean
}

/** Merge a realtime UPDATE row (ticks, delete-for-everyone) into a local message. */
export function applyMessageUpdate(x: ChatMessage, m: Partial<ChatMessage>): ChatMessage {
  const next = { ...x, is_read: m.is_read ?? x.is_read, delivered_at: m.delivered_at ?? x.delivered_at ?? null }
  return m.deleted_at ? { ...next, deleted_at: m.deleted_at, text: null, attachment_url: null, attachment_name: null } : next
}

export type ConversationPeer = {
  id: string
  name: string
  email?: string | null
  roleLabel: string
  profileChip?: string
  statusLine?: string
}

type Props = {
  myId: string
  peer: ConversationPeer
  messages: ChatMessage[]
  loading: boolean
  quickPrompts: string[]
  accent: string
  emptyCopy: { title: string; subtitle: string }
  onSendText: (text: string) => Promise<void> | void
  onPickAttachment: () => Promise<void> | void
  onRetry: (msg: ChatMessage) => void
  onDiscard: (msg: ChatMessage) => void
  onRefresh: () => void
  sending?: boolean
  onBack?: () => void
  /** true/false = live presence; null/undefined = hidden by privacy settings (neutral status line). */
  peerOnline?: boolean | null
  /** Both sides allow read receipts → blue double tick on read. Default true. */
  readReceipts?: boolean
  /** When set (tutor chat), long-pressing any sent message offers "Delete for everyone". */
  onDeleteForEveryone?: (msg: ChatMessage) => void
}

const DEFAULT_QUICK_DOUBTS = [
  "⏰ What is today's tuition timing?",
  "📅 Is there tuition class today?",
  "📚 I have a doubt in today's homework",
  "❓ Could you clarify question #4?",
  "⏰ When is our next test session?",
  "✅ Thank you for your help!",
]

export function isImageAttachment(name: string | null, url: string | null): boolean {
  const target = (name || url || '').split('?')[0].toLowerCase()
  return /\.(png|jpe?g|webp|gif|svg)$/i.test(target)
}

const dayLabel = (iso: string) => {
  const d = new Date(iso)
  const now = new Date()
  const same = (a: Date, b: Date) => a.toDateString() === b.toDateString()
  const y = new Date(now)
  y.setDate(y.getDate() - 1)
  if (same(d, now)) return 'Today'
  if (same(d, y)) return 'Yesterday'
  return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' })
}

type Row = { type: 'day'; id: string; label: string } | { type: 'msg'; id: string; msg: ChatMessage }

/** 3D Vector Art for Empty Chat State */
function EmptyChat3DVector() {
  return (
    <Svg width={110} height={85} viewBox="0 0 130 100" fill="none">
      <Defs>
        <LinearGradient id="emptyGrad1" x1="10" y1="10" x2="80" y2="70" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#818CF8" />
          <Stop offset="100%" stopColor="#4F46E5" />
        </LinearGradient>
        <LinearGradient id="emptyGrad2" x1="45" y1="35" x2="110" y2="90" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#38BDF8" />
          <Stop offset="100%" stopColor="#0284C7" />
        </LinearGradient>
      </Defs>

      <Circle cx="65" cy="50" r="42" fill="#6366F1" fillOpacity="0.1" />

      <G transform="translate(15, 20) rotate(-6)">
        <Rect x="0" y="0" width="62" height="42" rx="16" fill="url(#emptyGrad1)" />
        <Path d="M14 42 L8 50 L22 42 Z" fill="#4F46E5" />
        <Rect x="12" y="13" width="38" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.9" />
        <Rect x="12" y="22" width="26" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.7" />
      </G>

      <G transform="translate(52, 36) rotate(4)">
        <Rect x="0" y="0" width="64" height="44" rx="16" fill="url(#emptyGrad2)" />
        <Path d="M48 44 L54 52 L40 44 Z" fill="#0284C7" />
        <Rect x="14" y="14" width="36" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.9" />
        <Rect x="14" y="23" width="24" height="4" rx="2" fill="#FFFFFF" fillOpacity="0.7" />
        <Circle cx="48" cy="24" r="8" fill="#FFFFFF" />
        <Path d="M48 19 L49.5 22.5 L53 24 L49.5 25.5 L48 29 L46.5 25.5 L43 24 L46.5 22.5 Z" fill="#0284C7" />
      </G>

      <Path d="M25 10 L27 4 L29 10 L35 12 L29 14 L27 20 L25 14 L19 12 Z" fill="#F59E0B" />
      <Circle cx="108" cy="22" r="3" fill="#10B981" />
    </Svg>
  )
}

/** Master-grade, clean chat conversation UI matching SVR PWA aesthetic fidelity. */
export function ConversationView({
  myId,
  peer,
  messages,
  loading,
  quickPrompts,
  accent,
  emptyCopy,
  onSendText,
  onPickAttachment,
  onRetry,
  onDiscard,
  onRefresh,
  sending,
  onBack,
  peerOnline = null,
  readReceipts = true,
  onDeleteForEveryone,
}: Props) {
  const { colors, isDark } = useTheme()
  const insets = useSafeAreaInsets()
  const listRef = useRef<FlatList<Row>>(null)
  const [text, setText] = useState('')
  const [lightbox, setLightbox] = useState<ChatMessage | null>(null)
  const [profileOpen, setProfileOpen] = useState(false)

  const activePrompts = quickPrompts && quickPrompts.length > 0 ? quickPrompts : DEFAULT_QUICK_DOUBTS

  // Bearer token for protected Drive attachments
  const [authHeaders, setAuthHeaders] = useState<Record<string, string> | undefined>()
  useEffect(() => {
    let alive = true
    getAccessToken().then((t) => {
      if (alive && t) setAuthHeaders({ Authorization: `Bearer ${t}` })
    })
    return () => {
      alive = false
    }
    // Token once per thread: re-running per message gave every image a new source object and re-downloaded the whole thread.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const imageSource = (url: string) => {
    const uri = absoluteApiUrl(url)
    return isApiOrigin(uri) ? { uri, headers: authHeaders } : { uri }
  }

  const rows = useMemo<Row[]>(() => {
    const out: Row[] = []
    let lastDay = ''
    for (const m of messages) {
      const day = new Date(m.created_at).toDateString()
      if (day !== lastDay) {
        out.push({ type: 'day', id: `day-${day}`, label: dayLabel(m.created_at) })
        lastDay = day
      }
      out.push({ type: 'msg', id: m.id, msg: m })
    }
    // Newest first for the inverted list: it opens at the bottom without laying out the whole history first.
    return out.reverse()
  }, [messages])

  useEffect(() => {
    if (rows.length) {
      listRef.current?.scrollToOffset({ offset: 0, animated: true })
    }
  }, [rows.length])

  const send = useCallback(
    async (value: string) => {
      const t = value.trim()
      if (!t) return
      setText('')
      await onSendText(t)
    },
    [onSendText]
  )

  const renderRow = ({ item }: { item: Row }) => {
    if (item.type === 'day') {
      return (
        <View style={styles.dayWrap}>
          <View
            style={[
              styles.dayChip,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
          >
            <Text
              style={[
                styles.dayChipText,
                { color: colors.mutedForeground },
              ]}
            >
              {item.label}
            </Text>
          </View>
        </View>
      )
    }

    const m = item.msg
    const mine = m.sender_id === myId
    const isImage = Boolean(m.attachment_url && isImageAttachment(m.attachment_name, m.attachment_url))
    // WhatsApp ticks: clock = sending · single = sent · double grey = delivered · double blue = read (if allowed)
    const delivered = Boolean(m.delivered_at) || m.is_read
    const StatusIcon = m.is_pending ? Clock : m.is_failed ? AlertCircle : delivered ? CheckCheck : Check
    const deleted = Boolean(m.deleted_at)
    const canDelete = Boolean(onDeleteForEveryone) && !deleted && !m.is_pending && !m.is_failed
    const askDelete = async () => {
      const ok = await confirm(mine ? `This message will be removed for you and ${peer.name}.` : `This message from ${peer.name} will be removed for both of you.`, { title: 'Delete for everyone?', confirmLabel: 'Delete', destructive: true })
      if (ok) onDeleteForEveryone?.(m)
    }

    return (
      <View
        style={[
          styles.msgRow,
          {
            justifyContent: mine ? 'flex-end' : 'flex-start',
            marginVertical: 3.5,
          },
        ]}
      >
        {/* Peer Avatar on Incoming Messages */}
        {!mine ? (
          <Pressable
            onPress={() => setProfileOpen(true)}
            style={styles.msgAvatarBtn}
            accessibilityRole="button"
          >
            <Avatar name={peer.name} email={peer.email} size={30} />
          </Pressable>
        ) : null}

        <Pressable
          onLongPress={canDelete ? askDelete : undefined}
          delayLongPress={350}
          accessibilityHint={canDelete ? 'Long press to delete for everyone' : undefined}
          style={[
            styles.bubble,
            mine
              ? {
                  backgroundColor: '#5B4DF0',
                  borderTopRightRadius: 18,
                  borderTopLeftRadius: 18,
                  borderBottomLeftRadius: 18,
                  borderBottomRightRadius: 4,
                  shadowColor: '#5B4DF0',
                  shadowOpacity: 0.25,
                  shadowRadius: 6,
                  shadowOffset: { width: 0, height: 2 },
                  elevation: 2,
                }
              : {
                  backgroundColor: colors.card,
                  borderColor: colors.cardBorder,
                  borderWidth: 1,
                  borderTopRightRadius: 18,
                  borderTopLeftRadius: 18,
                  borderBottomRightRadius: 18,
                  borderBottomLeftRadius: 4,
                  shadowColor: '#0f172a',
                  shadowOpacity: 0.04,
                  shadowRadius: 4,
                  shadowOffset: { width: 0, height: 1 },
                  elevation: 1,
                },
            m.is_pending ? { opacity: 0.78 } : null,
          ]}
        >
          {/* Peer Sender Label on Incoming Messages */}
          {!mine ? (
            <Text style={[styles.senderLabel, { color: '#5B4DF0' }]}>
              {peer.name} • {peer.roleLabel}
            </Text>
          ) : null}

          {deleted ? (
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 5, paddingVertical: 1 }}>
              <Ban size={13} color={mine ? 'rgba(255,255,255,0.75)' : colors.mutedForeground} />
              <Text style={[styles.bubbleText, { color: mine ? 'rgba(255,255,255,0.75)' : colors.mutedForeground, fontStyle: 'italic', fontSize: 13 }]}>
                {mine ? 'You deleted this message' : 'This message was deleted'}
              </Text>
            </View>
          ) : (<>
          {/* Attachment Preview */}
          {m.attachment_url ? (
            isImage ? (
              <Pressable
                onPress={() => setLightbox(m)}
                accessibilityRole="imagebutton"
                accessibilityLabel={m.attachment_name || 'Image attachment'}
                style={styles.imagePreviewWrap}
              >
                <Image
                  source={imageSource(m.attachment_url)}
                  style={styles.thumb}
                  contentFit="cover"
                  transition={200}
                />
                <View style={styles.imageOverlayBadge}>
                  <Eye size={11} color="#ffffff" />
                  <Text style={styles.imageOverlayText}>View Photo</Text>
                </View>
              </Pressable>
            ) : (
              <Pressable
                onPress={() => openFile(m.attachment_url!).catch(() => {})}
                style={[
                  styles.fileCard,
                  {
                    backgroundColor: mine ? 'rgba(255,255,255,0.16)' : isDark ? 'rgba(255,255,255,0.05)' : palette.slate[50],
                    borderColor: mine ? 'rgba(255,255,255,0.25)' : colors.cardBorder,
                  },
                ]}
                accessibilityRole="button"
              >
                <View
                  style={[
                    styles.fileIconSquircle,
                    {
                      backgroundColor: mine ? 'rgba(255,255,255,0.2)' : isDark ? 'rgba(99,102,241,0.2)' : '#eef2ff',
                    },
                  ]}
                >
                  <FileText size={16} color={mine ? '#ffffff' : '#5B4DF0'} />
                </View>

                <View style={{ flex: 1, minWidth: 0, gap: 1 }}>
                  <Text
                    style={[
                      styles.fileNameText,
                      { color: mine ? '#ffffff' : colors.foreground },
                    ]}
                    numberOfLines={2}
                  >
                    {m.attachment_name || 'Attached Document'}
                  </Text>
                  <Text
                    style={[
                      styles.fileSubText,
                      { color: mine ? 'rgba(255,255,255,0.75)' : colors.mutedForeground },
                    ]}
                  >
                    Tap to open file
                  </Text>
                </View>

                <Pressable
                  hitSlop={8}
                  onPress={() =>
                    downloadAndShare(m.attachment_url!, m.attachment_name || 'attachment', {
                      resolveRedirect: false,
                    }).catch(() => {})
                  }
                  style={[
                    styles.fileDownloadBtn,
                    {
                      backgroundColor: mine ? 'rgba(255,255,255,0.2)' : isDark ? 'rgba(255,255,255,0.08)' : palette.slate[100],
                    },
                  ]}
                  accessibilityLabel="Download file"
                >
                  <Download size={13} color={mine ? '#ffffff' : colors.foreground} />
                </Pressable>
              </Pressable>
            )
          ) : null}

          {/* Text Message */}
          {m.text?.trim() ? (
            <Text
              style={[
                styles.bubbleText,
                {
                  color: mine ? '#ffffff' : colors.foreground,
                },
              ]}
            >
              {m.text}
            </Text>
          ) : !m.attachment_url ? (
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 5, paddingVertical: 1 }}>
              <Info size={12} color={mine ? 'rgba(255,255,255,0.7)' : colors.mutedForeground} />
              <Text
                style={[
                  styles.bubbleText,
                  {
                    color: mine ? 'rgba(255,255,255,0.7)' : colors.mutedForeground,
                    fontStyle: 'italic',
                    fontSize: 12,
                  },
                ]}
              >
                (Empty message)
              </Text>
            </View>
          ) : null}
          </>)}

          {/* Metadata Row: Time + Read Receipts */}
          <View style={styles.metaRow}>
            <Text
              style={[
                styles.metaTime,
                {
                  color: mine ? 'rgba(255,255,255,0.75)' : colors.mutedForeground,
                },
              ]}
            >
              {new Date(m.created_at).toLocaleTimeString('en-IN', {
                hour: '2-digit',
                minute: '2-digit',
                hour12: true,
              })}
            </Text>

            {mine && !deleted && (
              <StatusIcon
                size={13}
                color={
                  m.is_failed
                    ? '#fecdd3'
                    : m.is_read && readReceipts
                      ? '#38bdf8'
                      : 'rgba(255,255,255,0.75)'
                }
              />
            )}
          </View>

          {/* Failed Message Actions */}
          {m.is_failed && mine && (
            <View style={styles.failRow}>
              <Pressable
                onPress={() => onRetry(m)}
                style={styles.failActionBtn}
                accessibilityRole="button"
              >
                <RefreshCw size={11} color="#ffffff" />
                <Text style={styles.failActionText}>Retry</Text>
              </Pressable>
              <Text style={{ color: 'rgba(255,255,255,0.5)', fontSize: 11 }}>•</Text>
              <Pressable
                onPress={() => onDiscard(m)}
                style={styles.failActionBtn}
                accessibilityRole="button"
              >
                <Trash2 size={11} color="rgba(255,255,255,0.8)" />
                <Text style={styles.failActionText}>Discard</Text>
              </Pressable>
            </View>
          )}
        </Pressable>
      </View>
    )
  }

  return (
    <KeyboardAvoidingView
      style={{ flex: 1, backgroundColor: colors.background }}
      behavior={Platform.OS === 'ios' ? 'padding' : undefined}
      keyboardVerticalOffset={Platform.OS === 'ios' ? 88 : 0}
    >
      {/* 1. Master-Grade Unified Header */}
      <View
        style={[
          styles.topHeader,
          {
            backgroundColor: colors.card,
            borderBottomColor: colors.cardBorder,
            paddingTop: insets.top > 0 ? insets.top + 2 : 8,
          },
        ]}
      >
        {/* Back Button */}
        {onBack ? (
          <Tap
            onPress={onBack}
            style={[
              styles.backBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
            accessibilityRole="button"
            accessibilityLabel="Back to messages directory"
          >
            <ArrowLeft size={18} color={colors.foreground} />
          </Tap>
        ) : null}

        {/* Peer Info Area */}
        <Pressable
          onPress={() => setProfileOpen(true)}
          style={styles.peerCenterInfo}
          accessibilityRole="button"
          accessibilityLabel={`${peer.name} profile`}
        >
          <View style={styles.peerAvatarWrap}>
            <Avatar name={peer.name} email={peer.email} size={38} />
            {peerOnline === true && (
              <View style={[styles.peerOnlineDot, { borderColor: colors.card }]} />
            )}
          </View>

          <View style={{ flex: 1, minWidth: 0 }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Text
                style={[styles.peerName, { color: colors.foreground }]}
                numberOfLines={1}
              >
                {peer.name}
              </Text>
              <View
                style={[
                  styles.peerRoleBadge,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.18)' : '#eef2ff',
                    borderColor: isDark ? 'rgba(99,102,241,0.3)' : '#c7d2fe',
                  },
                ]}
              >
                <Text style={[styles.peerRoleText, { color: isDark ? '#818cf8' : '#4f46e5' }]}>
                  {peer.roleLabel}
                </Text>
              </View>
            </View>

            <View style={styles.peerStatusRow}>
              <View style={[styles.peerStatusPulse, peerOnline !== true && { backgroundColor: colors.mutedForeground }]} />
              <Text style={[styles.peerStatusText, { color: peerOnline === true ? (isDark ? '#34d399' : '#059669') : colors.mutedForeground }]}>
                {peerOnline === true ? 'Online' : peerOnline === false ? 'Offline' : (peer.statusLine ?? 'Ready to help')}
              </Text>
            </View>
          </View>
        </Pressable>

        {/* Right Action Buttons */}
        <View style={styles.peerActionsRow}>
          <Tap
            onPress={() => setProfileOpen(true)}
            style={[
              styles.headerActionBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
          >
            <Info size={15} color={colors.mutedForeground} />
          </Tap>

          <Tap
            onPress={onRefresh}
            style={[
              styles.headerActionBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
          >
            <RefreshCw size={14} color={colors.mutedForeground} />
          </Tap>
        </View>
      </View>

      {/* 2. Chat Canvas with Ambient Corner Glow */}
      <View style={{ flex: 1, position: 'relative' }}>
        <View pointerEvents="none" style={[styles.ambientCanvasOrb, styles.canvasOrbTopRight, { backgroundColor: '#6366F1' }]} />
        <View pointerEvents="none" style={[styles.ambientCanvasOrb, styles.canvasOrbBottomLeft, { backgroundColor: '#10B981' }]} />

        {loading && messages.length === 0 ? (
          <View style={styles.centerLoading}>
            <ActivityIndicator color="#5B4DF0" size="large" />
            <Text style={[styles.loadingText, { color: colors.mutedForeground }]}>
              Loading conversation...
            </Text>
          </View>
        ) : messages.length === 0 ? (
          <View style={styles.emptyContainer}>
            <EmptyChat3DVector />

            <Text style={[styles.emptyTitle, { color: colors.foreground }]}>
              {emptyCopy.title}
            </Text>
            <Text style={[styles.emptySubtitle, { color: colors.mutedForeground }]}>
              {emptyCopy.subtitle}
            </Text>

            {/* Prompt Suggestion Cards */}
            <View style={styles.promptsContainer}>
              <Text style={[styles.promptsHeader, { color: colors.mutedForeground }]}>
                SUGGESTED QUESTIONS • TAP TO SEND
              </Text>
              {activePrompts.slice(0, 4).map((p) => (
                <Tap
                  key={p}
                  onPress={() => send(p)}
                  style={[
                    styles.promptCard,
                    {
                      backgroundColor: colors.card,
                      borderColor: colors.cardBorder,
                    },
                  ]}
                >
                  <Text style={[styles.promptCardText, { color: colors.foreground }]}>{p}</Text>
                  <ChevronRight size={14} color={colors.mutedForeground} />
                </Tap>
              ))}
            </View>
          </View>
        ) : (
          <FlatList
            ref={listRef}
            data={rows}
            keyExtractor={(r) => r.id}
            renderItem={renderRow}
            contentContainerStyle={styles.listContent}
            keyboardShouldPersistTaps="handled"
            inverted
            {...listPerf}
          />
        )}
      </View>

      {/* 3. Quick Doubts Horizontal Strip (High-Visibility & Scrollable) */}
      <View
        style={[
          styles.quickBar,
          {
            backgroundColor: isDark ? '#0f172a' : '#f8fafc',
            borderTopColor: colors.cardBorder,
          },
        ]}
      >
        <View style={styles.quickLabelWrap}>
          <Sparkles size={12} color="#5B4DF0" />
          <Text style={[styles.quickLabelText, { color: colors.foreground }]}>Quick Doubts:</Text>
        </View>

        <FlatList
          horizontal
          data={activePrompts}
          keyExtractor={(p, idx) => `${idx}-${p}`}
          showsHorizontalScrollIndicator={false}
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={styles.quickListContent}
          renderItem={({ item }) => (
            <Tap
              onPress={() => setText(item)}
              containerStyle={{ alignSelf: 'center', justifyContent: 'center' }}
              style={[
                styles.quickChip,
                {
                  backgroundColor: isDark ? 'rgba(99,102,241,0.18)' : '#eef2ff',
                  borderColor: isDark ? 'rgba(99,102,241,0.35)' : '#c7d2fe',
                },
              ]}
            >
              <Text
                style={[
                  styles.quickChipText,
                  { color: isDark ? '#a5b4fc' : '#4f46e5' },
                ]}
              >
                {item}
              </Text>
            </Tap>
          )}
        />
      </View>

      {/* 4. Sleek Compact Message Composer */}
      <View
        style={[
          styles.composerBar,
          {
            backgroundColor: colors.card,
            borderTopColor: colors.cardBorder,
            paddingBottom: insets.bottom > 0 ? insets.bottom + 2 : 8,
          },
        ]}
      >
        {/* Attachment Button */}
        <Tap
          onPress={() => onPickAttachment()}
          style={[
            styles.attachBtn,
            {
              backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
              borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
            },
          ]}
          accessibilityLabel="Attach photo or document"
        >
          <Paperclip size={18} color={colors.foreground} />
        </Tap>

        {/* Text Input Container */}
        <View
          style={[
            styles.inputWrap,
            {
              backgroundColor: isDark ? 'rgba(255,255,255,0.05)' : palette.slate[50],
              borderColor: colors.cardBorder,
            },
          ]}
        >
          <TextInput
            placeholder={`Message ${peer.name.split(' ')[0]}...`}
            placeholderTextColor={colors.mutedForeground}
            value={text}
            onChangeText={setText}
            multiline
            textAlignVertical="center"
            style={[styles.composerTextInput, { color: colors.foreground }]}
            onSubmitEditing={() => send(text)}
            blurOnSubmit={false}
          />
        </View>

        {/* Send Button */}
        <Tap
          onPress={() => send(text)}
          disabled={!text.trim() || sending}
          style={[
            styles.sendBtn,
            {
              backgroundColor: '#5B4DF0',
              opacity: !text.trim() || sending ? 0.45 : 1,
            },
          ]}
          accessibilityLabel="Send message"
        >
          {sending ? (
            <ActivityIndicator color="#ffffff" size="small" />
          ) : (
            <Send size={16} color="#ffffff" />
          )}
        </Tap>
      </View>

      {/* 5. Image Lightbox Sheet */}
      <Sheet
        visible={!!lightbox}
        onClose={() => setLightbox(null)}
        title={lightbox?.attachment_name || 'Attachment Preview'}
        maxHeight="90%"
      >
        {lightbox?.attachment_url ? (
          <Image
            source={imageSource(lightbox.attachment_url)}
            style={[
              styles.fullImage,
              { backgroundColor: isDark ? colors.surface : palette.slate[100] },
            ]}
            contentFit="contain"
          />
        ) : null}
        <Button
          title="Download Original"
          variant="outline"
          onPress={() =>
            lightbox?.attachment_url &&
            downloadAndShare(lightbox.attachment_url, lightbox.attachment_name || 'image', {
              resolveRedirect: false,
            }).catch(() => {})
          }
          icon={<Download size={16} color={colors.foreground} />}
        />
      </Sheet>

      {/* 6. Peer Faculty Profile Sheet */}
      <Sheet visible={profileOpen} onClose={() => setProfileOpen(false)}>
        <View style={styles.profileSheetContent}>
          <Avatar name={peer.name} email={peer.email} size={70} />
          <Text style={[styles.profileSheetName, { color: colors.foreground }]}>
            {peer.name}
          </Text>
          <View
            style={[
              styles.profileSheetRolePill,
              {
                backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : '#eef2ff',
                borderColor: isDark ? 'rgba(99,102,241,0.35)' : '#c7d2fe',
              },
            ]}
          >
            <GraduationCap size={12} color="#5B4DF0" />
            <Text style={styles.profileSheetRoleText}>
              {peer.profileChip ?? peer.roleLabel}
            </Text>
          </View>

          {peer.email ? (
            <View
              style={[
                styles.profileInfoCard,
                { borderColor: colors.cardBorder, backgroundColor: colors.surface },
              ]}
            >
              <Mail size={16} color={colors.mutedForeground} />
              <View style={{ flex: 1 }}>
                <Text style={[styles.profileInfoLabel, { color: colors.mutedForeground }]}>
                  Faculty Email
                </Text>
                <Text style={[styles.profileInfoVal, { color: colors.foreground }]}>
                  {peer.email}
                </Text>
              </View>
            </View>
          ) : null}

          <View
            style={[
              styles.profileInfoCard,
              { borderColor: colors.cardBorder, backgroundColor: colors.surface },
            ]}
          >
            <ShieldCheck size={16} color="#5B4DF0" />
            <Text style={[styles.profileInfoVal, { color: colors.foreground, flex: 1, fontSize: 12 }]}>
              {peer.statusLine
                ? `${peer.roleLabel} Status: Active`
                : 'Faculty Status: Active • Assigned for Homework & Doubts Guidance'}
            </Text>
          </View>

          <Button
            title="Back to Conversation"
            onPress={() => setProfileOpen(false)}
            icon={<Send size={15} color="#ffffff" />}
          />
        </View>
      </Sheet>
    </KeyboardAvoidingView>
  )
}

const styles = StyleSheet.create({
  // Master-Grade Top Header
  topHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 12,
    paddingBottom: 8,
    borderBottomWidth: StyleSheet.hairlineWidth,
    shadowColor: '#0f172a',
    shadowOpacity: 0.04,
    shadowRadius: 4,
    shadowOffset: { width: 0, height: 2 },
    elevation: 2,
    zIndex: 10,
  },
  backBtn: {
    width: 36,
    height: 36,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
    flexShrink: 0,
  },
  peerCenterInfo: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    minWidth: 0,
  },
  peerAvatarWrap: {
    position: 'relative',
  },
  peerOnlineDot: {
    position: 'absolute',
    right: -1,
    bottom: -1,
    width: 11,
    height: 11,
    borderRadius: 5.5,
    borderWidth: 2,
    backgroundColor: palette.emerald[500],
  },
  peerName: {
    fontSize: 15,
    fontWeight: '800',
    letterSpacing: -0.2,
  },
  peerRoleBadge: {
    paddingHorizontal: 5,
    paddingVertical: 1,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  peerRoleText: {
    fontSize: 9,
    fontWeight: '800',
  },
  peerStatusRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    marginTop: 0.5,
  },
  peerStatusPulse: {
    width: 6,
    height: 6,
    borderRadius: 3,
    backgroundColor: palette.emerald[500],
  },
  peerStatusText: {
    fontSize: 10.5,
    fontWeight: '600',
  },
  peerActionsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexShrink: 0,
  },
  headerActionBtn: {
    width: 34,
    height: 34,
    borderRadius: 10,
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
  },

  // Ambient Canvas Orbs
  ambientCanvasOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  canvasOrbTopRight: {
    top: -40,
    right: -30,
    width: 180,
    height: 180,
    opacity: 0.05,
  },
  canvasOrbBottomLeft: {
    bottom: -40,
    left: -30,
    width: 180,
    height: 180,
    opacity: 0.04,
  },

  // Empty State
  emptyContainer: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.xl,
    gap: 6,
  },
  centerLoading: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 10,
  },
  loadingText: {
    fontSize: 12,
    fontWeight: '500',
  },
  emptyTitle: {
    fontSize: 17,
    fontWeight: '900',
    letterSpacing: -0.2,
    marginTop: 4,
  },
  emptySubtitle: {
    fontSize: 11.5,
    fontWeight: '500',
    textAlign: 'center',
    maxWidth: 280,
  },
  promptsContainer: {
    alignSelf: 'stretch',
    gap: 6,
    marginTop: 10,
  },
  promptsHeader: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.8,
    marginLeft: 4,
  },
  promptCard: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
    paddingVertical: 9,
    borderRadius: radius.lg,
    borderWidth: 1,
  },
  promptCardText: {
    fontSize: 12,
    fontWeight: '600',
    flex: 1,
    paddingRight: 8,
  },

  // Messages List
  listContent: {
    paddingHorizontal: 12,
    paddingVertical: 10,
    gap: 2,
  },

  // Date Separator
  dayWrap: {
    alignItems: 'center',
    marginVertical: 6,
  },
  dayChip: {
    paddingHorizontal: 16,
    paddingVertical: 5,
    borderRadius: radius.full,
    borderWidth: 1,
    alignSelf: 'center',
    minWidth: 80,
  },
  dayChipText: {
    fontSize: 11,
    fontWeight: '700',
    letterSpacing: 0.2,
    includeFontPadding: false,
    textAlign: 'center',
  },

  // Message Rows & Bubbles
  msgRow: {
    flexDirection: 'row',
    alignItems: 'flex-end',
    gap: 6,
  },
  msgAvatarBtn: {
    marginBottom: 2,
    flexShrink: 0,
  },
  bubble: {
    maxWidth: '78%',
    paddingHorizontal: 13,
    paddingVertical: 9,
    gap: 3,
  },
  senderLabel: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.2,
    marginBottom: 1,
  },
  bubbleText: {
    fontSize: 13.5,
    lineHeight: 19,
    fontWeight: '400',
  },
  metaRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'flex-end',
    gap: 4,
    marginTop: 1.5,
  },
  metaTime: {
    fontSize: 10,
    fontWeight: '500',
  },
  failRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    marginTop: 4,
    paddingTop: 4,
    borderTopWidth: StyleSheet.hairlineWidth,
    borderTopColor: 'rgba(255,255,255,0.25)',
  },
  failActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingVertical: 2,
  },
  failActionText: {
    color: '#ffffff',
    fontSize: 10.5,
    fontWeight: '700',
  },

  // Attachments
  imagePreviewWrap: {
    position: 'relative',
    borderRadius: 14,
    overflow: 'hidden',
    marginBottom: 2,
  },
  thumb: {
    width: 210,
    height: 140,
    borderRadius: 14,
  },
  imageOverlayBadge: {
    position: 'absolute',
    bottom: 6,
    right: 6,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    backgroundColor: 'rgba(0,0,0,0.65)',
    paddingHorizontal: 7,
    paddingVertical: 3,
    borderRadius: radius.sm,
  },
  imageOverlayText: {
    color: '#ffffff',
    fontSize: 9.5,
    fontWeight: '700',
  },
  fileCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    padding: 8,
    borderRadius: 12,
    borderWidth: 1,
    minWidth: 180,
    maxWidth: 240,
    marginBottom: 2,
  },
  fileIconSquircle: {
    width: 32,
    height: 32,
    borderRadius: 9,
    alignItems: 'center',
    justifyContent: 'center',
  },
  fileNameText: {
    fontSize: 12,
    fontWeight: '700',
  },
  fileSubText: {
    fontSize: 9.5,
  },
  fileDownloadBtn: {
    width: 28,
    height: 28,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },

  // Quick Chips Bar
  quickBar: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingLeft: 12,
    paddingVertical: 8,
    minHeight: 48,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  quickLabelWrap: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexShrink: 0,
  },
  quickLabelText: {
    fontSize: 11.5,
    fontWeight: '800',
  },
  quickListContent: {
    gap: 8,
    paddingRight: 16,
    alignItems: 'center',
  },
  quickChip: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 14,
    paddingVertical: 7,
    borderRadius: 20,
    borderWidth: 1,
    minHeight: 34,
    flexShrink: 0,
  },
  quickChipText: {
    fontSize: 12,
    fontWeight: '700',
    includeFontPadding: false,
    lineHeight: 16,
  },

  // Compact Modern Composer
  composerBar: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 12,
    paddingTop: 6,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  attachBtn: {
    width: 40,
    height: 40,
    borderRadius: 20,
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
    flexShrink: 0,
  },
  inputWrap: {
    flex: 1,
    minHeight: 40,
    maxHeight: 90,
    borderRadius: 20,
    borderWidth: 1,
    paddingHorizontal: 14,
    justifyContent: 'center',
  },
  composerTextInput: {
    fontSize: 13.5,
    paddingVertical: Platform.OS === 'ios' ? 8 : 6,
    minHeight: 36,
    maxHeight: 84,
  },
  sendBtn: {
    width: 40,
    height: 40,
    borderRadius: 20,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
    shadowColor: '#5B4DF0',
    shadowOpacity: 0.3,
    shadowRadius: 5,
    elevation: 3,
  },

  // Full Image Modal
  fullImage: {
    width: '100%',
    height: 380,
    borderRadius: radius.lg,
    marginBottom: 12,
  },

  // Profile Sheet Content
  profileSheetContent: {
    alignItems: 'center',
    gap: 10,
    paddingBottom: 8,
  },
  profileSheetName: {
    fontSize: 17,
    fontWeight: '900',
  },
  profileSheetRolePill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  profileSheetRoleText: {
    color: '#5B4DF0',
    fontSize: 11,
    fontWeight: '800',
  },
  profileInfoCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    padding: 11,
    borderRadius: radius.lg,
    borderWidth: 1,
    alignSelf: 'stretch',
  },
  profileInfoLabel: {
    fontSize: 10,
    fontWeight: '600',
  },
  profileInfoVal: {
    fontSize: 12,
    fontWeight: '700',
  },
})
