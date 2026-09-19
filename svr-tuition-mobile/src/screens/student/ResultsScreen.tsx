import React, { useMemo, useState } from 'react'
import { Pressable, ScrollView, SectionList, StyleSheet, View } from 'react-native'
import Svg, { Circle, Defs, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import {
  Atom,
  Award,
  BookOpen,
  Calendar,
  Calculator,
  CheckCircle2,
  ChevronRight,
  ClipboardCheck,
  Code,
  Download,
  ExternalLink,
  Eye,
  FileImage,
  FileText,
  FlaskConical,
  Globe,
  GraduationCap,
  Languages,
  ListChecks,
  MessageSquare,
  Percent,
  School,
  Search,
  Sparkles,
  Star,
  TrendingDown,
  TrendingUp,
  X,
} from 'lucide-react-native'
import { Badge, Button, EmptyState, ErrorState, Input, LoadingState, Reveal, Screen, Sheet, SkeletonList, Tap, Text, useCountUp, useToast, type BadgeTone } from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { openExternal } from '../../lib/files'
import type { StudentTabProps } from '../../navigation/types'

type Category = 'tuition' | 'school' | 'test' | 'homework' | 'quiz'
type ResultItem = {
  id: string
  category: Category
  source: 'exam' | 'test' | 'homework'
  title: string
  date: string | null
  batchName: string | null
  remarks: string | null
  score: number | null
  totalMarks: number | null
  percentage: number | null
  rawGrade: string | null
  marksheetUrl?: string | null
  marksheetFileName?: string | null
  marksheetPhotos?: { url: string; name?: string }[] | null
}

type ExamStats = {
  totalExams: number
  averageScore: number
  highestScore: number
  lowestScore: number
  passCount: number
  failCount: number
  numericResultCount: number
  recentTrend: number | null
}

export function parseGradeValue(grade: string | null | undefined): { score: number; total: number; percentage: number } | null {
  const t = (grade ?? '').trim()
  if (!t) return null
  const frac = t.match(/^(\d{1,3})\s*\/\s*(\d{1,3})$/)
  if (frac) {
    const s = Number(frac[1])
    const tot = Number(frac[2])
    return tot > 0 ? { score: s, total: tot, percentage: (s / tot) * 100 } : null
  }
  if (/^\d+(\.\d+)?$/.test(t)) {
    const n = Number(t)
    return { score: n, total: 100, percentage: n }
  }
  return null
}

async function batchNames(ids: (string | null | undefined)[]): Promise<Map<string, string>> {
  const clean = [...new Set(ids.filter((x): x is string => !!x))]
  if (!clean.length) return new Map()
  const { data } = await supabase.from('batches').select('id, name').in('id', clean)
  return new Map((data ?? []).map((b) => [b.id, b.name]))
}

async function loadResults(uid: string): Promise<{ results: ResultItem[]; stats: ExamStats }> {
  const results: ResultItem[] = []
  const { data: marks, error } = await supabase
    .from('marks')
    .select('id, score, remarks, exam_id, marksheet_url, marksheet_file_name, marksheet_photos')
    .eq('student_id', uid)

  if (error) throw error
  if (marks?.length) {
    const { data: exams } = await supabase.from('exams').select('*').in('id', marks.map((m) => m.exam_id))
    const examMap = new Map((exams ?? []).map((e) => [e.id, e]))
    const bn = await batchNames((exams ?? []).map((e) => e.batch_id))
    for (const m of marks) {
      const exam = examMap.get(m.exam_id)
      if (!exam) continue
      const total = exam.total_marks || 100
      results.push({
        id: `exam-${m.id}`,
        category: m.remarks === 'Auto-graded online quiz' ? 'quiz' : exam.category === 'school' ? 'school' : 'tuition',
        source: 'exam',
        title: exam.name,
        date: exam.exam_date,
        batchName: bn.get(exam.batch_id) ?? null,
        remarks: m.remarks,
        score: m.score,
        totalMarks: total,
        percentage: (m.score / total) * 100,
        rawGrade: null,
        marksheetUrl: m.marksheet_url,
        marksheetFileName: m.marksheet_file_name,
        marksheetPhotos: Array.isArray(m.marksheet_photos) ? (m.marksheet_photos as { url: string; name?: string }[]) : null,
      })
    }
  }

  const { data: tsubs } = await supabase
    .from('test_submissions')
    .select('id, test_paper_id, grade, feedback, graded_at, submitted_at')
    .eq('student_id', uid)
    .not('grade', 'is', null)

  if (tsubs?.length) {
    const { data: papers } = await supabase.from('test_papers').select('id, title, test_date, batch_id').in('id', tsubs.map((s) => s.test_paper_id))
    const pm = new Map((papers ?? []).map((p) => [p.id, p]))
    const bn = await batchNames((papers ?? []).map((p) => p.batch_id))
    for (const s of tsubs) {
      const p = pm.get(s.test_paper_id)
      if (!p) continue
      const g = parseGradeValue(s.grade)
      results.push({
        id: `test-${s.id}`,
        category: 'test',
        source: 'test',
        title: p.title,
        date: p.test_date || s.graded_at || s.submitted_at,
        batchName: p.batch_id ? bn.get(p.batch_id) ?? null : null,
        remarks: s.feedback,
        rawGrade: s.grade,
        score: g?.score ?? null,
        totalMarks: g?.total ?? null,
        percentage: g?.percentage ?? null,
      })
    }
  }

  const { data: hsubs } = await supabase
    .from('homework_submissions')
    .select('id, homework_id, grade, feedback, graded_at, submitted_at')
    .eq('student_id', uid)
    .not('grade', 'is', null)

  if (hsubs?.length) {
    const { data: hws } = await supabase.from('homework').select('id, title, due_date, batch_id').in('id', hsubs.map((s) => s.homework_id))
    const hm = new Map((hws ?? []).map((h) => [h.id, h]))
    const bn = await batchNames((hws ?? []).map((h) => h.batch_id))
    for (const s of hsubs) {
      const h = hm.get(s.homework_id)
      if (!h) continue
      const g = parseGradeValue(s.grade)
      results.push({
        id: `hw-${s.id}`,
        category: 'homework',
        source: 'homework',
        title: h.title,
        date: h.due_date || s.graded_at || s.submitted_at,
        batchName: bn.get(h.batch_id) ?? null,
        remarks: s.feedback,
        rawGrade: s.grade,
        score: g?.score ?? null,
        totalMarks: g?.total ?? null,
        percentage: g?.percentage ?? null,
      })
    }
  }

  results.sort((a, b) => new Date(b.date || 0).getTime() - new Date(a.date || 0).getTime())
  const pcts = results.map((r) => r.percentage).filter((p): p is number => typeof p === 'number')
  let stats: ExamStats = { totalExams: results.length, averageScore: 0, highestScore: 0, lowestScore: 0, passCount: 0, failCount: 0, numericResultCount: 0, recentTrend: null }

  if (pcts.length) {
    const avg = pcts.reduce((a, b) => a + b, 0) / pcts.length
    const passCount = pcts.filter((p) => p >= 40).length
    let recentTrend: number | null = null
    if (pcts.length >= 2) {
      const recent = pcts.slice(0, Math.min(3, pcts.length))
      const older = pcts.slice(Math.min(3, pcts.length))
      const ra = recent.reduce((a, b) => a + b, 0) / recent.length
      recentTrend = older.length ? Math.round((ra - older.reduce((a, b) => a + b, 0) / older.length) * 10) / 10 : Math.round((pcts[0] - avg) * 10) / 10
    }
    stats = {
      totalExams: results.length,
      averageScore: Math.round(avg * 10) / 10,
      highestScore: Math.round(Math.max(...pcts) * 10) / 10,
      lowestScore: Math.round(Math.min(...pcts) * 10) / 10,
      passCount,
      failCount: pcts.length - passCount,
      numericResultCount: pcts.length,
      recentTrend,
    }
  }

  return { results, stats }
}

const CAT: Record<Category, { label: string; tone: BadgeTone; Icon: typeof BookOpen; long: string; color: string; bg: string; border: string }> = {
  tuition: { label: 'TUITION', tone: 'warning', Icon: BookOpen, long: 'Tuition Exam', color: palette.amber[600], bg: 'rgba(245,158,11,0.12)', border: 'rgba(245,158,11,0.25)' },
  school: { label: 'SCHOOL EXAM', tone: 'success', Icon: School, long: 'School Exam', color: palette.emerald[600], bg: 'rgba(16,185,129,0.12)', border: 'rgba(16,185,129,0.25)' },
  test: { label: 'TEST PAPER', tone: 'violet', Icon: FileText, long: 'Test Paper', color: palette.purple[600], bg: 'rgba(168,85,247,0.12)', border: 'rgba(168,85,247,0.25)' },
  homework: { label: 'HOMEWORK', tone: 'primary', Icon: ClipboardCheck, long: 'Homework', color: palette.blue[600], bg: 'rgba(59,130,246,0.12)', border: 'rgba(59,130,246,0.25)' },
  quiz: { label: 'ONLINE QUIZ', tone: 'indigo', Icon: ListChecks, long: 'Online Quiz', color: palette.indigo[600], bg: 'rgba(99,102,241,0.12)', border: 'rgba(99,102,241,0.25)' },
}

export function getSubjectMeta(subjectOrTitle: string | null | undefined, isDark: boolean) {
  const s = (subjectOrTitle || '').toLowerCase().trim()

  if (s.includes('sci') || s.includes('phys') || s.includes('chem') || s.includes('bio')) {
    return {
      Icon: Atom,
      label: 'Science',
      color: isDark ? '#34d399' : '#059669',
      bg: isDark ? 'rgba(16,185,129,0.16)' : '#ecfdf5',
      border: isDark ? 'rgba(16,185,129,0.32)' : '#a7f3d0',
      tagColor: isDark ? '#6ee7b7' : '#047857',
    }
  }
  if (s.includes('math') || s.includes('alg') || s.includes('geom') || s.includes('calc') || s.includes('arith')) {
    return {
      Icon: Calculator,
      label: 'Maths',
      color: isDark ? '#818cf8' : '#4f46e5',
      bg: isDark ? 'rgba(99,102,241,0.16)' : '#eef2ff',
      border: isDark ? 'rgba(99,102,241,0.32)' : '#c7d2fe',
      tagColor: isDark ? '#a5b4fc' : '#4338ca',
    }
  }
  if (s.includes('eng') || s.includes('gramm') || s.includes('lit')) {
    return {
      Icon: BookOpen,
      label: 'English',
      color: isDark ? '#38bdf8' : '#0284c7',
      bg: isDark ? 'rgba(14,165,233,0.16)' : '#f0f9ff',
      border: isDark ? 'rgba(14,165,233,0.32)' : '#bae6fd',
      tagColor: isDark ? '#7dd3fc' : '#0369a1',
    }
  }
  if (s.includes('soc') || s.includes('hist') || s.includes('geog') || s.includes('civ') || s.includes('econ')) {
    return {
      Icon: Globe,
      label: 'Social',
      color: isDark ? '#fbbf24' : '#d97706',
      bg: isDark ? 'rgba(245,158,11,0.16)' : '#fffbeb',
      border: isDark ? 'rgba(245,158,11,0.32)' : '#fde68a',
      tagColor: isDark ? '#fcd34d' : '#b45309',
    }
  }
  if (s.includes('tam') || s.includes('hin') || s.includes('lang') || s.includes('fren') || s.includes('sans')) {
    return {
      Icon: Languages,
      label: 'Language',
      color: isDark ? '#c084fc' : '#9333ea',
      bg: isDark ? 'rgba(168,85,247,0.16)' : '#faf5ff',
      border: isDark ? 'rgba(168,85,247,0.32)' : '#e9d5ff',
      tagColor: isDark ? '#d8b4fe' : '#7e22ce',
    }
  }
  if (s.includes('comp') || s.includes('code') || s.includes('it') || s.includes('prog') || s.includes('cs')) {
    return {
      Icon: Code,
      label: 'Computer',
      color: isDark ? '#60a5fa' : '#2563eb',
      bg: isDark ? 'rgba(59,130,246,0.16)' : '#eff6ff',
      border: isDark ? 'rgba(59,130,246,0.32)' : '#bfdbfe',
      tagColor: isDark ? '#93c5fd' : '#1d4ed8',
    }
  }
  return {
    Icon: GraduationCap,
    label: subjectOrTitle || 'Academic',
    color: isDark ? '#a5b4fc' : '#5b4df0',
    bg: isDark ? 'rgba(99,102,241,0.14)' : '#f5f3ff',
    border: isDark ? 'rgba(99,102,241,0.25)' : '#ddd6fe',
    tagColor: isDark ? '#c7d2fe' : '#4f46e5',
  }
}

function groupHeader(key: string): string {
  if (key === 'unscheduled') return 'UNSCHEDULED'
  const d = new Date(key)
  const now = new Date()
  const y = new Date(now)
  y.setDate(y.getDate() - 1)
  const monthNames = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
  const dayNames = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY']
  const f = `${monthNames[d.getMonth()]} ${d.getDate()}, ${d.getFullYear()}`
  if (d.toDateString() === now.toDateString()) return `TODAY • ${f}`
  if (d.toDateString() === y.toDateString()) return `YESTERDAY • ${f}`
  return `${dayNames[d.getDay()]} • ${f}`
}

/** 3D Pastel Report Card Vector SVG (matching PWA illustration) */
function ReportCardIllustration() {
  return (
    <Svg width={104} height={92} viewBox="0 0 160 140" fill="none">
      <Defs>
        <LinearGradient id="rc-medal" x1="16" y1="80" x2="52" y2="116" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#7C3AED" />
          <Stop offset="1" stopColor="#5B21B6" />
        </LinearGradient>
      </Defs>

      {/* Back Tilted Sheets */}
      <Rect x="56" y="22" width="68" height="92" rx="14" fill="#93C5FD" fillOpacity={0.35} transform="rotate(18 56 22)" />
      <Rect x="42" y="16" width="68" height="92" rx="14" fill="#C7D2FE" fillOpacity={0.6} transform="rotate(8 42 16)" />
      {/* Main Front White Sheet */}
      <Rect x="26" y="12" width="74" height="98" rx="14" fill="#FFFFFF" stroke="#E0E7FF" strokeWidth="2" />
      {/* Header Accent Bar */}
      <Rect x="40" y="28" width="22" height="5" rx="2.5" fill="#6366F1" fillOpacity={0.4} />
      {/* Content Skeleton Lines */}
      <Rect x="40" y="42" width="46" height="5" rx="2.5" fill="#818CF8" />
      <Rect x="40" y="55" width="42" height="5" rx="2.5" fill="#A5B4FC" />
      <Rect x="40" y="68" width="28" height="5" rx="2.5" fill="#C7D2FE" />
      {/* Verified Floating Medal Stamp */}
      <Circle cx="34" cy="98" r="18" fill="url(#rc-medal)" />
      <Path d="M34 90 V102 M29 97 L34 102 L39 97" stroke="#FFFFFF" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" />
      <Path d="M28 106 H40" stroke="#FFFFFF" strokeWidth="2.5" strokeLinecap="round" />
      {/* Sparkles and Confetti */}
      <Circle cx="118" cy="22" r="3.5" fill="#F59E0B" />
      <Path d="M142 50 L144 54.5 L149 56 L144 57.5 L142 62 L140 57.5 L135 56 L140 54.5 Z" fill="#6366F1" />
      <Path d="M20 42 L21.5 45.5 L25 47 L21.5 48.5 L20 52 L18.5 48.5 L15 47 L18.5 45.5 Z" fill="#EC4899" />
      <Circle cx="110" cy="118" r="3.5" fill="#3B82F6" fillOpacity={0.7} />
    </Svg>
  )
}

function AnimatedScore({ value, suffix = '%' }: { value: number; suffix?: string }) {
  const display = useCountUp(value, 800)
  return <>{display}{suffix}</>
}

export default function ResultsScreen(_: StudentTabProps<'StudentResults'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(() => loadResults(uid), {
    cacheKey: `student-results:${uid}`,
    deps: [uid],
  })
  const [search, setSearch] = useState('')
  const [cat, setCat] = useState<'all' | Category>('all')
  const [detail, setDetail] = useState<ResultItem | null>(null)

  const results = data?.results ?? []
  const stats = data?.stats ?? null

  const sections = useMemo(() => {
    const q = search.trim().toLowerCase()
    const filtered = results.filter(
      (r) =>
        (cat === 'all' || r.category === cat) &&
        (!q || [r.title, r.batchName, r.remarks].some((v) => (v || '').toLowerCase().includes(q)))
    )
    const groups: Record<string, ResultItem[]> = {}
    for (const r of filtered) {
      const k = r.date ? r.date.slice(0, 10) : 'unscheduled'
        ; (groups[k] ??= []).push(r)
    }
    return Object.keys(groups)
      .sort((a, b) => (a === 'unscheduled' ? 1 : b === 'unscheduled' ? -1 : b.localeCompare(a)))
      .map((k) => ({ title: groupHeader(k), data: groups[k] }))
  }, [results, search, cat])

  const pills: { v: 'all' | Category; label: string }[] = [
    { v: 'all', label: `All (${results.length})` },
    { v: 'tuition', label: 'Tuition' },
    { v: 'school', label: 'School' },
    { v: 'test', label: 'Test Papers' },
    { v: 'quiz', label: 'Quizzes' },
    { v: 'homework', label: 'Homework' },
  ]

  const detailSubj = detail ? getSubjectMeta(detail.title || detail.batchName, isDark) : null

  const renderItem = ({ item: r }: { item: ResultItem }) => {
    const c = CAT[r.category]
    const subj = getSubjectMeta(r.title || r.batchName, isDark)
    const pass = (r.percentage ?? 0) >= 40
    const hasMarksheet = Boolean(r.marksheetUrl || (r.marksheetPhotos && r.marksheetPhotos.length > 0))

    return (
      <Reveal>
        <View
          style={[
            styles.card,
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
            styles.cardGlow,
            {
              backgroundColor: r.percentage !== null
                ? pass ? palette.emerald[500] : palette.rose[500]
                : palette.indigo[500],
              opacity: isDark ? 0.12 : 0.06,
            },
          ]}
          pointerEvents="none"
        />

        {/* Top Main Info Row */}
        <View style={styles.cardTopRow}>
          {/* Left Subject Squircle Icon */}
          <View
            style={[
              styles.catIconSquircle,
              shadow.card,
              {
                backgroundColor: subj.bg,
                borderColor: subj.border,
              },
            ]}
          >
            <subj.Icon size={22} color={subj.color} />
          </View>

          {/* Center Details */}
          <View style={{ flex: 1, gap: 2.5, minWidth: 0 }}>
            <Text style={[styles.cardTitle, { color: colors.foreground }]} numberOfLines={2}>
              {r.title}
            </Text>
            <Text style={[styles.cardRemarks, { color: colors.mutedForeground }]} numberOfLines={1}>
              {r.remarks || (r.batchName ? `${r.batchName} evaluation` : 'Academic evaluation')}
            </Text>
            {r.batchName ? (
              <Text style={[styles.batchTag, { color: subj.tagColor }]} numberOfLines={1}>
                {r.batchName}
              </Text>
            ) : null}

            {/* Category Badge Pill & Marksheet Tag */}
            <View style={styles.cardBadgesRow}>
              <View
                style={[
                  styles.categoryBadge,
                  {
                    backgroundColor: c.bg,
                    borderColor: c.border,
                  },
                ]}
              >
                <c.Icon size={10} color={c.color} />
                <Text style={[styles.categoryBadgeText, { color: c.color }]}>
                  {c.label}
                </Text>
              </View>
              {hasMarksheet && (
                <View
                  style={[
                    styles.marksheetTag,
                    {
                      backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50],
                      borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                    },
                  ]}
                >
                  <FileImage size={10} color={palette.emerald[600]} />
                  <Text style={[styles.marksheetTagText, { color: palette.emerald[isDark ? 300 : 700] }]}>
                    Marksheet
                  </Text>
                </View>
              )}
            </View>
          </View>

          {/* Right Score Box */}
          <View
            style={[
              styles.scoreBox,
              shadow.card,
              {
                backgroundColor: r.percentage !== null
                  ? pass
                    ? isDark ? 'rgba(16,185,129,0.12)' : '#f0fdf4'
                    : isDark ? 'rgba(244,63,94,0.12)' : '#fff1f2'
                  : r.rawGrade
                    ? isDark ? 'rgba(99,102,241,0.12)' : '#f5f7ff'
                    : isDark ? 'rgba(255,255,255,0.05)' : palette.slate[100],
                borderColor: r.percentage !== null
                  ? pass
                    ? isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200]
                    : isDark ? 'rgba(244,63,94,0.3)' : palette.rose[200]
                  : r.rawGrade
                    ? isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200]
                    : isDark ? 'rgba(255,255,255,0.08)' : palette.slate[200],
              },
            ]}
          >
            {r.percentage !== null ? (
              <>
                <Text
                  style={[
                    styles.scoreMain,
                    { color: pass ? palette.emerald[isDark ? 400 : 700] : palette.rose[isDark ? 400 : 700] },
                  ]}
                >
                  {r.score}{r.totalMarks ? `/${r.totalMarks}` : ''}
                </Text>
                <Text
                  style={[
                    styles.scoreSub,
                    { color: pass ? palette.emerald[isDark ? 400 : 700] : palette.rose[isDark ? 400 : 700] },
                  ]}
                >
                  {Math.round(r.percentage)}% • {pass ? 'PASS' : 'FAIL'}
                </Text>
              </>
            ) : r.rawGrade ? (
              <>
                <CheckCircle2 size={15} color={palette.indigo[isDark ? 400 : 600]} style={{ marginBottom: 2 }} />
                <Text style={[styles.scoreMain, { color: palette.indigo[isDark ? 300 : 700] }]}>
                  {r.rawGrade}
                </Text>
                <Text style={[styles.scoreSub, { color: palette.indigo[isDark ? 400 : 600] }]}>
                  Graded
                </Text>
              </>
            ) : (
              <>
                <FileText size={15} color={colors.mutedForeground} style={{ marginBottom: 2 }} />
                <Text style={[styles.scoreSub, { color: colors.mutedForeground, textAlign: 'center' }]}>
                  Marks Pending
                </Text>
              </>
            )}
          </View>
        </View>

        {/* Bottom Action Button: View Evaluation Details */}
        <Tap
          onPress={() => setDetail(r)}
          accessibilityRole="button"
          accessibilityLabel={`View evaluation details for ${r.title}`}
          containerStyle={{ width: '100%', marginTop: spacing.xs }}
          style={[styles.evalActionBtn, shadow.card, { backgroundColor: '#5B4DF0' }]}
        >
          <View style={styles.evalActionLeft}>
            <Eye size={14} color={palette.white} />
            <Text style={styles.evalActionText}>View Evaluation Details</Text>
          </View>
          <ChevronRight size={15} color={palette.white} />
        </Tap>
      </View>
      </Reveal>
    )
  }

  const photos = detail?.source === 'exam'
    ? (detail.marksheetPhotos?.length
      ? detail.marksheetPhotos
      : detail.marksheetUrl
        ? [{ url: detail.marksheetUrl, name: detail.marksheetFileName || 'Marksheet' }]
        : [])
    : []

  const pull = usePullRefresh(refresh, refreshing)
  return (
    <Screen scroll={false} padded={false}>
      <SectionList
        sections={sections}
        keyExtractor={(r) => r.id}
        renderItem={renderItem}
        stickySectionHeadersEnabled={false}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.md }}
        keyboardShouldPersistTaps="handled"
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        removeClippedSubviews
        initialNumToRender={8}
        maxToRenderPerBatch={8}
        windowSize={7}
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
            {/* 1. Hero Banner with Pastel Gradient & 3D Illustration */}
            <View
              style={[
                styles.heroCard,
                shadow.card,
                {
                  backgroundColor: isDark ? 'rgba(30,27,75,0.5)' : '#f6f7fe',
                  borderColor: isDark ? 'rgba(99,102,241,0.25)' : palette.indigo[200],
                },
              ]}
            >
              <View
                style={[
                  styles.ambientOrb,
                  styles.heroOrbRight,
                  { backgroundColor: palette.indigo[500], opacity: isDark ? 0.16 : 0.1 },
                ]}
                pointerEvents="none"
              />
              <View
                style={[
                  styles.ambientOrb,
                  styles.heroOrbLeft,
                  { backgroundColor: palette.purple[500], opacity: isDark ? 0.14 : 0.08 },
                ]}
                pointerEvents="none"
              />

              <View style={styles.heroRow}>
                {/* Left Column Info */}
                <View style={{ flex: 1, gap: spacing.xs }}>
                  <View style={styles.heroTitleRow}>
                    <View style={styles.heroIconBox}>
                      <Award size={17} color={palette.white} />
                    </View>
                    <Text style={[styles.heroTitle, { color: colors.foreground }]}>
                      Exam Results
                    </Text>
                  </View>

                  <Text variant="caption" tone="muted">
                    Track your grades, exam evaluations & scores
                  </Text>

                  {/* Badges Row */}
                  <View style={styles.heroBadgesRow}>
                    <View
                      style={[
                        styles.heroPill,
                        {
                          backgroundColor: isDark ? 'rgba(99,102,241,0.18)' : palette.indigo[50],
                          borderColor: isDark ? 'rgba(99,102,241,0.35)' : palette.indigo[200],
                        },
                      ]}
                    >
                      <FileText size={11} color={palette.indigo[isDark ? 300 : 700]} />
                      <Text style={[styles.heroPillText, { color: palette.indigo[isDark ? 300 : 700] }]}>
                        {results.length} Evaluated
                      </Text>
                    </View>

                    <View
                      style={[
                        styles.heroPill,
                        {
                          backgroundColor: isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[50],
                          borderColor: isDark ? 'rgba(16,185,129,0.35)' : palette.emerald[200],
                        },
                      ]}
                    >
                      <Percent size={11} color={palette.emerald[isDark ? 300 : 700]} />
                      <Text style={[styles.heroPillText, { color: palette.emerald[isDark ? 300 : 700] }]}>
                        {stats?.averageScore ? `${stats.averageScore}% Avg` : '100% Avg'}
                      </Text>
                    </View>
                  </View>
                </View>

                {/* Right 3D Vector Illustration */}
                <View style={styles.heroVectorBox} pointerEvents="none">
                  <ReportCardIllustration />
                </View>
              </View>
            </View>

            {/* 2. Performance Summary Overview Strip */}
            {stats && stats.totalExams > 0 && (
              <View style={styles.statsStripRow}>
                {/* Tile 1: Average Score with Trend */}
                <View
                  style={[
                    styles.statTile,
                    shadow.card,
                    {
                      backgroundColor: colors.card,
                      borderColor: isDark ? colors.cardBorder : palette.slate[200],
                    },
                  ]}
                >
                  <View style={styles.statTileHead}>
                    <Text style={styles.statCaption}>AVERAGE</Text>
                    {stats.recentTrend !== null && (
                      <View
                        style={[
                          styles.trendBadge,
                          {
                            backgroundColor: stats.recentTrend >= 0
                              ? isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[50]
                              : isDark ? 'rgba(244,63,94,0.18)' : palette.rose[50],
                          },
                        ]}
                      >
                        {stats.recentTrend >= 0 ? (
                          <TrendingUp size={10} color={palette.emerald[600]} />
                        ) : (
                          <TrendingDown size={10} color={palette.rose[600]} />
                        )}
                        <Text
                          style={[
                            styles.trendText,
                            { color: stats.recentTrend >= 0 ? palette.emerald[600] : palette.rose[600] },
                          ]}
                        >
                          {stats.recentTrend > 0 ? `+${stats.recentTrend}%` : `${stats.recentTrend}%`}
                        </Text>
                      </View>
                    )}
                  </View>
                  <Text style={[styles.statValue, { color: colors.foreground }]}>
                    {stats.averageScore ? <AnimatedScore value={stats.averageScore} /> : '—'}
                  </Text>
                  <Text style={[styles.statSub, { color: colors.mutedForeground }]}>
                    {stats.numericResultCount} tests graded
                  </Text>
                </View>

                {/* Tile 2: Pass Rate */}
                <View
                  style={[
                    styles.statTile,
                    shadow.card,
                    {
                      backgroundColor: colors.card,
                      borderColor: isDark ? colors.cardBorder : palette.slate[200],
                    },
                  ]}
                >
                  <Text style={styles.statCaption}>PASS RATE</Text>
                  <Text style={[styles.statValue, { color: palette.emerald[isDark ? 400 : 600] }]}>
                    {stats.numericResultCount > 0
                      ? <AnimatedScore value={Math.round((stats.passCount / stats.numericResultCount) * 100)} />
                      : '—'}
                  </Text>
                  <Text style={[styles.statSub, { color: colors.mutedForeground }]}>
                    {stats.passCount} pass / {stats.numericResultCount} total
                  </Text>
                </View>

                {/* Tile 3: Highest Score */}
                <View
                  style={[
                    styles.statTile,
                    shadow.card,
                    {
                      backgroundColor: colors.card,
                      borderColor: isDark ? colors.cardBorder : palette.slate[200],
                    },
                  ]}
                >
                  <Text style={styles.statCaption}>HIGHEST</Text>
                  <Text style={[styles.statValue, { color: palette.indigo[isDark ? 400 : 600] }]}>
                    {stats.highestScore ? <AnimatedScore value={stats.highestScore} /> : '—'}
                  </Text>
                  <Text style={[styles.statSub, { color: colors.mutedForeground }]}>
                    Personal best
                  </Text>
                </View>
              </View>
            )}

            {/* 3. Sleek Search Input */}
            <Input
              placeholder="Search results & exams..."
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

            {/* 4. Filter Pills Tabs */}
            <ScrollView
              horizontal
              showsHorizontalScrollIndicator={false}
              contentContainerStyle={styles.pillsRow}
            >
              {pills.map((p) => {
                const isSel = cat === p.v
                return (
                  <Tap
                    key={p.v}
                    onPress={() => setCat(p.v)}
                    style={[
                      styles.pillBtn,
                      shadow.card,
                      {
                        backgroundColor: isSel
                          ? '#5B4DF0'
                          : isDark
                            ? 'rgba(255,255,255,0.06)'
                            : colors.card,
                        borderColor: isSel
                          ? '#5B4DF0'
                          : isDark
                            ? colors.cardBorder
                            : palette.slate[200],
                      },
                    ]}
                    accessibilityRole="button"
                    accessibilityLabel={`Filter by ${p.label}`}
                  >
                    <Text
                      style={[
                        styles.pillBtnText,
                        {
                          color: isSel ? palette.white : colors.foreground,
                          fontWeight: isSel ? '800' : '600',
                        },
                      ]}
                    >
                      {p.label}
                    </Text>
                  </Tap>
                )
              })}
            </ScrollView>
          </View>
        }
        ListEmptyComponent={
          loading && !data ? (
            <View style={{ gap: spacing.md }}>
              <SkeletonList count={5} />
            </View>
          ) : error && !data ? (
            <ErrorState title="Failed to load results" error={error} onRetry={refetch} />
          ) : (
            <View
              style={[
                styles.emptyCard,
                shadow.card,
                {
                  backgroundColor: colors.card,
                  borderColor: isDark ? colors.cardBorder : palette.slate[200],
                },
              ]}
            >
              <View
                style={[
                  styles.emptyIconBox,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : palette.indigo[50],
                    borderColor: isDark ? 'rgba(99,102,241,0.3)' : palette.indigo[200],
                  },
                ]}
              >
                <Award size={28} color={palette.indigo[600]} />
              </View>
              <Text style={[styles.emptyTitle, { color: colors.foreground }]}>
                No evaluations found
              </Text>
              <Text style={[styles.emptySub, { color: colors.mutedForeground }]}>
                {search
                  ? `No academic evaluations match "${search}".`
                  : 'There are currently no evaluations matching your selected filter.'}
              </Text>
            </View>
          )
        }
      />

      {/* 5. Comprehensive Details Modal */}
      <Sheet
        visible={!!detail}
        onClose={() => setDetail(null)}
        footer={
          <Button
            title="Close"
            variant="outline"
            fullWidth
            style={{ flex: 1 }}
            onPress={() => setDetail(null)}
          />
        }
      >
        {detail && detailSubj ? (
          <View style={{ gap: spacing.md }}>
            {/* Modal Header */}
            <View style={{ gap: 6 }}>
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 12 }}>
                <View
                  style={[
                    styles.catIconSquircle,
                    {
                      width: 44,
                      height: 44,
                      borderRadius: 14,
                      backgroundColor: detailSubj.bg,
                      borderColor: detailSubj.border,
                    },
                  ]}
                >
                  <detailSubj.Icon size={22} color={detailSubj.color} />
                </View>

                <View style={{ flex: 1, minWidth: 0, gap: 3 }}>
                  <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                    <View
                      style={[
                        styles.categoryBadge,
                        {
                          backgroundColor: CAT[detail.category].bg,
                          borderColor: CAT[detail.category].border,
                        },
                      ]}
                    >
                      <Text style={[styles.categoryBadgeText, { color: CAT[detail.category].color }]}>
                        {CAT[detail.category].long}
                      </Text>
                    </View>
                    {detail.batchName ? (
                      <View
                        style={[
                          styles.modalBatchBadge,
                          {
                            backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                            borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                          },
                        ]}
                      >
                        <Text style={[styles.modalBatchText, { color: colors.foreground }]}>
                          {detail.batchName}
                        </Text>
                      </View>
                    ) : null}
                  </View>

                  <Text style={[styles.modalTitle, { color: colors.foreground }]} numberOfLines={2}>
                    {detail.title}
                  </Text>
                </View>
              </View>

              {detail.date ? (
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 2 }}>
                  <Calendar size={12} color={colors.mutedForeground} />
                  <Text variant="caption" tone="muted">
                    {new Date(detail.date).toLocaleDateString('en-US', {
                      weekday: 'long',
                      year: 'numeric',
                      month: 'long',
                      day: 'numeric',
                    })}
                  </Text>
                </View>
              ) : null}
            </View>

            {/* Score Breakdown Box */}
            <View
              style={[
                styles.modalScoreCard,
                shadow.card,
                {
                  backgroundColor: isDark ? 'rgba(255,255,255,0.03)' : palette.slate[50],
                  borderColor: isDark ? colors.cardBorder : palette.slate[200],
                },
              ]}
            >
              <View style={{ flex: 1, gap: 2 }}>
                <Text style={styles.modalScoreCaption}>SCORE OBTAINED</Text>
                <View style={{ flexDirection: 'row', alignItems: 'baseline', gap: 2 }}>
                  <Text style={[styles.modalScoreBig, { color: palette.indigo[isDark ? 400 : 600] }]}>
                    {detail.score ?? detail.rawGrade ?? '—'}
                  </Text>
                  {detail.totalMarks ? (
                    <Text style={[styles.modalScoreTotal, { color: colors.mutedForeground }]}>
                      / {detail.totalMarks}
                    </Text>
                  ) : null}
                </View>
              </View>

              {detail.percentage !== null && (
                <View style={{ alignItems: 'flex-end', gap: 4 }}>
                  <Text style={styles.modalScoreCaption}>EVALUATION</Text>
                  <View
                    style={[
                      styles.evalStatusPill,
                      {
                        backgroundColor: detail.percentage >= 40
                          ? isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100]
                          : isDark ? 'rgba(244,63,94,0.2)' : palette.rose[100],
                      },
                    ]}
                  >
                    <Text
                      style={[
                        styles.evalStatusText,
                        { color: detail.percentage >= 40 ? palette.emerald[isDark ? 300 : 800] : palette.rose[isDark ? 300 : 800] },
                      ]}
                    >
                      {detail.percentage.toFixed(1)}% • {detail.percentage >= 40 ? 'PASS' : 'FAIL'}
                    </Text>
                  </View>
                </View>
              )}
            </View>

            {/* Teacher Feedback Card */}
            {detail.remarks ? (
              <View
                style={[
                  styles.remarksCard,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : '#f5f7ff',
                    borderColor: isDark ? 'rgba(99,102,241,0.25)' : palette.indigo[200],
                  },
                ]}
              >
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                  <MessageSquare size={13} color={palette.indigo[600]} />
                  <Text style={[styles.remarksHead, { color: palette.indigo[isDark ? 300 : 700] }]}>
                    Teacher Feedback
                  </Text>
                </View>
                <Text style={[styles.remarksBody, { color: colors.foreground }]}>
                  "{detail.remarks}"
                </Text>
              </View>
            ) : null}

            {/* Marksheet Attachments */}
            {photos.length ? (
              <View style={{ gap: spacing.xs }}>
                <Text style={styles.attachmentHeader}>MARKSHEET ATTACHMENTS ({photos.length})</Text>
                {photos.map((p, i) => (
                  <Pressable
                    key={p.url + i}
                    onPress={() => openExternal(p.url)}
                    accessibilityRole="link"
                    style={[
                      styles.photoBtn,
                      shadow.card,
                      {
                        backgroundColor: isDark ? 'rgba(255,255,255,0.04)' : colors.card,
                        borderColor: isDark ? colors.cardBorder : palette.slate[200],
                      },
                    ]}
                  >
                    <View
                      style={[
                        styles.photoIconBox,
                        {
                          backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50],
                        },
                      ]}
                    >
                      <FileImage size={15} color={palette.emerald[600]} />
                    </View>
                    <Text style={[styles.photoText, { color: colors.foreground }]} numberOfLines={1}>
                      {photos.length === 1 ? 'View Marksheet Photo' : `Marksheet Page ${i + 1}`}
                      {p.name ? ` • ${p.name}` : ''}
                    </Text>
                    <ExternalLink size={14} color={colors.mutedForeground} />
                  </Pressable>
                ))}
              </View>
            ) : null}
            </View>
          ) : null}
        </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  heroCard: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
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
    gap: spacing.sm,
    zIndex: 1,
  },
  heroTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  heroIconBox: {
    width: 32,
    height: 32,
    borderRadius: 10,
    backgroundColor: '#5B4DF0',
    alignItems: 'center',
    justifyContent: 'center',
  },
  heroTitle: {
    fontSize: 20,
    fontWeight: '900',
    letterSpacing: -0.3,
  },
  heroBadgesRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    flexWrap: 'wrap',
    marginTop: 2,
  },
  heroPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 9,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  heroPillText: {
    fontSize: 10.5,
    fontWeight: '800',
  },
  heroVectorBox: {
    alignItems: 'center',
    justifyContent: 'center',
  },
  statsStripRow: {
    flexDirection: 'row',
    gap: spacing.xs,
  },
  statTile: {
    flex: 1,
    padding: spacing.sm,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 2,
  },
  statTileHead: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  statCaption: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.6,
    color: palette.slate[400],
  },
  trendBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 2,
    paddingHorizontal: 4,
    paddingVertical: 1,
    borderRadius: radius.sm,
  },
  trendText: {
    fontSize: 9,
    fontWeight: '800',
  },
  statValue: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.3,
  },
  statSub: {
    fontSize: 9.5,
    fontWeight: '600',
  },
  pillsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingVertical: 2,
  },
  pillBtn: {
    paddingHorizontal: 14,
    paddingVertical: 7,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  pillBtnText: {
    fontSize: 11.5,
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
    paddingHorizontal: 9,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  dateBadgeText: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  dateLine: {
    flex: 1,
    height: 1,
  },
  card: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
    gap: spacing.sm,
  },
  cardGlow: {
    top: -15,
    right: -15,
    width: 100,
    height: 100,
  },
  cardTopRow: {
    flexDirection: 'row',
    alignItems: 'flex-start',
    gap: spacing.md,
    zIndex: 1,
  },
  catIconSquircle: {
    width: 46,
    height: 46,
    borderRadius: 14,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    marginTop: 2,
  },
  cardTitle: {
    fontSize: 14.5,
    fontWeight: '900',
    letterSpacing: -0.2,
    lineHeight: 19,
  },
  cardRemarks: {
    fontSize: 11.5,
    fontWeight: '500',
  },
  batchTag: {
    fontSize: 11,
    fontWeight: '700',
  },
  cardBadgesRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexWrap: 'wrap',
    marginTop: 2,
  },
  categoryBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  categoryBadgeText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.4,
  },
  marksheetTag: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 6,
    paddingVertical: 2,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  marksheetTagText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.3,
  },
  scoreBox: {
    minWidth: 95,
    paddingHorizontal: spacing.sm,
    paddingVertical: spacing.sm,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    zIndex: 1,
  },
  scoreMain: {
    fontSize: 17,
    fontWeight: '900',
    letterSpacing: -0.2,
    textAlign: 'center',
  },
  scoreSub: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.3,
    marginTop: 1,
  },
  evalActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingVertical: 10,
    paddingHorizontal: 14,
    borderRadius: radius.xl,
    zIndex: 1,
  },
  evalActionLeft: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 7,
  },
  evalActionText: {
    color: palette.white,
    fontSize: 12,
    fontWeight: '800',
  },
  emptyCard: {
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.xxl,
    borderRadius: radius.xxl,
    borderWidth: 1,
    gap: spacing.sm,
    marginVertical: spacing.md,
  },
  emptyIconBox: {
    width: 60,
    height: 60,
    borderRadius: 18,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 2,
  },
  emptyTitle: {
    fontSize: 16,
    fontWeight: '900',
  },
  emptySub: {
    fontSize: 12,
    textAlign: 'center',
    maxWidth: 260,
    lineHeight: 17,
  },
  modalBatchBadge: {
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  modalBatchText: {
    fontSize: 10,
    fontWeight: '700',
  },
  modalTitle: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.2,
    lineHeight: 23,
  },
  modalScoreCard: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  modalScoreCaption: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.6,
    color: palette.slate[400],
  },
  modalScoreBig: {
    fontSize: 22,
    fontWeight: '900',
    letterSpacing: -0.4,
  },
  modalScoreTotal: {
    fontSize: 13,
    fontWeight: '700',
  },
  evalStatusPill: {
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.sm,
  },
  evalStatusText: {
    fontSize: 10.5,
    fontWeight: '800',
  },
  remarksCard: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 5,
  },
  remarksHead: {
    fontSize: 11,
    fontWeight: '800',
  },
  remarksBody: {
    fontSize: 12.5,
    fontStyle: 'italic',
    lineHeight: 18,
    paddingLeft: 18,
  },
  attachmentHeader: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 0.6,
    color: palette.slate[400],
  },
  photoBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.sm,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  photoIconBox: {
    width: 28,
    height: 28,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
  },
  photoText: {
    flex: 1,
    fontSize: 12,
    fontWeight: '700',
  },
})

