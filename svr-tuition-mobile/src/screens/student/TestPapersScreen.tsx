import React, { useMemo, useState } from 'react'
import { Pressable, SectionList, StyleSheet, View } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import Svg, { Circle, Defs, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import {
  ArrowLeft,
  BookOpen,
  Calendar,
  CheckCircle2,
  ChevronRight,
  Clock,
  Download,
  Eye,
  FileSpreadsheet,
  FileText,
  Filter,
  FolderOpen,
  GraduationCap,
  Info,
  Layers,
  Search,
  SlidersHorizontal,
  Sparkles,
  Upload,
  X,
} from 'lucide-react-native'
import { Badge, Button, ErrorState, Input, LoadingState, Reveal, Screen, Sheet, SkeletonList, Tap, Text, useCountUp, useToast } from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { api, ApiError } from '../../lib/api'
import { downloadAndShare, openFile } from '../../lib/files'
import { pickAttachment, uploadFile } from '../../lib/upload'
import { validateFile } from '../../lib/file-validation'
import type { StudentScreenProps } from '../../navigation/types'
import type { Batch, TestPaper, TestSubmission } from '../../types/database'

type Paper = TestPaper & { batch?: Batch; submission?: TestSubmission | null }
type Tab = 'all' | 'pending' | 'submitted'

async function loadPapers(uid: string): Promise<{ testPapers: Paper[]; batches: Batch[] }> {
  const { data: enr, error } = await supabase
    .from('enrollments')
    .select('batch_id')
    .eq('student_id', uid)
    .eq('is_active', true)

  if (error) throw new Error('Unable to load test papers right now.')
  const ids = (enr ?? []).map((e) => e.batch_id)
  const [b, own, byBatch] = await Promise.all([
    ids.length ? supabase.from('batches').select('*').in('id', ids) : Promise.resolve({ data: [] as Batch[] }),
    supabase.from('test_papers').select('*').eq('student_id', uid),
    ids.length ? supabase.from('test_papers').select('*').in('batch_id', ids) : Promise.resolve({ data: [] as TestPaper[] }),
  ])
  const batches = (b.data ?? []) as Batch[]
  const bm = new Map(batches.map((x) => [x.id, x]))
  const seen = new Map<string, TestPaper>()
  for (const p of [...(own.data ?? []), ...(byBatch.data ?? [])]) seen.set(p.id, p)
  const { data: subs } = await supabase.from('test_submissions').select('*').eq('student_id', uid)
  const sm = new Map((subs ?? []).map((s) => [s.test_paper_id, s]))
  const testPapers = [...seen.values()]
    .sort((a, c) => (c.test_date || '').localeCompare(a.test_date || ''))
    .map((p) => ({
      ...p,
      batch: p.batch_id ? bm.get(p.batch_id) : undefined,
      submission: sm.get(p.id) ?? null,
    }))
  return { testPapers, batches }
}

function dateHeader(key: string): string {
  if (key === 'unscheduled') return 'Unscheduled Tests'
  const d = new Date(key)
  const now = new Date()
  const y = new Date(now)
  y.setDate(y.getDate() - 1)
  const f = d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })
  if (d.toDateString() === now.toDateString()) return `Today • ${f}`
  if (d.toDateString() === y.toDateString()) return `Yesterday • ${f}`
  return `${d.toLocaleDateString('en-US', { weekday: 'short' })} • ${f}`
}

/** 3D Realistic Exam Clipboard Vector SVG */
function MiniClipboardSvg() {
  return (
    <Svg width={30} height={30} viewBox="0 0 64 64" fill="none">
      <Defs>
        <LinearGradient id="tcb-base" x1="12" y1="10" x2="52" y2="58" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#6D28D9" />
          <Stop offset="1" stopColor="#4C1D95" />
        </LinearGradient>
        <LinearGradient id="tcb-metal" x1="24" y1="6" x2="40" y2="14" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#E2E8F0" />
          <Stop offset="1" stopColor="#94A3B8" />
        </LinearGradient>
        <LinearGradient id="tcb-stamp" x1="35" y1="35" x2="53" y2="53" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#10B981" />
          <Stop offset="1" stopColor="#059669" />
        </LinearGradient>
      </Defs>

      <Rect x={12} y={10} width={40} height={48} rx={8} fill="url(#tcb-base)" />
      <Rect x={24} y={6} width={16} height={8} rx={3} fill="url(#tcb-metal)" stroke="#94A3B8" strokeWidth={1} />
      <Circle cx={32} cy={10} r={2} fill="#475569" />
      <Rect x={16} y={15} width={32} height={38} rx={4} fill="#FFFFFF" />
      <Rect x={20} y={21} width={12} height={3} rx={1.5} fill="#7C3AED" />
      <Rect x={34} y={21} width={10} height={3} rx={1.5} fill="#C4B5FD" />
      <Circle cx={23} cy={29} r={2.5} fill="#10B981" />
      <Rect x={28} y={28} width={16} height={2} rx={1} fill="#94A3B8" />
      <Circle cx={23} cy={36} r={2.5} fill="#10B981" />
      <Rect x={28} y={35} width={14} height={2} rx={1} fill="#94A3B8" />
      <Circle cx={44} cy={44} r={8.5} fill="url(#tcb-stamp)" />
      <Path d="M41 44 L43.5 46.5 L47.5 42.5" stroke="#FFFFFF" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" />
    </Svg>
  )
}

