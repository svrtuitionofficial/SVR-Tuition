import React, { useCallback, useEffect, useMemo, useState } from 'react'
import {
  ActivityIndicator,
  Pressable,
  ScrollView,
  SectionList,
  StyleSheet,
  View,
} from 'react-native'
import Svg, { Circle, Defs, G, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import {
  AlertCircle,
  Award,
  BookOpen,
  CalendarDays,
  Check,
  CheckCircle2,
  ChevronRight,
  Clock,
  Eye,
  FileText,
  NotebookPen,
  Paperclip,
  PenLine,
  RotateCcw,
  Search,
  SlidersHorizontal,
  Sparkles,
  Upload,
  X,
} from 'lucide-react-native'
import {
  Badge,
  Button,
  Chip,
  EmptyState,
  ErrorState,
  Input,
  Reveal,
  Screen,
  Sheet,
  SkeletonList,
  Tap,
  Text,
  useCountUp,
  useToast,
} from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { ApiError } from '../../lib/api'
import { pickAttachment, uploadFile } from '../../lib/upload'
import { validateFile, type PickedFile } from '../../lib/file-validation'
import { getQueuedEntries, onQueueEvent, sendOrQueue } from '../../lib/offline-queue'
import { openFile } from '../../lib/files'
import { formatDateISO } from '../../lib/date-utils'
import type { StudentTabProps } from '../../navigation/types'
import type { Homework } from '../../types/database'

type BatchLite = { id: string; name: string; subject: string | null }
type Submission = {
  id: string
  homework_id: string
  file_url: string | null
  submitted_at: string
  grade: string | null
  feedback: string | null
  is_pending?: boolean
  is_failed?: boolean
}
type HomeworkItem = Homework & { batch?: BatchLite; submission?: Submission | null }
type LocalSub = { file_url: string; state: 'pending' | 'failed' }
type Tab = 'all' | 'pending' | 'overdue' | 'submitted'

const ACCEPT = ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png']

const fmtDate = (d: string) =>
  new Date(d).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })

export function getSubjectTheme(subject: string | null | undefined, isDark: boolean) {
  const s = (subject || '').toLowerCase().trim()
  if (s.includes('math')) {
    return {
      bg: isDark ? 'rgba(99,102,241,0.16)' : '#EEF2FF',
      text: isDark ? '#A5B4FC' : '#4F46E5',
      border: isDark ? 'rgba(99,102,241,0.3)' : '#C7D2FE',
      dot: '#6366F1',
    }
  }
  if (s.includes('sci') || s.includes('phys') || s.includes('chem') || s.includes('bio')) {
    return {
      bg: isDark ? 'rgba(16,185,129,0.16)' : '#ECFDF5',
      text: isDark ? '#6EE7B7' : '#059669',
      border: isDark ? 'rgba(16,185,129,0.3)' : '#A7F3D0',
      dot: '#10B981',
    }
  }
  if (s.includes('soc') || s.includes('hist') || s.includes('geog')) {
    return {
      bg: isDark ? 'rgba(245,158,11,0.16)' : '#FFFBEB',
      text: isDark ? '#FCD34D' : '#D97706',
      border: isDark ? 'rgba(245,158,11,0.3)' : '#FDE68A',
      dot: '#F59E0B',
    }
  }
  if (s.includes('eng')) {
    return {
      bg: isDark ? 'rgba(14,165,233,0.16)' : '#F0F9FF',
      text: isDark ? '#7DD3FC' : '#0284C7',
      border: isDark ? 'rgba(14,165,233,0.3)' : '#BAE6FD',
      dot: '#0EA5E9',
    }
  }
  if (s.includes('tam') || s.includes('lang') || s.includes('hin')) {
    return {
      bg: isDark ? 'rgba(168,85,247,0.16)' : '#FAF5FF',
      text: isDark ? '#D8B4FE' : '#9333EA',
      border: isDark ? 'rgba(168,85,247,0.3)' : '#E9D5FF',
      dot: '#A855F7',
    }
  }
  return {
    bg: isDark ? 'rgba(100,116,139,0.16)' : '#F8FAFC',
    text: isDark ? '#CBD5E1' : '#475569',
    border: isDark ? 'rgba(100,116,139,0.3)' : '#E2E8F0',
    dot: '#64748B',
  }
}

export function getDueStatus(dueDateStr: string | null): {
  label: string
  tone: 'destructive' | 'warning' | 'info' | 'neutral'
  isOverdue: boolean
  isToday: boolean
} {
  if (!dueDateStr) return { label: 'No Due Date', tone: 'neutral', isOverdue: false, isToday: false }
  const due = new Date(dueDateStr)
  due.setHours(0, 0, 0, 0)
  const now = new Date()
  now.setHours(0, 0, 0, 0)
  const diff = Math.round((due.getTime() - now.getTime()) / 86400000)
  if (diff < 0) {
    return {
      label: -diff === 1 ? 'Overdue by 1 day' : `Overdue by ${-diff} days`,
      tone: 'destructive',
      isOverdue: true,
      isToday: false,
    }
  }
  if (diff === 0) return { label: 'Due Today', tone: 'warning', isOverdue: false, isToday: true }
  if (diff === 1) return { label: 'Due Tomorrow', tone: 'info', isOverdue: false, isToday: false }
  return { label: `Due in ${diff} days`, tone: 'neutral', isOverdue: false, isToday: false }
}