export default function TestPapersScreen({ navigation }: StudentScreenProps<'StudentTestPapers'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(
    () => loadPapers(uid),
    { cacheKey: `student-test-papers:${uid}`, deps: [uid] }
  )

  const [tab, setTab] = useState<Tab>('all')
  const [search, setSearch] = useState('')
  const [batchFilter, setBatchFilter] = useState<'all' | 'personal' | string>('all')
  const [filterOpen, setFilterOpen] = useState(false)
  const [detail, setDetail] = useState<Paper | null>(null)
  const [uploadingId, setUploadingId] = useState<string | null>(null)

  const papers = data?.testPapers ?? []
  const batches = data?.batches ?? []
  const isPending = (p: Paper) => p.test_type !== 'tuition' && !p.submission
  const pendingCount = papers.filter(isPending).length
  const submittedCount = papers.filter((p) => !!p.submission).length
  const hasPersonal = papers.some((p) => !p.batch_id)

  const sections = useMemo(() => {
    const q = search.trim().toLowerCase()
    const list = papers.filter((p) => {
      if (batchFilter === 'personal' ? !!p.batch_id : batchFilter !== 'all' && p.batch_id !== batchFilter) return false
      if (q && ![p.title, p.description, p.batch?.name, p.batch?.subject].some((v) => (v || '').toLowerCase().includes(q))) return false
      if (tab === 'pending') return isPending(p)
      if (tab === 'submitted') return !!p.submission
      return true
    })
    const groups: Record<string, Paper[]> = {}
    for (const p of list) (groups[p.test_date || 'unscheduled'] ??= []).push(p)
    return Object.keys(groups)
      .sort((a, b) => (a === 'unscheduled' ? 1 : b === 'unscheduled' ? -1 : b.localeCompare(a)))
      .map((k) => ({ title: dateHeader(k), data: groups[k] }))
  }, [papers, search, batchFilter, tab])

  const downloadPaper = (p: Paper) =>
    downloadAndShare(`/api/test-papers/${p.id}/view?mode=download`, `${p.title}.pdf`).catch((e) =>
      toast.error(e instanceof Error ? e.message : 'Unable to download paper')
    )

  const viewSubmission = (p: Paper) =>
    p.submission &&
    openFile(`/api/test-submissions/${p.submission.id}/view`).catch((e) =>
      toast.error(e instanceof Error ? e.message : 'Unable to open submission')
    )

  const uploadSheet = async (p: Paper) => {
    if (p.test_type === 'tuition') {
      toast.error('This is an in-class tuition test. Submission is evaluated physically.')
      return
    }
    const file = await pickAttachment({ documentExtensions: ['pdf', 'jpg', 'jpeg', 'png'] })
    if (!file) return
    const v = validateFile(file, 'test_submission')
    if (!v.valid) {
      toast.error(v.error || 'Invalid file')
      return
    }
    setUploadingId(p.id)
    try {
      const { data: prof } = await supabase.from('profiles').select('full_name').eq('id', uid).single()
      const studentName = prof?.full_name || 'Student'
      const up = await uploadFile(file, 'test_submission', `${p.title}/${studentName}`)
      const res = await api<{ data: { id: string } }>('/api/student/test-submissions/submit', {
        method: 'POST',
        body: { testPaperId: p.id, fileUrl: up.url, fileName: up.fileName || file.name },
      })
      api('/api/test-submissions/notify', {
        method: 'POST',
        body: { testPaperId: p.id, testPaperTitle: p.title, studentName, submissionId: res?.data?.id },
      }).catch(() => {})
      toast.success('Answer sheet submitted successfully!')
      setDetail(null)
      await refetch()
    } catch (e) {
      toast.error(e instanceof ApiError || e instanceof Error ? e.message : 'Failed to submit answer sheet')
    } finally {
      setUploadingId(null)
    }
  }

  const tabs: { v: Tab; label: string; count: number; color: string }[] = [
    { v: 'all', label: 'All Tests', count: papers.length, color: palette.slate[900] },
    { v: 'pending', label: 'Pending Sheets', count: pendingCount, color: palette.amber[600] },
    { v: 'submitted', label: 'Submitted', count: submittedCount, color: palette.emerald[600] },
  ]

  const renderPaper = ({ item: p }: { item: Paper }) => {
    const tuition = p.test_type === 'tuition'
    const busy = uploadingId === p.id
    return (
      <View
        style={[
          styles.paperCard,
          shadow.card,
          {
            backgroundColor: colors.card,
            borderColor: isDark ? colors.cardBorder : palette.slate[200],
          },
        ]}
      >
        {/* Ambient Corner Glow */}
        <View
          style={[
            styles.ambientOrb,
            styles.paperCardGlow,
            { backgroundColor: tuition ? palette.amber[500] : palette.purple[500], opacity: isDark ? 0.12 : 0.06 },
          ]}
          pointerEvents="none"
        />

        {/* 1. Header Badges Row */}
        <View style={styles.cardHeaderRow}>
          <View style={styles.badgeWrap}>
            {/* Subject Pill */}
            <View
              style={[
                styles.subjectBadge,
                {
                  backgroundColor: isDark ? 'rgba(99,102,241,0.18)' : palette.indigo[50],
                  borderColor: isDark ? 'rgba(99,102,241,0.35)' : palette.indigo[200],
                },
              ]}
            >
              <BookOpen size={11} color={palette.indigo[isDark ? 400 : 700]} />
              <Text style={[styles.subjectBadgeText, { color: palette.indigo[isDark ? 300 : 700] }]}>
                {p.batch?.subject || 'General'}
              </Text>
            </View>

            {/* Batch Pill */}
            <View
              style={[
                styles.batchPill,
                {
                  backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                  borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                },
              ]}
            >
              <Text style={[styles.batchPillText, { color: colors.foreground }]} numberOfLines={1}>
                {p.batch?.name || 'Assigned Test'}
              </Text>
            </View>

            {/* Test Type Tag */}
            <View
              style={[
                styles.typeTag,
                {
                  backgroundColor: tuition
                    ? isDark ? 'rgba(245,158,11,0.14)' : '#fffbeb'
                    : isDark ? 'rgba(59,130,246,0.14)' : '#eff6ff',
                  borderColor: tuition
                    ? isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200]
                    : isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                },
              ]}
            >
              <Text
                style={[
                  styles.typeTagText,
                  { color: tuition ? palette.amber[isDark ? 400 : 700] : palette.blue[isDark ? 400 : 700] },
                ]}
              >
                {tuition ? 'In-Class Test' : 'Home Exam'}
              </Text>
            </View>
          </View>

          {/* Info Action Button */}
          <Pressable
            onPress={() => setDetail(p)}
            hitSlop={8}
            accessibilityLabel="Paper Details"
            style={[
              styles.infoBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
          >
            <Info size={16} color={colors.mutedForeground} />
          </Pressable>
        </View>

        {/* 2. Test Title & Description */}
        <View style={{ gap: 3 }}>
          <Text style={[styles.paperTitle, { color: colors.foreground }]} numberOfLines={2}>
            {p.title}
          </Text>
          {p.description ? (
            <Text variant="caption" tone="muted" numberOfLines={2}>
              {p.description}
            </Text>
          ) : null}
        </View>

        {/* 3. High-End Dual Action Cells */}
        <View style={styles.dualCellRow}>
          {/* Cell 1: Question Paper */}
          <View
            style={[
              styles.actionCell,
              shadow.card,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.03)' : palette.slate[50],
                borderColor: isDark ? colors.cardBorder : palette.slate[200],
              },
            ]}
          >
            <View style={styles.cellHead}>
              <View
                style={[
                  styles.cellIconBox,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : palette.indigo[50],
                    borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
                  },
                ]}
              >
                <FileText size={16} color={palette.indigo[isDark ? 400 : 600]} />
              </View>
              <View style={{ flex: 1, minWidth: 0 }}>
                <Text style={styles.cellCaption}>QUESTION PAPER</Text>
                <Text style={[styles.cellStatus, { color: colors.foreground }]} numberOfLines={1}>
                  {p.file_url ? 'PDF Ready' : 'Pending Upload'}
                </Text>
              </View>
            </View>

            <Button
              title={p.file_url ? 'Get Paper' : 'Unavailable'}
              size="sm"
              variant="outline"
              disabled={!p.file_url}
              onPress={() => downloadPaper(p)}
              icon={<Download size={13} color={colors.foreground} />}
            />
          </View>

          {/* Cell 2: Answer Sheet */}
          <View
            style={[
              styles.actionCell,
              shadow.card,
              {
                backgroundColor: tuition
                  ? isDark ? 'rgba(245,158,11,0.1)' : '#fefce8'
                  : p.submission
                  ? isDark ? 'rgba(16,185,129,0.1)' : '#f0fdf4'
                  : isDark ? 'rgba(99,102,241,0.1)' : '#f5f7ff',
                borderColor: tuition
                  ? isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200]
                  : p.submission
                  ? isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200]
                  : isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
              },
            ]}
          >
            <View style={styles.cellHead}>
              <View
                style={[
                  styles.cellIconBox,
                  {
                    backgroundColor: tuition
                      ? isDark ? 'rgba(245,158,11,0.2)' : palette.amber[100]
                      : p.submission
                      ? isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100]
                      : isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100],
                    borderColor: tuition
                      ? palette.amber[300]
                      : p.submission
                      ? palette.emerald[300]
                      : palette.indigo[300],
                  },
                ]}
              >
                {tuition ? (
                  <GraduationCap size={16} color={palette.amber[isDark ? 400 : 700]} />
                ) : p.submission ? (
                  <CheckCircle2 size={16} color={palette.emerald[isDark ? 400 : 700]} />
                ) : (
                  <Clock size={16} color={palette.indigo[isDark ? 400 : 700]} />
                )}
              </View>

              <View style={{ flex: 1, minWidth: 0 }}>
                <Text
                  style={[
                    styles.cellCaption,
                    {
                      color: tuition
                        ? palette.amber[isDark ? 400 : 700]
                        : p.submission
                        ? palette.emerald[isDark ? 400 : 700]
                        : palette.indigo[isDark ? 400 : 700],
                    },
                  ]}
                >
                  ANSWER SHEET
                </Text>
                <Text
                  style={[
                    styles.cellStatus,
                    {
                      color: tuition
                        ? palette.amber[isDark ? 400 : 700]
                        : p.submission
                        ? palette.emerald[isDark ? 400 : 700]
                        : palette.indigo[isDark ? 400 : 700],
                    },
                  ]}
                  numberOfLines={1}
                >
                  {tuition ? 'Physical Review' : p.submission ? (p.submission.grade ? `Grade: ${p.submission.grade}` : 'Submitted') : 'Not Submitted'}
                </Text>
              </View>
            </View>

            {tuition ? (
              <View
                style={[
                  styles.physicalTag,
                  {
                    backgroundColor: isDark ? 'rgba(245,158,11,0.2)' : palette.amber[100],
                  },
                ]}
              >
                <Text style={[styles.physicalTagText, { color: palette.amber[isDark ? 300 : 800] }]}>
                  In-Class Evaluation
                </Text>
              </View>
            ) : p.submission ? (
              <Button
                title="View Sheet"
                size="sm"
                variant="outline"
                onPress={() => viewSubmission(p)}
                icon={<Eye size={13} color={colors.foreground} />}
              />
            ) : (
              <Button
                title={busy ? 'Saving...' : 'Upload'}
                size="sm"
                loading={busy}
                onPress={() => uploadSheet(p)}
                icon={<Upload size={13} color={palette.white} />}
                style={{ backgroundColor: palette.indigo[600] }}
              />
            )}
          </View>
        </View>
      </View>
    )
  }

  const activeBatch = batches.find((b) => b.id === batchFilter)

  const pull = usePullRefresh(refresh, refreshing)
  return (
    <Screen scroll={false} padded={false}>
      <SectionList
        sections={sections}
        keyExtractor={(p) => p.id}
        renderItem={renderPaper}
        {...listPerf}
        stickySectionHeadersEnabled={false}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.md }}
        keyboardShouldPersistTaps="handled"
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        renderSectionHeader={({ section }) => (
          <View style={styles.sectionHeaderRow}>
            <View
              style={[
                styles.dateBadge,
                {
                  backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                  borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                },
              ]}
            >
              <Calendar size={11} color={colors.mutedForeground} />
              <Text style={[styles.dateBadgeText, { color: colors.mutedForeground }]}>
                {section.title}
              </Text>
            </View>
            <View style={[styles.dateLine, { backgroundColor: isDark ? 'rgba(255,255,255,0.08)' : palette.slate[200] }]} />
          </View>
        )}
        ListHeaderComponent={
          <View style={{ gap: spacing.md }}>
            {/* Top Navigation Row */}
            <View style={styles.topNavRow}>
              <Pressable
                onPress={() => navigation.navigate('StudentTabs', { screen: 'StudentPapers' })}
                style={[styles.navPill, { backgroundColor: colors.card, borderColor: isDark ? colors.cardBorder : palette.slate[200] }]}
                accessibilityRole="button"
              >
                <ArrowLeft size={14} color={colors.foreground} />
                <Text style={[styles.navPillText, { color: colors.foreground }]}>
                  Papers Hub
                </Text>
              </Pressable>

              {/* Segmented Switcher */}
              <View
                style={[
                  styles.segmentedBox,
                  {
                    backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                  },
                ]}
              >
                <Pressable
                  onPress={() => navigation.replace('StudentQuestionPapers')}
                  style={styles.segmentedInactiveItem}
                  accessibilityRole="button"
                >
                  <FolderOpen size={13} color={colors.mutedForeground} />
                  <Text style={[styles.segmentedInactiveText, { color: colors.mutedForeground }]}>
                    Question Papers
                  </Text>
                </Pressable>

                <View
                  style={[
                    styles.segmentedActiveItem,
                    shadow.card,
                    {
                      backgroundColor: colors.card,
                      borderColor: isDark ? 'rgba(147,51,234,0.3)' : palette.purple[200],
                    },
                  ]}
                >
                  <Layers size={13} color={palette.purple[isDark ? 400 : 600]} />
                  <Text style={[styles.segmentedActiveText, { color: palette.purple[isDark ? 400 : 600] }]}>
                    Test Papers
                  </Text>
                </View>
              </View>
            </View>

            {/* Futuristic Glowing Ambient Header Card with 3 Quick Metrics */}
            <View
              style={[
                styles.heroCard,
                shadow.card,
                {
                  backgroundColor: isDark ? 'rgba(30,27,75,0.45)' : '#faf8ff',
                  borderColor: isDark ? 'rgba(147,51,234,0.25)' : palette.purple[200],
                },
              ]}
            >
              <View
                style={[
                  styles.ambientOrb,
                  styles.heroOrbRight,
                  { backgroundColor: palette.purple[500], opacity: isDark ? 0.16 : 0.1 },
                ]}
                pointerEvents="none"
              />
              <View
                style={[
                  styles.ambientOrb,
                  styles.heroOrbLeft,
                  { backgroundColor: palette.indigo[500], opacity: isDark ? 0.12 : 0.08 },
                ]}
                pointerEvents="none"
              />

              <View style={styles.heroRow}>
                {/* 3D Vector Exam Clipboard Icon Box */}
                <View
                  style={[
                    styles.heroIconSquircle,
                    shadow.card,
                    {
                      backgroundColor: isDark ? 'rgba(147,51,234,0.16)' : '#faf5ff',
                      borderColor: isDark ? 'rgba(147,51,234,0.35)' : palette.purple[200],
                    },
                  ]}
                >
                  <MiniClipboardSvg />
                </View>

                <View style={{ flex: 1, gap: 2 }}>
                  <Text style={[styles.heroHeading, { color: colors.foreground }]}>
                    Exam & Test Papers
                  </Text>
                  <Text variant="caption" tone="muted">
                    Download papers, submit answer sheets & check grades
                  </Text>
                </View>
              </View>

              {/* 3 Elevated Metric Stat Tiles */}
              <View style={styles.metricRow}>
                {/* Total Tests */}
                <View
                  style={[
                    styles.metricTile,
                    shadow.card,
                    {
                      backgroundColor: isDark ? 'rgba(99,102,241,0.12)' : '#f5f7ff',
                      borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
                    },
                  ]}
                >
                  <Text style={[styles.metricCaption, { color: palette.indigo[isDark ? 300 : 700] }]}>
                    TOTAL TESTS
                  </Text>
                  <Text style={[styles.metricNumber, { color: palette.indigo[isDark ? 400 : 700] }]}>
                    {papers.length}
                  </Text>
                </View>

                {/* Pending Sheets */}
                <View
                  style={[
                    styles.metricTile,
                    shadow.card,
                    {
                      backgroundColor: pendingCount > 0
                        ? isDark ? 'rgba(245,158,11,0.14)' : '#fffbeb'
                        : isDark ? 'rgba(255,255,255,0.04)' : palette.white,
                      borderColor: pendingCount > 0
                        ? isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200]
                        : isDark ? colors.cardBorder : palette.slate[200],
                    },
                  ]}
                >
                  <View style={styles.metricHead}>
                    {pendingCount > 0 && <View style={styles.pulsingWarningDot} />}
                    <Text
                      style={[
                        styles.metricCaption,
                        {
                          color: pendingCount > 0
                            ? palette.amber[isDark ? 400 : 700]
                            : colors.mutedForeground,
                        },
                      ]}
                    >
                      PENDING
                    </Text>
                  </View>
                  <Text
                    style={[
                      styles.metricNumber,
                      {
                        color: pendingCount > 0
                          ? palette.amber[isDark ? 400 : 700]
                          : colors.foreground,
                      },
                    ]}
                  >
                    {pendingCount}
                  </Text>
                </View>

                {/* Submitted */}
                <View
                  style={[
                    styles.metricTile,
                    shadow.card,
                    {
                      backgroundColor: isDark ? 'rgba(16,185,129,0.12)' : '#f0fdf4',
                      borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                    },
                  ]}
                >
                  <Text style={[styles.metricCaption, { color: palette.emerald[isDark ? 400 : 700] }]}>
                    SUBMITTED
                  </Text>
                  <Text style={[styles.metricNumber, { color: palette.emerald[isDark ? 400 : 700] }]}>
                    {submittedCount}
                  </Text>
                </View>
              </View>
            </View>

            {/* Search & Batch Filter Toolbar */}
            <View style={styles.searchRow}>
              <View style={{ flex: 1 }}>
                <Input
                  placeholder="Search by subject, title or batch..."
                  value={search}
                  onChangeText={setSearch}
                  left={<Search size={17} color={colors.mutedForeground} />}
                  right={
                    search ? (
                      <Pressable onPress={() => setSearch('')} hitSlop={8} accessibilityLabel="Clear search">
                        <X size={16} color={colors.mutedForeground} />
                      </Pressable>
                    ) : undefined
                  }
                />
              </View>

              <Pressable
                onPress={() => setFilterOpen(true)}
                accessibilityRole="button"
                accessibilityLabel="Filter by batch"
                style={[
                  styles.filterBtn,
                  shadow.card,
                  {
                    backgroundColor: batchFilter !== 'all' ? palette.indigo[600] : colors.card,
                    borderColor: batchFilter !== 'all' ? palette.indigo[600] : isDark ? colors.cardBorder : palette.slate[200],
                  },
                ]}
              >
                <SlidersHorizontal size={17} color={batchFilter !== 'all' ? palette.white : colors.mutedForeground} />
              </Pressable>
            </View>

            {/* Status Tabs Row */}
            <View style={styles.tabRow}>
              {tabs.map((t) => {
                const selected = tab === t.v
                return (
                  <Tap
                    key={t.v}
                    onPress={() => setTab(t.v)}
                    accessibilityRole="tab"
                    accessibilityState={{ selected }}
                    style={[
                      styles.filterTab,
                      selected && shadow.card,
                      {
                        backgroundColor: selected
                          ? t.color
                          : isDark
                          ? 'rgba(255,255,255,0.06)'
                          : palette.slate[100],
                        borderColor: selected
                          ? t.color
                          : isDark
                          ? 'rgba(255,255,255,0.1)'
                          : palette.slate[200],
                      },
                    ]}
                  >
                    <Text
                      style={[
                        styles.filterTabText,
                        {
                          color: selected
                            ? palette.white
                            : isDark
                            ? palette.slate[300]
                            : palette.slate[700],
                          fontWeight: selected ? '800' : '600',
                        },
                      ]}
                    >
                      {t.label}
                    </Text>
                    <View
                      style={[
                        styles.filterTabCount,
                        {
                          backgroundColor: selected
                            ? 'rgba(255,255,255,0.22)'
                            : isDark
                            ? 'rgba(255,255,255,0.1)'
                            : palette.slate[200],
                        },
                      ]}
                    >
                      <Text
                        style={[
                          styles.filterTabCountText,
                          {
                            color: selected
                              ? palette.white
                              : isDark
                              ? palette.slate[300]
                              : palette.slate[600],
                          },
                        ]}
                      >
                        {t.count}
                      </Text>
                    </View>
                  </Tap>
                )
              })}

              {batchFilter !== 'all' ? (
                <Tap
                  onPress={() => setBatchFilter('all')}
                  style={styles.clearFilterBtn}
                  accessibilityRole="button"
                >
                  <Text style={[styles.clearFilterText, { color: palette.indigo[isDark ? 400 : 600] }]}>
                    Clear Filter
                  </Text>
                  <X size={12} color={palette.indigo[isDark ? 400 : 600]} />
                </Tap>
              ) : null}
            </View>

            {activeBatch || batchFilter === 'personal' ? (
              <View style={styles.activeFilterNotice}>
                <Text variant="small" tone="muted">
                  Filtered by:{' '}
                  <Text variant="small" style={{ fontWeight: '800', color: colors.foreground }}>
                    {batchFilter === 'personal' ? 'Personal Tests' : `${activeBatch!.name} • ${activeBatch!.subject}`}
                  </Text>
                </Text>
              </View>
            ) : null}
          </View>
        }
        ListEmptyComponent={
          loading && !data ? (
            <SkeletonList count={3} lines={2} />
          ) : error && !data ? (
            <ErrorState error={error} onRetry={refetch} />
          ) : (
            <View style={[styles.emptyCard, { borderColor: isDark ? colors.border : palette.slate[200], backgroundColor: colors.card }]}>
              <View style={[styles.emptyIconBox, { backgroundColor: isDark ? 'rgba(147,51,234,0.15)' : palette.purple[50] }]}>
                <FileSpreadsheet size={28} color={palette.purple[600]} />
              </View>
              <Text style={[styles.emptyTitle, { color: colors.foreground }]}>No test papers found</Text>
              <Text variant="caption" tone="muted" style={{ textAlign: 'center', maxWidth: 260 }}>
                {tab === 'pending'
                  ? 'All pending answer sheets have been submitted! 🎉'
                  : 'No test papers found matching your search or filters.'}
              </Text>
            </View>
          )
        }
      />

      {/* Batch Filter Bottom Sheet */}
      <Sheet
        visible={filterOpen}
        onClose={() => setFilterOpen(false)}
        title="Filter by Batch"
        subtitle="Filter test papers by your assigned batches."
      >
        <View style={{ gap: spacing.sm, paddingVertical: spacing.xs }}>
          {[
            { id: 'all', label: 'All Test Papers', sub: 'Show all tests' },
            ...(hasPersonal ? [{ id: 'personal', label: 'Personal Tests', sub: 'Tests assigned specifically to you' }] : []),
            ...batches.map((b) => ({ id: b.id, label: b.name, sub: b.subject })),
          ].map((o) => {
            const selected = batchFilter === o.id
            return (
              <Pressable
                key={o.id}
                onPress={() => {
                  setBatchFilter(o.id)
                  setFilterOpen(false)
                }}
                accessibilityRole="menuitem"
                style={[
                  styles.sheetOption,
                  {
                    backgroundColor: selected
                      ? isDark ? 'rgba(99,102,241,0.18)' : palette.indigo[50]
                      : colors.surface,
                    borderColor: selected
                      ? palette.indigo[500]
                      : colors.cardBorder,
                  },
                ]}
              >
                <View style={{ flex: 1, gap: 2 }}>
                  <Text
                    style={[
                      styles.sheetOptionTitle,
                      { color: selected ? palette.indigo[isDark ? 300 : 700] : colors.foreground },
                    ]}
                  >
                    {o.label}
                  </Text>
                  {o.sub ? (
                    <Text variant="small" tone="muted">
                      {o.sub}
                    </Text>
                  ) : null}
                </View>
                {selected && <CheckCircle2 size={18} color={palette.indigo[600]} />}
              </Pressable>
            )
          })}
        </View>
      </Sheet>

      {/* Test Paper Details Bottom Sheet */}
      <Sheet
        visible={!!detail}
        onClose={() => setDetail(null)}
        title="Test Paper Details"
        subtitle="Review full exam instructions & grading status."
        footer={
          detail ? (
            <View style={[styles.row, { width: '100%', gap: spacing.sm }]}>
              <Button
                title="Close"
                variant="outline"
                onPress={() => setDetail(null)}
                style={{ flex: 1 }}
              />
              {detail.file_url ? (
                <Button
                  title="Download Paper"
                  onPress={() => {
                    downloadPaper(detail)
                    setDetail(null)
                  }}
                  style={{ flex: 1, backgroundColor: palette.indigo[600] }}
                  icon={<Download size={14} color={palette.white} />}
                />
              ) : null}
            </View>
          ) : null
        }
      >
        {detail ? (
          <View style={{ gap: spacing.md, paddingVertical: spacing.xs }}>
            <View style={{ gap: 4 }}>
              <View style={styles.badgeWrap}>
                <Badge label={detail.batch?.subject || 'General'} tone="primary" />
                <Badge label={detail.test_type === 'tuition' ? 'In-Class Test' : 'Home Exam'} tone={detail.test_type === 'tuition' ? 'warning' : 'info'} />
              </View>
              <Text style={[styles.detailTitle, { color: colors.foreground }]}>{detail.title}</Text>
              <Text variant="caption" tone="muted">
                Scheduled:{' '}
                {detail.test_date
                  ? new Date(detail.test_date).toLocaleDateString('en-US', {
                      weekday: 'long',
                      month: 'long',
                      day: 'numeric',
                      year: 'numeric',
                    })
                  : 'Unscheduled'}
              </Text>
            </View>

            <View style={{ gap: 4 }}>
              <Text variant="label" style={{ fontWeight: '800' }}>Instructions & Topics</Text>
              <Text variant="body" tone="muted" style={{ lineHeight: 20 }}>
                {detail.description || 'No instructions provided.'}
              </Text>
            </View>

            {detail.submission ? (
              <View
                style={[
                  styles.submittedBox,
                  {
                    backgroundColor: isDark ? 'rgba(16,185,129,0.12)' : '#f0fdf4',
                    borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                  },
                ]}
              >
                <View style={styles.row}>
                  <CheckCircle2 size={16} color={palette.emerald[600]} />
                  <Text variant="label" style={{ color: palette.emerald[isDark ? 400 : 700], fontWeight: '800' }}>
                    Answer Sheet Submitted
                  </Text>
                </View>
                {detail.submission.grade ? (
                  <View style={styles.row}>
                    <Badge label={`Grade: ${detail.submission.grade}`} tone="success" />
                  </View>
                ) : null}
                <Text variant="caption" tone="muted">
                  File: {detail.submission.file_name || 'Submitted'}
                </Text>
                <Text variant="caption" tone="muted">
                  Uploaded: {new Date(detail.submission.submitted_at).toLocaleString()}
                </Text>
              </View>
            ) : detail.test_type !== 'tuition' ? (
              <View
                style={[
                  styles.submittedBox,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.12)' : '#f5f7ff',
                    borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
                  },
                ]}
              >
                <Text variant="caption" style={{ color: palette.indigo[isDark ? 300 : 700], fontWeight: '700' }}>
                  Answer sheet not submitted yet
                </Text>
                <Button
                  title={uploadingId === detail.id ? 'Saving...' : 'Upload Answer Sheet'}
                  size="sm"
                  loading={uploadingId === detail.id}
                  onPress={() => uploadSheet(detail)}
                  icon={<Upload size={14} color={palette.white} />}
                  style={{ backgroundColor: palette.indigo[600] }}
                />
              </View>
            ) : null}
          </View>
        ) : null}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  topNavRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
    marginBottom: spacing.xs,
  },
  navPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 12,
    paddingVertical: 7,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  navPillText: {
    fontSize: 12,
    fontWeight: '800',
  },
  segmentedBox: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: 3,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 2,
  },
  segmentedActiveItem: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 5,
    borderRadius: radius.lg,
    borderWidth: 1,
  },
  segmentedActiveText: {
    fontSize: 11,
    fontWeight: '800',
  },
  segmentedInactiveItem: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 9,
    paddingVertical: 5,
  },
  segmentedInactiveText: {
    fontSize: 11,
    fontWeight: '600',
  },
  heroCard: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
    marginBottom: spacing.xs,
  },
  ambientOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  heroOrbRight: {
    top: -20,
    right: -20,
    width: 140,
    height: 140,
  },
  heroOrbLeft: {
    bottom: -20,
    left: -20,
    width: 120,
    height: 120,
  },
  heroRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    zIndex: 1,
  },
  heroIconSquircle: {
    width: 50,
    height: 50,
    borderRadius: 16,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  heroHeading: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.3,
  },
  metricRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    marginTop: spacing.md,
    zIndex: 1,
  },
  metricTile: {
    flex: 1,
    paddingHorizontal: spacing.sm,
    paddingVertical: 10,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  metricHead: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
  },
  pulsingWarningDot: {
    width: 5,
    height: 5,
    borderRadius: 2.5,
    backgroundColor: palette.amber[500],
  },
  metricCaption: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.6,
  },
  metricNumber: {
    fontSize: 20,
    fontWeight: '900',
    letterSpacing: -0.4,
    marginTop: 2,
  },
  searchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
  },
  filterBtn: {
    width: TOUCH_TARGET,
    height: TOUCH_TARGET,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  tabRow: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
    gap: 6,
  },
  filterTab: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 12,
    paddingVertical: 6.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  filterTabText: {
    fontSize: 12,
  },
  filterTabCount: {
    paddingHorizontal: 5,
    paddingVertical: 1,
    borderRadius: radius.full,
  },
  filterTabCountText: {
    fontSize: 10,
    fontWeight: '800',
  },
  clearFilterBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 5,
    marginLeft: 'auto',
  },
  clearFilterText: {
    fontSize: 11,
    fontWeight: '800',
  },
  activeFilterNotice: {
    paddingHorizontal: 2,
  },
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    marginTop: spacing.xs,
  },
  dateBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  dateBadgeText: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 0.5,
    textTransform: 'uppercase',
  },
  dateLine: {
    flex: 1,
    height: StyleSheet.hairlineWidth,
  },
  paperCard: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
    gap: spacing.sm,
  },
  paperCardGlow: {
    top: -20,
    right: -20,
    width: 120,
    height: 120,
  },
  cardHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  badgeWrap: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
    gap: 6,
    flex: 1,
  },
  subjectBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  subjectBadgeText: {
    fontSize: 11,
    fontWeight: '800',
  },
  batchPill: {
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.md,
    borderWidth: 1,
    maxWidth: 140,
  },
  batchPillText: {
    fontSize: 10,
    fontWeight: '600',
  },
  typeTag: {
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  typeTagText: {
    fontSize: 10,
    fontWeight: '800',
  },
  infoBtn: {
    width: 32,
    height: 32,
    borderRadius: 10,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  paperTitle: {
    fontSize: 16,
    fontWeight: '900',
    letterSpacing: -0.2,
  },
  dualCellRow: {
    flexDirection: 'row',
    alignItems: 'stretch',
    gap: spacing.sm,
    marginTop: 2,
  },
  actionCell: {
    flex: 1,
    padding: spacing.sm + 2,
    borderRadius: radius.xl,
    borderWidth: 1,
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  cellHead: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.xs + 2,
  },
  cellIconBox: {
    width: 32,
    height: 32,
    borderRadius: 10,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  cellCaption: {
    fontSize: 8,
    fontWeight: '800',
    color: palette.slate[400],
    letterSpacing: 0.5,
  },
  cellStatus: {
    fontSize: 11,
    fontWeight: '800',
    marginTop: 1,
  },
  physicalTag: {
    paddingHorizontal: 8,
    paddingVertical: 6,
    borderRadius: radius.md,
    alignItems: 'center',
    justifyContent: 'center',
  },
  physicalTagText: {
    fontSize: 10,
    fontWeight: '800',
  },
  emptyCard: {
    alignItems: 'center',
    padding: spacing.xxl,
    borderRadius: radius.xxl,
    borderWidth: 1,
    borderStyle: 'dashed',
    gap: spacing.sm,
  },
  emptyIconBox: {
    width: 56,
    height: 56,
    borderRadius: 18,
    alignItems: 'center',
    justifyContent: 'center',
  },
  emptyTitle: {
    fontSize: 16,
    fontWeight: '900',
  },
  sheetOption: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  sheetOptionTitle: {
    fontSize: 14,
    fontWeight: '800',
  },
  detailTitle: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.3,
  },
  submittedBox: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 6,
  },
})