/** Balanced 3D Vector Art for Homework Screen Hero (~84x72px) */
function HomeworkHeroIllustration() {
  return (
    <Svg width={84} height={72} viewBox="0 0 110 95" fill="none">
      <Defs>
        <LinearGradient id="hwBackBookGrad" x1="20" y1="10" x2="90" y2="80" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#FDE68A" />
          <Stop offset="100%" stopColor="#F59E0B" />
        </LinearGradient>
        <LinearGradient id="hwPencilGrad" x1="0" y1="0" x2="10" y2="45" gradientUnits="userSpaceOnUse">
          <Stop offset="0%" stopColor="#818CF8" />
          <Stop offset="100%" stopColor="#4F46E5" />
        </LinearGradient>
      </Defs>

      {/* Ambient background glow */}
      <Circle cx="55" cy="48" r="42" fill="#F59E0B" fillOpacity="0.12" />

      {/* Rotated Back Book */}
      <G transform="translate(18, 14) rotate(10)">
        <Rect x="0" y="0" width="64" height="74" rx="10" fill="url(#hwBackBookGrad)" fillOpacity="0.45" />
      </G>

      {/* Front Notebook */}
      <G transform="translate(10, 10)">
        <Rect x="0" y="0" width="66" height="76" rx="10" fill="#FFFFFF" stroke="#E2E8F0" strokeWidth="1.5" />
        {/* Notebook Spine */}
        <Rect x="0" y="0" width="10" height="76" rx="5" fill="#F59E0B" />
        {/* Lined notes */}
        <Rect x="16" y="16" width="22" height="3.5" rx="1.75" fill="#F59E0B" fillOpacity="0.75" />
        <Rect x="16" y="26" width="40" height="3.5" rx="1.75" fill="#CBD5E1" />
        <Rect x="16" y="36" width="36" height="3.5" rx="1.75" fill="#E2E8F0" />
        <Rect x="16" y="46" width="28" height="3.5" rx="1.75" fill="#E2E8F0" />
      </G>

      {/* Checklist Floating Badge */}
      <G transform="translate(16, 56)">
        <Circle cx="13" cy="13" r="13" fill="#10B981" />
        <Path d="M8 13 L11.5 16.5 L18 10" stroke="#FFFFFF" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" />
      </G>

      {/* Floating 3D Pen / Pencil */}
      <G transform="translate(74, 20) rotate(38)">
        <Rect x="0" y="0" width="9" height="42" rx="3.5" fill="url(#hwPencilGrad)" />
        <Path d="M0 0 L4.5 -8 L9 0 Z" fill="#F43F5E" />
        <Rect x="0" y="34" width="9" height="8" rx="1" fill="#E2E8F0" />
      </G>

      {/* Sparkles */}
      <Circle cx="94" cy="14" r="2.5" fill="#F59E0B" />
      <Path d="M102 52 L103.5 55 L106.5 56 L103.5 57 L102 60 L100.5 57 L97.5 56 L100.5 55 Z" fill="#F59E0B" />
    </Svg>
  )
}

async function loadHomework(uid: string): Promise<HomeworkItem[]> {
  const { data: enr, error } = await supabase
    .from('enrollments')
    .select('batch_id')
    .eq('student_id', uid)
    .eq('is_active', true)
  if (error) throw error
  const batchIds = (enr ?? []).map((e) => e.batch_id)
  if (!batchIds.length) return []
  const [b, hw] = await Promise.all([
    supabase.from('batches').select('id, name, subject').in('id', batchIds),
    supabase.from('homework').select('*').in('batch_id', batchIds).order('due_date', { ascending: true }),
  ])
  if (hw.error) throw hw.error
  const batches = new Map((b.data ?? []).map((x) => [x.id, x]))
  const rows = hw.data ?? []
  const ids = rows.map((h) => h.id)
  const subs = ids.length
    ? (
        await supabase
          .from('homework_submissions')
          .select('id, homework_id, file_url, submitted_at, grade, feedback')
          .eq('student_id', uid)
          .in('homework_id', ids)
      ).data ?? []
    : []
  const subMap = new Map(subs.map((s) => [s.homework_id, s]))
  return rows.map((h) => ({
    ...h,
    batch: batches.get(h.batch_id),
    submission: subMap.get(h.id) ?? null,
  }))
}

export default function HomeworkScreen({ navigation }: StudentTabProps<'StudentHomework'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(
    () => loadHomework(uid),
    { cacheKey: `student-homework:${uid}`, deps: [uid] }
  )
  const pull = usePullRefresh(refresh, refreshing)
  const [local, setLocal] = useState<Record<string, LocalSub>>({})
  const [tab, setTab] = useState<Tab>('all')
  const [search, setSearch] = useState('')
  const [selectedSubject, setSelectedSubject] = useState('all')
  const [batchFilter, setBatchFilter] = useState('all')
  const [filterOpen, setFilterOpen] = useState(false)
  const [target, setTarget] = useState<HomeworkItem | null>(null)
  const [file, setFile] = useState<PickedFile | null>(null)
  const [busy, setBusy] = useState(false)
  const today = formatDateISO(new Date())

  // Restore queued (offline) submissions + listen for flush results
  useEffect(() => {
    getQueuedEntries('homework-submit').then((entries) => {
      const restored: Record<string, LocalSub> = {}
      for (const e of entries) {
        restored[e.meta.clientId] = {
          file_url: String((e.body as { fileUrl?: string })?.fileUrl ?? ''),
          state: 'pending',
        }
      }
      if (Object.keys(restored).length) setLocal((l) => ({ ...restored, ...l }))
    })
    return onQueueEvent((event, entry) => {
      if (entry.meta.kind !== 'homework-submit') return
      if (event === 'flushed') {
        setLocal((l) => {
          const n = { ...l }
          delete n[entry.meta.clientId]
          return n
        })
        refetch()
      } else {
        setLocal((l) => ({
          ...l,
          [entry.meta.clientId]: {
            file_url: String((entry.body as { fileUrl?: string })?.fileUrl ?? ''),
            state: 'failed',
          },
        }))
        toast.error('Homework submission failed to sync. Please resubmit.')
      }
    })
  }, [])

  const homework = useMemo<HomeworkItem[]>(
    () =>
      (data ?? []).map((h) => {
        const ls = local[h.id]
        if (!ls) return h
        return {
          ...h,
          submission: {
            id: `pending-${h.id}`,
            homework_id: h.id,
            file_url: ls.file_url,
            submitted_at: new Date().toISOString(),
            grade: null,
            feedback: null,
            is_pending: ls.state === 'pending',
            is_failed: ls.state === 'failed',
          },
        }
      }),
    [data, local]
  )

  const batches = useMemo(() => {
    const m = new Map<string, BatchLite>()
    homework.forEach((h) => h.batch && m.set(h.batch.id, h.batch))
    return [...m.values()]
  }, [homework])

  const availableSubjects = useMemo(() => {
    const set = new Set<string>()
    for (const h of homework) {
      if (h.batch?.subject) set.add(h.batch.subject.trim())
    }
    return Array.from(set).sort()
  }, [homework])

  const isPending = (h: HomeworkItem) =>
    !h.submission && (h.homework_type === 'study' || !h.due_date || h.due_date >= today)
  const isOverdue = (h: HomeworkItem) =>
    !h.submission && h.homework_type === 'write' && !!h.due_date && h.due_date < today

  const pendingCount = homework.filter(isPending).length
  const overdueCount = homework.filter(isOverdue).length
  const submittedCount = homework.filter((h) => !!h.submission).length
  const completionRate =
    homework.length > 0 ? Math.round((submittedCount / homework.length) * 100) : 0

  const sections = useMemo(() => {
    const q = search.trim().toLowerCase()
    const filtered = homework.filter((h) => {
      if (batchFilter !== 'all' && h.batch_id !== batchFilter) return false
      if (
        selectedSubject !== 'all' &&
        h.batch?.subject?.toLowerCase().trim() !== selectedSubject.toLowerCase().trim()
      ) {
        return false
      }
      if (
        q &&
        ![h.title, h.description, h.batch?.name, h.batch?.subject].some((v) =>
          (v || '').toLowerCase().includes(q)
        )
      ) {
        return false
      }
      if (tab === 'pending') return isPending(h)
      if (tab === 'overdue') return isOverdue(h)
      if (tab === 'submitted') return !!h.submission
      return true
    })
    const groups: Record<string, HomeworkItem[]> = {}
    for (const hw of filtered) {
      let key = 'ASSIGNMENTS'
      if (hw.submission) key = 'SUBMITTED & GRADED'
      else if (hw.homework_type === 'write' && hw.due_date && hw.due_date < today)
        key = '⚠️ OVERDUE TASKS'
      else if (hw.due_date === today) key = '⏰ DUE TODAY'
      else if (hw.due_date) key = `DUE • ${fmtDate(hw.due_date).toUpperCase()}`
      ;(groups[key] ??= []).push(hw)
    }
    return Object.entries(groups).map(([title, items]) => ({ title, data: items }))
  }, [homework, search, batchFilter, selectedSubject, tab, today])

  const pick = async () => {
    const f = await pickAttachment({ documentExtensions: ACCEPT })
    if (!f) return
    const v = validateFile(f, 'homework_submission')
    if (!v.valid) {
      toast.error(v.error || 'Invalid file')
      return
    }
    setFile(f)
  }

  const submitWith = useCallback(
    async (homeworkId: string, fileUrl: string, resubmit = false) => {
      const hwTitle = homework.find((h) => h.id === homeworkId)?.title ?? 'assignment'
      const res = await sendOrQueue(
        '/api/student/homework/submit',
        { homeworkId, fileUrl },
        {
          kind: 'homework-submit',
          clientId: homeworkId,
          label: `Homework: ${hwTitle} · ${resubmit ? 'resubmission' : 'submission'}`,
        }
      )
      if (res.queued) {
        setLocal((l) => ({ ...l, [homeworkId]: { file_url: fileUrl, state: 'pending' } }))
        toast.info('You are offline. Submission queued for sync.')
        return
      }
      setLocal((l) => {
        const n = { ...l }
        delete n[homeworkId]
        return n
      })
      toast.success(
        resubmit ? 'Homework re-submitted successfully!' : 'Homework submitted successfully!'
      )
      await refetch()
    },
    [homework, refetch, toast]
  )

  const confirmSubmit = async () => {
    if (!target || !file) return
    setBusy(true)
    try {
      const up = await uploadFile(file, 'homework_submission', uid)
      await submitWith(target.id, up.url)
      setTarget(null)
      setFile(null)
    } catch (e) {
      const msg = e instanceof Error ? e.message : 'Failed to submit homework'
      toast.error(
        /google drive is required/i.test(msg)
          ? 'Google Drive is not configured. Please contact admin.'
          : msg
      )
    } finally {
      setBusy(false)
    }
  }

  const retry = async (h: HomeworkItem) => {
    const url = h.submission?.file_url
    if (!url) return
    try {
      await submitWith(h.id, url, true)
    } catch (e) {
      toast.error(e instanceof ApiError ? e.message : 'Failed to resubmit homework')
    }
  }
  const discard = (h: HomeworkItem) =>
    setLocal((l) => {
      const n = { ...l }
      delete n[h.id]
      return n
    })

  const tabs: {
    v: Tab
    label: string
    count: number
    color?: string
  }[] = [
    { v: 'all', label: 'All', count: homework.length },
    { v: 'pending', label: 'Pending', count: pendingCount, color: '#F59E0B' },
    ...(overdueCount > 0
      ? [{ v: 'overdue' as Tab, label: 'Overdue', count: overdueCount, color: '#F43F5E' }]
      : []),
    { v: 'submitted', label: 'Submitted', count: submittedCount, color: '#10B981' },
  ]

  const filteredActive =
    search.trim() !== '' ||
    batchFilter !== 'all' ||
    selectedSubject !== 'all' ||
    tab !== 'all'
  const activeBatch = batches.find((b) => b.id === batchFilter)

  const renderCard = ({ item: hw, index }: { item: HomeworkItem; index: number }) => {
    const write = hw.homework_type === 'write'
    const sub = hw.submission
    const due = getDueStatus(hw.due_date)
    const subTheme = getSubjectTheme(hw.batch?.subject, isDark)

    return (
      <Reveal delay={Math.min(index, 6) * 45}>
        <View
          style={[
            styles.card,
            shadow.card,
            {
              backgroundColor: colors.card,
              borderColor: due.isOverdue && !sub ? 'rgba(244,63,94,0.35)' : colors.cardBorder,
            },
          ]}
        >
          {/* Ambient Glow */}
          <View
            style={[
              styles.ambientOrb,
              styles.cardGlow,
              {
                backgroundColor: sub
                  ? '#10B981'
                  : due.isOverdue
                  ? '#F43F5E'
                  : write
                  ? '#F59E0B'
                  : '#6366F1',
                opacity: isDark ? 0.12 : 0.06,
              },
            ]}
            pointerEvents="none"
          />

          {/* Top Row: Subject Badge + Task Type Pill + Due Status */}
          <View style={styles.cardHeaderRow}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap', flex: 1 }}>
              {/* Subject Tag */}
              {hw.batch?.subject ? (
                <View
                  style={[
                    styles.subjectTag,
                    {
                      backgroundColor: subTheme.bg,
                      borderColor: subTheme.border,
                    },
                  ]}
                >
                  <View style={[styles.subjectDot, { backgroundColor: subTheme.dot }]} />
                  <Text style={[styles.subjectTagText, { color: subTheme.text }]} numberOfLines={1}>
                    {hw.batch.subject}
                  </Text>
                </View>
              ) : null}

              {/* Task Type Pill */}
              <View
                style={[
                  styles.typePill,
                  {
                    backgroundColor: write
                      ? isDark
                        ? 'rgba(245,158,11,0.18)'
                        : '#FFFBEB'
                      : isDark
                      ? 'rgba(99,102,241,0.18)'
                      : '#EEF2FF',
                    borderColor: write
                      ? isDark
                        ? 'rgba(245,158,11,0.32)'
                        : '#FDE68A'
                      : isDark
                      ? 'rgba(99,102,241,0.32)'
                      : '#C7D2FE',
                  },
                ]}
              >
                {write ? (
                  <PenLine size={10.5} color={write ? '#D97706' : '#4F46E5'} />
                ) : (
                  <BookOpen size={10.5} color={write ? '#D97706' : '#4F46E5'} />
                )}
                <Text
                  style={[
                    styles.typePillText,
                    { color: write ? (isDark ? '#FCD34D' : '#B45309') : isDark ? '#A5B4FC' : '#4338CA' },
                  ]}
                >
                  {write ? 'WRITTEN' : 'SELF-STUDY'}
                </Text>
              </View>

              {hw.batch?.name ? (
                <Text style={[styles.batchSubText, { color: colors.mutedForeground }]} numberOfLines={1}>
                  • {hw.batch.name}
                </Text>
              ) : null}
            </View>

            {/* Due Date Indicator */}
            {write ? (
              <View
                style={[
                  styles.dueBadge,
                  {
                    backgroundColor: due.isOverdue
                      ? isDark
                        ? 'rgba(244,63,94,0.18)'
                        : '#FFF1F2'
                      : due.isToday
                      ? isDark
                        ? 'rgba(245,158,11,0.18)'
                        : '#FFFBEB'
                      : isDark
                      ? 'rgba(255,255,255,0.06)'
                      : palette.slate[100],
                    borderColor: due.isOverdue
                      ? isDark
                        ? 'rgba(244,63,94,0.35)'
                        : '#FECDD3'
                      : due.isToday
                      ? isDark
                        ? 'rgba(245,158,11,0.35)'
                        : '#FDE68A'
                      : isDark
                      ? 'rgba(255,255,255,0.1)'
                      : palette.slate[200],
                  },
                ]}
              >
                <Clock
                  size={11}
                  color={
                    due.isOverdue
                      ? isDark
                        ? '#FB7185'
                        : '#E11D48'
                      : due.isToday
                      ? isDark
                        ? '#FCD34D'
                        : '#D97706'
                      : colors.mutedForeground
                  }
                />
                <Text
                  style={[
                    styles.dueBadgeText,
                    {
                      color: due.isOverdue
                        ? isDark
                          ? '#FB7185'
                          : '#E11D48'
                        : due.isToday
                        ? isDark
                          ? '#FCD34D'
                          : '#D97706'
                        : colors.mutedForeground,
                    },
                  ]}
                >
                  {due.label}
                </Text>
              </View>
            ) : (
              <View
                style={[
                  styles.dueBadge,
                  {
                    backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                  },
                ]}
              >
                <CalendarDays size={11} color={colors.mutedForeground} />
                <Text style={[styles.dueBadgeText, { color: colors.mutedForeground }]}>
                  {hw.due_date ? `Due: ${fmtDate(hw.due_date)}` : 'No Due Date'}
                </Text>
              </View>
            )}
          </View>

          {/* Title & Description */}
          <Pressable
            onPress={() => navigation.getParent()?.navigate('StudentHomeworkView', { id: hw.id })}
            accessibilityRole="link"
            style={{ marginTop: 8 }}
          >
            <Text style={[styles.cardTitle, { color: colors.foreground }]}>{hw.title}</Text>
          </Pressable>

          {hw.description ? (
            <Text
              style={[styles.cardDescription, { color: colors.mutedForeground }]}
              numberOfLines={2}
            >
              {hw.description}
            </Text>
          ) : null}

          {/* Material Attachment Chip */}
          {hw.file_url ? (
            <Pressable
              onPress={() => navigation.getParent()?.navigate('StudentHomeworkView', { id: hw.id })}
              style={[
                styles.materialChip,
                {
                  backgroundColor: isDark ? 'rgba(99,102,241,0.12)' : '#EEF2FF',
                  borderColor: isDark ? 'rgba(99,102,241,0.25)' : '#C7D2FE',
                },
              ]}
              accessibilityRole="link"
            >
              <Paperclip size={12} color={isDark ? '#818CF8' : '#4F46E5'} />
              <Text style={[styles.materialChipText, { color: isDark ? '#A5B4FC' : '#4338CA' }]}>
                Assignment Material Attached
              </Text>
              <ChevronRight size={12} color={isDark ? '#818CF8' : '#4F46E5'} />
            </Pressable>
          ) : null}

          {/* Submission Status Box OR Actions */}
          {sub ? (
            <View
              style={[
                styles.submissionBox,
                {
                  backgroundColor: sub.is_failed
                    ? isDark
                      ? 'rgba(244,63,94,0.12)'
                      : '#FFF1F2'
                    : isDark
                    ? 'rgba(16,185,129,0.12)'
                    : '#ECFDF5',
                  borderColor: sub.is_failed
                    ? isDark
                      ? 'rgba(244,63,94,0.3)'
                      : '#FECDD3'
                    : isDark
                    ? 'rgba(16,185,129,0.3)'
                    : '#A7F3D0',
                },
              ]}
            >
              <View style={styles.submissionHeaderRow}>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6, flex: 1 }}>
                  {sub.is_pending ? (
                    <Clock size={15} color="#D97706" />
                  ) : sub.is_failed ? (
                    <AlertCircle size={15} color="#E11D48" />
                  ) : (
                    <CheckCircle2 size={15} color="#059669" />
                  )}
                  <Text
                    style={[
                      styles.submissionStatusText,
                      {
                        color: sub.is_failed
                          ? isDark
                            ? '#FB7185'
                            : '#BE123C'
                          : sub.is_pending
                          ? isDark
                            ? '#FCD34D'
                            : '#B45309'
                          : isDark
                            ? '#6EE7B7'
                            : '#047857',
                      },
                    ]}
                  >
                    {sub.is_pending
                      ? 'Queued for sync (Offline)'
                      : sub.is_failed
                      ? 'Sync failed - resubmit needed'
                      : `Submitted on ${new Date(sub.submitted_at).toLocaleDateString('en-US', {
                          month: 'short',
                          day: 'numeric',
                          hour: '2-digit',
                          minute: '2-digit',
                        })}`}
                  </Text>
                </View>

                {/* Direct Action Chips */}
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                  {!sub.is_pending && !sub.is_failed ? (
                    <Pressable
                      onPress={() =>
                        openFile(`/api/student/homework/submissions/${sub.id}/view`).catch((e) =>
                          toast.error(e instanceof Error ? e.message : 'Unable to open submission')
                        )
                      }
                      style={({ pressed }) => [
                        styles.submissionActionBtn,
                        {
                          backgroundColor: isDark ? 'rgba(255,255,255,0.08)' : '#ffffff',
                          borderColor: isDark ? 'rgba(255,255,255,0.15)' : palette.slate[200],
                          opacity: pressed ? 0.75 : 1,
                        },
                      ]}
                    >
                      <Eye size={12} color={colors.foreground} />
                      <Text style={[styles.submissionActionText, { color: colors.foreground }]}>
                        View Sheet
                      </Text>
                    </Pressable>
                  ) : null}

                  {!sub.grade && !sub.is_pending && !sub.is_failed ? (
                    <Pressable
                      onPress={() => {
                        setTarget(hw)
                        setFile(null)
                      }}
                      style={({ pressed }) => [
                        styles.submissionActionBtn,
                        {
                          backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : '#FFFBEB',
                          borderColor: isDark ? 'rgba(245,158,11,0.3)' : '#FDE68A',
                          opacity: pressed ? 0.75 : 1,
                        },
                      ]}
                    >
                      <Text style={[styles.submissionActionText, { color: '#D97706' }]}>Resubmit</Text>
                    </Pressable>
                  ) : null}
                </View>
              </View>

              {/* Graded & Remarks Banner */}
              {sub.grade ? (
                <View style={styles.gradedBox}>
                  <View style={styles.gradeBadge}>
                    <Award size={13} color="#ffffff" />
                    <Text style={styles.gradeBadgeText}>Grade: {sub.grade}</Text>
                  </View>

                  {sub.feedback ? (
                    <View
                      style={[
                        styles.feedbackQuote,
                        {
                          backgroundColor: isDark ? 'rgba(0,0,0,0.2)' : 'rgba(255,255,255,0.85)',
                          borderColor: isDark ? 'rgba(16,185,129,0.2)' : '#D1FAE5',
                        },
                      ]}
                    >
                      <Text style={[styles.feedbackQuoteLabel, { color: isDark ? '#6EE7B7' : '#047857' }]}>
                        Tutor Remark:
                      </Text>
                      <Text
                        style={[styles.feedbackQuoteText, { color: isDark ? '#D1FAE5' : '#065F46' }]}
                      >
                        "{sub.feedback}"
                      </Text>
                    </View>
                  ) : null}
                </View>
              ) : null}

              {/* Retry / Discard for offline failures */}
              {sub.is_failed ? (
                <View style={{ flexDirection: 'row', gap: 8, marginTop: 4 }}>
                  <Pressable
                    onPress={() => retry(hw)}
                    style={[styles.retryBtn, { backgroundColor: '#E11D48' }]}
                  >
                    <RotateCcw size={12} color="#ffffff" />
                    <Text style={styles.retryBtnText}>Retry Sync</Text>
                  </Pressable>
                  <Pressable
                    onPress={() => discard(hw)}
                    style={[
                      styles.discardBtn,
                      {
                        borderColor: isDark ? 'rgba(244,63,94,0.4)' : '#FECDD3',
                      },
                    ]}
                  >
                    <Text style={[styles.discardBtnText, { color: '#E11D48' }]}>Discard</Text>
                  </Pressable>
                </View>
              ) : null}
            </View>
          ) : write ? (
            /* Unsubmitted Written Task Action */
            <Pressable
              onPress={() => {
                setTarget(hw)
                setFile(null)
              }}
              style={({ pressed }) => [
                styles.submitPrimaryBtn,
                { opacity: pressed ? 0.85 : 1 },
              ]}
              accessibilityRole="button"
            >
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                <Upload size={14} color="#ffffff" />
                <Text style={styles.submitPrimaryBtnText}>Submit Homework</Text>
              </View>
              <ChevronRight size={14} color="#ffffff" style={{ opacity: 0.85 }} />
            </Pressable>
          ) : (
            /* Self Study Action */
            <Pressable
              onPress={() => navigation.getParent()?.navigate('StudentHomeworkView', { id: hw.id })}
              style={({ pressed }) => [
                styles.selfStudyBtn,
                {
                  backgroundColor: isDark ? 'rgba(99,102,241,0.14)' : '#EEF2FF',
                  borderColor: isDark ? 'rgba(99,102,241,0.28)' : '#C7D2FE',
                  opacity: pressed ? 0.85 : 1,
                },
              ]}
              accessibilityRole="button"
            >
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                <Sparkles size={13} color={isDark ? '#818CF8' : '#4F46E5'} />
                <Text style={[styles.selfStudyBtnText, { color: isDark ? '#A5B4FC' : '#4F46E5' }]}>
                  Self-Study Topic
                </Text>
              </View>
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 2 }}>
                <Text style={[styles.selfStudyActionText, { color: isDark ? '#818CF8' : '#4F46E5' }]}>
                  View Notes
                </Text>
                <ChevronRight size={13} color={isDark ? '#818CF8' : '#4F46E5'} />
              </View>
            </Pressable>
          )}
        </View>
      </Reveal>
    )
  }

  return (
    <Screen scroll={false} padded={false}>
      <SectionList
        sections={sections}
        keyExtractor={(h) => h.id}
        renderItem={renderCard}
        stickySectionHeadersEnabled={false}
        contentContainerStyle={{ padding: spacing.md, gap: spacing.md, paddingBottom: 40 }}
        keyboardShouldPersistTaps="handled"
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        removeClippedSubviews
        initialNumToRender={8}
        maxToRenderPerBatch={8}
        windowSize={7}
        renderSectionHeader={({ section }) => (
          <View style={styles.sectionHeaderRow}>
            <Text
              style={[
                styles.sectionHeaderText,
                {
                  color: section.title.includes('OVERDUE')
                    ? isDark
                      ? '#FB7185'
                      : '#E11D48'
                    : section.title.includes('DUE TODAY')
                    ? isDark
                      ? '#FCD34D'
                      : '#D97706'
                    : colors.mutedForeground,
                },
              ]}
            >
              {section.title}
            </Text>
            <View
              style={[
                styles.sectionDivider,
                { backgroundColor: isDark ? colors.cardBorder : palette.slate[200] },
              ]}
            />
          </View>
        )}
        ListHeaderComponent={
          <Reveal style={{ gap: spacing.sm }}>
            {/* 1. Sleek Modern Hero Card with Balanced Dimensions */}
            <View
              style={[
                styles.heroCard,
                {
                  backgroundColor: isDark ? colors.card : '#FFFDF9',
                  borderColor: isDark ? colors.cardBorder : '#FED7AA',
                },
              ]}
            >
              {/* Corner Ambient Glow */}
              <View
                style={[styles.ambientOrb, styles.heroOrbAmber, { backgroundColor: '#F59E0B' }]}
              />
              <View
                style={[styles.ambientOrb, styles.heroOrbIndigo, { backgroundColor: '#6366F1' }]}
              />

              <View style={styles.heroRow}>
                {/* Left Content */}
                <View style={styles.heroContentLeft}>
                  <View style={styles.heroTitleRow}>
                    <View style={[styles.heroIconSquircle, { backgroundColor: '#F59E0B' }]}>
                      <NotebookPen size={16} color="#ffffff" />
                    </View>
                    <Text style={[styles.heroTitle, { color: colors.foreground }]}>
                      Homework & Tasks
                    </Text>
                  </View>

                  {/* Status Pills */}
                  <View style={styles.heroChipsRow}>
                    <View
                      style={[
                        styles.heroChip,
                        {
                          backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : '#FFFBEB',
                          borderColor: isDark ? 'rgba(245,158,11,0.3)' : '#FDE68A',
                        },
                      ]}
                    >
                      <Clock size={11} color={isDark ? '#FCD34D' : '#D97706'} />
                      <Text style={[styles.heroChipText, { color: isDark ? '#FCD34D' : '#D97706' }]}>
                        {pendingCount} Pending
                      </Text>
                    </View>

                    {overdueCount > 0 ? (
                      <View
                        style={[
                          styles.heroChip,
                          {
                            backgroundColor: isDark ? 'rgba(244,63,94,0.15)' : '#FFF1F2',
                            borderColor: isDark ? 'rgba(244,63,94,0.3)' : '#FECDD3',
                          },
                        ]}
                      >
                        <AlertCircle size={11} color={isDark ? '#FB7185' : '#E11D48'} />
                        <Text style={[styles.heroChipText, { color: isDark ? '#FB7185' : '#E11D48' }]}>
                          {overdueCount} Overdue
                        </Text>
                      </View>
                    ) : null}

                    <View
                      style={[
                        styles.heroChip,
                        {
                          backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : '#ECFDF5',
                          borderColor: isDark ? 'rgba(16,185,129,0.3)' : '#A7F3D0',
                        },
                      ]}
                    >
                      <CheckCircle2 size={11} color={isDark ? '#6EE7B7' : '#059669'} />
                      <Text style={[styles.heroChipText, { color: isDark ? '#6EE7B7' : '#059669' }]}>
                        {submittedCount} Done
                      </Text>
                    </View>
                  </View>

                  {/* Completion Progress Bar */}
                  <View style={styles.progressContainer}>
                    <View style={styles.progressHeaderRow}>
                      <Text style={[styles.progressLabel, { color: colors.mutedForeground }]}>
                        Overall Completion
                      </Text>
                      <Text
                        style={[
                          styles.progressValue,
                          { color: isDark ? palette.indigo[400] : palette.indigo[600] },
                        ]}
                      >
                        {completionRate}%
                      </Text>
                    </View>
                    <View
                      style={[
                        styles.progressBarBg,
                        { backgroundColor: isDark ? 'rgba(255,255,255,0.08)' : '#F1F5F9' },
                      ]}
                    >
                      <View
                        style={[
                          styles.progressBarFill,
                          {
                            width: `${completionRate}%`,
                            backgroundColor:
                              completionRate === 100
                                ? '#10B981'
                                : completionRate > 50
                                ? '#5B4DF0'
                                : '#F59E0B',
                          },
                        ]}
                      />
                    </View>
                  </View>
                </View>

                {/* Right 3D Vector Artwork */}
                <View style={styles.heroArtworkWrap}>
                  <HomeworkHeroIllustration />
                </View>
              </View>
            </View>

            {/* 2. Search & Batch Filter Controls */}
            <View style={styles.searchRow}>
              <View style={{ flex: 1 }}>
                <Input
                  placeholder="Search homework or subjects..."
                  value={search}
                  onChangeText={setSearch}
                  boxStyle={{ minHeight: 40, height: 40, borderRadius: radius.xl }}
                  left={<Search size={15} color={colors.mutedForeground} />}
                  right={
                    search ? (
                      <Pressable onPress={() => setSearch('')} hitSlop={8} style={{ padding: 4 }}>
                        <X size={14} color={colors.mutedForeground} />
                      </Pressable>
                    ) : undefined
                  }
                />
              </View>

              <Pressable
                onPress={() => setFilterOpen(true)}
                accessibilityRole="button"
                accessibilityLabel="Filter by batch"
                style={({ pressed }) => [
                  styles.filterSliderBtn,
                  {
                    borderColor:
                      batchFilter !== 'all'
                        ? '#F59E0B'
                        : isDark
                        ? colors.cardBorder
                        : palette.slate[200],
                    backgroundColor: batchFilter !== 'all' ? '#F59E0B' : colors.card,
                    opacity: pressed ? 0.8 : 1,
                  },
                ]}
              >
                <SlidersHorizontal
                  size={15}
                  color={batchFilter !== 'all' ? '#ffffff' : colors.foreground}
                />
              </Pressable>
            </View>

            {/* 3. Status Tabs (All, Pending, Overdue, Submitted) */}
            <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap' }}>
              {tabs.map((t) => {
                const isSel = tab === t.v
                return (
                  <Tap
                    key={t.v}
                    onPress={() => setTab(t.v)}
                    style={[
                      styles.filterTabPill,
                      {
                        backgroundColor: isSel
                          ? t.color ?? (isDark ? '#5B4DF0' : palette.slate[900])
                          : colors.card,
                        borderColor: isSel
                          ? t.color ?? (isDark ? '#5B4DF0' : palette.slate[900])
                          : colors.cardBorder,
                      },
                    ]}
                  >
                    <Text
                      style={[
                        styles.filterTabPillText,
                        { color: isSel ? '#ffffff' : colors.foreground, fontWeight: isSel ? '700' : '600' },
                      ]}
                    >
                      {t.label} ({t.count})
                    </Text>
                  </Tap>
                )
              })}
            </View>

            {/* 4. Horizontal One-Tap Subject Filter Chips */}
            {availableSubjects.length > 0 ? (
              <ScrollView
                horizontal
                showsHorizontalScrollIndicator={false}
                contentContainerStyle={{ gap: 6, paddingVertical: 2 }}
              >
                <Pressable
                  onPress={() => setSelectedSubject('all')}
                  style={[
                    styles.subjectChip,
                    {
                      backgroundColor:
                        selectedSubject === 'all'
                          ? isDark
                            ? 'rgba(255,255,255,0.12)'
                            : palette.slate[800]
                          : colors.card,
                      borderColor:
                        selectedSubject === 'all'
                          ? isDark
                            ? 'rgba(255,255,255,0.2)'
                            : palette.slate[800]
                          : colors.cardBorder,
                    },
                  ]}
                >
                  <Text
                    style={[
                      styles.subjectChipText,
                      { color: selectedSubject === 'all' ? '#ffffff' : colors.foreground },
                    ]}
                  >
                    All Subjects
                  </Text>
                </Pressable>

                {availableSubjects.map((sub) => {
                  const isSel = selectedSubject.toLowerCase() === sub.toLowerCase()
                  const st = getSubjectTheme(sub, isDark)
                  return (
                    <Pressable
                      key={sub}
                      onPress={() => setSelectedSubject(isSel ? 'all' : sub)}
                      style={[
                        styles.subjectChip,
                        {
                          backgroundColor: isSel ? st.bg : colors.card,
                          borderColor: isSel ? st.border : colors.cardBorder,
                        },
                      ]}
                    >
                      <View
                        style={[
                          styles.subjectDot,
                          { backgroundColor: isSel ? st.dot : colors.mutedForeground },
                        ]}
                      />
                      <Text
                        style={[
                          styles.subjectChipText,
                          { color: isSel ? st.text : colors.foreground },
                        ]}
                      >
                        {sub}
                      </Text>
                    </Pressable>
                  )
                })}
              </ScrollView>
            ) : null}

            {/* Active Batch Indicator */}
            {activeBatch ? (
              <View
                style={[
                  styles.activeBatchNotice,
                  {
                    backgroundColor: isDark ? 'rgba(245,158,11,0.12)' : '#FFFBEB',
                    borderColor: isDark ? 'rgba(245,158,11,0.28)' : '#FDE68A',
                  },
                ]}
              >
                <Text style={[styles.activeBatchNoticeText, { color: colors.foreground }]}>
                  Filtered by:{' '}
                  <Text style={{ fontWeight: '700' }}>
                    {activeBatch.name} • {activeBatch.subject || 'All Subjects'}
                  </Text>
                </Text>
                <Pressable onPress={() => setBatchFilter('all')} hitSlop={6}>
                  <Text style={styles.resetFilterText}>Reset</Text>
                </Pressable>
              </View>
            ) : null}
          </Reveal>
        }
        ListEmptyComponent={
          loading && !data ? (
            <SkeletonList count={3} lines={3} />
          ) : error && !data ? (
            <ErrorState error={error} onRetry={refetch} />
          ) : (
            <View
              style={[
                styles.emptyStateContainer,
                { borderColor: colors.border, backgroundColor: colors.card },
              ]}
            >
              <View style={[styles.emptyIconWrap, { backgroundColor: colors.surface }]}>
                <BookOpen size={24} color={palette.amber[500]} />
              </View>
              <Text style={[styles.emptyTitle, { color: colors.foreground }]}>
                No homework found
              </Text>
              <Text style={[styles.emptySubtitle, { color: colors.mutedForeground }]}>
                {filteredActive
                  ? 'Try clearing your search terms or subject filters to view other assignments.'
                  : 'You have no homework assigned right now. Great job keeping up!'}
              </Text>
              {filteredActive ? (
                <Button
                  title="Clear All Filters"
                  size="sm"
                  variant="outline"
                  onPress={() => {
                    setSearch('')
                    setBatchFilter('all')
                    setSelectedSubject('all')
                    setTab('all')
                  }}
                  style={{ marginTop: spacing.sm, borderRadius: radius.lg }}
                />
              ) : null}
            </View>
          )
        }
      />

      {/* Submit Homework Bottom Sheet */}
      <Sheet
        visible={!!target}
        onClose={() => !busy && setTarget(null)}
        title="Submit Homework"
        subtitle={target ? `${target.title} • ${target.batch?.name ?? ''}` : undefined}
      >
        <Pressable
          onPress={pick}
          disabled={busy}
          style={[
            styles.dropzone,
            {
              borderColor: file ? '#F59E0B' : colors.inputBorder,
              backgroundColor: isDark ? 'rgba(255,255,255,0.03)' : palette.slate[50],
            },
          ]}
          accessibilityRole="button"
        >
          <View
            style={[
              styles.dropzoneIconWrap,
              { backgroundColor: file ? 'rgba(245,158,11,0.15)' : colors.surface },
            ]}
          >
            <Upload size={22} color={file ? '#D97706' : colors.mutedForeground} />
          </View>
          {file ? (
            <>
              <Text
                style={[styles.dropzoneFileName, { color: colors.foreground }]}
                numberOfLines={2}
              >
                {file.name}
              </Text>
              <Text style={[styles.dropzoneFileSize, { color: colors.mutedForeground }]}>
                {((file.size ?? 0) / (1024 * 1024)).toFixed(2)} MB • Ready to submit
              </Text>
            </>
          ) : (
            <>
              <Text style={[styles.dropzoneTitle, { color: colors.foreground }]}>
                Tap to choose solution file
              </Text>
              <Text style={[styles.dropzoneSubtitle, { color: colors.mutedForeground }]}>
                Allowed: PDF, DOC, DOCX, JPG, JPEG, PNG (max 10MB)
              </Text>
            </>
          )}
        </Pressable>

        <View style={styles.sheetActionsRow}>
          <Button
            title="Cancel"
            variant="outline"
            onPress={() => setTarget(null)}
            disabled={busy}
            style={{ flex: 1, borderRadius: radius.lg }}
          />
          <Button
            title={busy ? 'Uploading...' : 'Confirm Submit'}
            onPress={confirmSubmit}
            disabled={!file}
            loading={busy}
            style={{ flex: 1, backgroundColor: '#F59E0B', borderRadius: radius.lg }}
          />
        </View>
      </Sheet>

      {/* Batch filter sheet */}
      <Sheet
        visible={filterOpen}
        onClose={() => setFilterOpen(false)}
        title="Filter by Batch / Subject"
        subtitle="Select a batch to narrow down your homework view."
      >
        {[
          { id: 'all', label: 'All Batches & Subjects' },
          ...batches.map((b) => ({ id: b.id, label: `${b.name} • ${b.subject || 'All Subjects'}` })),
        ].map((o) => (
          <Pressable
            key={o.id}
            onPress={() => {
              setBatchFilter(o.id)
              setFilterOpen(false)
            }}
            accessibilityRole="menuitem"
            style={[
              styles.option,
              {
                backgroundColor: batchFilter === o.id ? colors.secondary : colors.surface,
                borderColor: colors.cardBorder,
              },
            ]}
          >
            <Text variant={batchFilter === o.id ? 'label' : 'body'}>{o.label}</Text>
          </Pressable>
        ))}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  // Ambient Glow Orbs
  ambientOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  heroOrbAmber: {
    top: -24,
    right: -24,
    width: 90,
    height: 90,
    opacity: 0.12,
  },
  heroOrbIndigo: {
    bottom: -20,
    left: -20,
    width: 80,
    height: 80,
    opacity: 0.1,
  },
  cardGlow: {
    top: -15,
    right: -15,
    width: 60,
    height: 60,
  },

  // Hero Card
  heroCard: {
    position: 'relative',
    overflow: 'hidden',
    borderRadius: radius.xxl,
    borderWidth: 1,
    paddingHorizontal: 16,
    paddingVertical: 14,
  },
  heroRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 12,
  },
  heroContentLeft: {
    flex: 1,
    gap: 8,
  },
  heroTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  heroIconSquircle: {
    width: 28,
    height: 28,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  heroTitle: {
    fontSize: 19,
    fontWeight: '900',
    letterSpacing: -0.4,
  },
  heroChipsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexWrap: 'wrap',
  },
  heroChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  heroChipText: {
    fontSize: 11,
    fontWeight: '700',
  },
  heroArtworkWrap: {
    alignItems: 'center',
    justifyContent: 'center',
    paddingRight: 2,
  },

  // Progress Bar in Hero
  progressContainer: {
    gap: 4,
    marginTop: 2,
  },
  progressHeaderRow: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
  },
  progressLabel: {
    fontSize: 10.5,
    fontWeight: '600',
  },
  progressValue: {
    fontSize: 11,
    fontWeight: '800',
  },
  progressBarBg: {
    height: 5,
    borderRadius: 3,
    overflow: 'hidden',
    width: '100%',
  },
  progressBarFill: {
    height: '100%',
    borderRadius: 3,
  },

  // Search & Filter
  searchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  filterSliderBtn: {
    width: 40,
    height: 40,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },

  // Filter Tabs
  filterTabPill: {
    paddingHorizontal: 12,
    paddingVertical: 5.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  filterTabPillText: {
    fontSize: 11.5,
    fontWeight: '700',
  },

  // Subject Chips
  subjectChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 11,
    paddingVertical: 5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  subjectDot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  subjectChipText: {
    fontSize: 11.5,
    fontWeight: '700',
  },

  // Active Batch Notice
  activeBatchNotice: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  activeBatchNoticeText: {
    fontSize: 11,
  },
  resetFilterText: {
    fontSize: 11,
    fontWeight: '800',
    color: '#D97706',
  },

  // Section Headers
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    marginTop: 4,
    marginBottom: 2,
  },
  sectionHeaderText: {
    fontSize: 11,
    fontWeight: '900',
    letterSpacing: 0.8,
  },
  sectionDivider: {
    flex: 1,
    height: StyleSheet.hairlineWidth,
  },

  // Homework Card
  card: {
    position: 'relative',
    overflow: 'hidden',
    padding: 14,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 6,
  },
  cardHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
  },
  subjectTag: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4.5,
    paddingHorizontal: 7.5,
    paddingVertical: 2.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  subjectTagText: {
    fontSize: 10.5,
    fontWeight: '800',
  },
  typePill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 6.5,
    paddingVertical: 2.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  typePillText: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.4,
  },
  batchSubText: {
    fontSize: 11,
    fontWeight: '500',
  },
  dueBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  dueBadgeText: {
    fontSize: 10.5,
    fontWeight: '700',
  },
  cardTitle: {
    fontSize: 15.5,
    fontWeight: '800',
    letterSpacing: -0.2,
    lineHeight: 20,
  },
  cardDescription: {
    fontSize: 12,
    lineHeight: 17,
  },
  materialChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 4.5,
    borderRadius: radius.md,
    borderWidth: 1,
    alignSelf: 'flex-start',
    marginTop: 2,
  },
  materialChipText: {
    fontSize: 11,
    fontWeight: '700',
  },

  // Submission Box
  submissionBox: {
    marginTop: 4,
    padding: 10,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: 8,
  },
  submissionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
    flexWrap: 'wrap',
  },
  submissionStatusText: {
    fontSize: 11.5,
    fontWeight: '700',
  },
  submissionActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3.5,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  submissionActionText: {
    fontSize: 10.5,
    fontWeight: '700',
  },

  // Graded Section
  gradedBox: {
    gap: 6,
    paddingTop: 4,
    borderTopWidth: StyleSheet.hairlineWidth,
    borderTopColor: 'rgba(16,185,129,0.2)',
  },
  gradeBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    backgroundColor: '#059669',
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.md,
    alignSelf: 'flex-start',
  },
  gradeBadgeText: {
    color: '#ffffff',
    fontSize: 10.5,
    fontWeight: '800',
  },
  feedbackQuote: {
    padding: 8,
    borderRadius: radius.md,
    borderWidth: 1,
    gap: 2,
  },
  feedbackQuoteLabel: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  feedbackQuoteText: {
    fontSize: 11.5,
    fontStyle: 'italic',
    lineHeight: 16,
  },

  // Offline Retry / Discard
  retryBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.md,
  },
  retryBtnText: {
    color: '#ffffff',
    fontSize: 10.5,
    fontWeight: '700',
  },
  discardBtn: {
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  discardBtnText: {
    fontSize: 10.5,
    fontWeight: '700',
  },

  // Primary Action Buttons
  submitPrimaryBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    backgroundColor: '#F59E0B',
    paddingHorizontal: 14,
    paddingVertical: 8.5,
    borderRadius: radius.lg,
    marginTop: 4,
  },
  submitPrimaryBtnText: {
    color: '#ffffff',
    fontSize: 12.5,
    fontWeight: '800',
  },
  selfStudyBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
    paddingVertical: 7.5,
    borderRadius: radius.lg,
    borderWidth: 1,
    marginTop: 4,
  },
  selfStudyBtnText: {
    fontSize: 11.5,
    fontWeight: '700',
  },
  selfStudyActionText: {
    fontSize: 11,
    fontWeight: '800',
  },

  // Empty State
  emptyStateContainer: {
    alignItems: 'center',
    padding: spacing.xl,
    borderRadius: radius.xl,
    borderWidth: 1,
    borderStyle: 'dashed',
    gap: 6,
    marginVertical: spacing.md,
  },
  emptyIconWrap: {
    width: 48,
    height: 48,
    borderRadius: 24,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 2,
  },
  emptyTitle: {
    fontSize: 15,
    fontWeight: '800',
  },
  emptySubtitle: {
    fontSize: 12,
    textAlign: 'center',
    lineHeight: 17,
    maxWidth: 280,
  },

  // Submit Sheet
  dropzone: {
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    padding: spacing.lg,
    borderRadius: radius.xl,
    borderWidth: 2,
    borderStyle: 'dashed',
    minHeight: 120,
  },
  dropzoneIconWrap: {
    width: 44,
    height: 44,
    borderRadius: 22,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 2,
  },
  dropzoneTitle: {
    fontSize: 13.5,
    fontWeight: '700',
  },
  dropzoneSubtitle: {
    fontSize: 11,
    textAlign: 'center',
  },
  dropzoneFileName: {
    fontSize: 13,
    fontWeight: '700',
    textAlign: 'center',
  },
  dropzoneFileSize: {
    fontSize: 11,
  },
  sheetActionsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    marginTop: spacing.md,
  },
  option: {
    minHeight: TOUCH_TARGET,
    justifyContent: 'center',
    paddingHorizontal: spacing.md,
    borderRadius: radius.md,
    borderWidth: 1,
    marginBottom: 6,
  },
})
