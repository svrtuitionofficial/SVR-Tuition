import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { BackHandler, Platform, Pressable, ScrollView, StyleSheet, View } from 'react-native'
import Svg, { Circle, Defs, LinearGradient, Line, Path, Rect, Stop } from 'react-native-svg'
import {
  Archive,
  ArrowLeft,
  BookOpen,
  ChevronRight,
  CornerLeftUp,
  Download,
  Eye,
  FileSpreadsheet,
  FileText,
  Folder,
  FolderOpen,
  Home,
  Layers,
  Search,
  Sparkles,
  X,
} from 'lucide-react-native'
import { Badge, Button, EmptyState, ErrorState, Input, LoadingState, Reveal, Screen, SkeletonList, Tap, Text, useToast, type BadgeTone } from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { api, ApiError } from '../../lib/api'
import { downloadAndShare, openExternal } from '../../lib/files'
import { downloadMany, getSaveDirectory, saveToDevice } from '../../lib/downloads'
import type { StudentScreenProps } from '../../navigation/types'

type RootFolder = { id?: string; drive_folder_id: string; name: string; description?: string | null }
type DriveFolder = { id: string; name: string }
type DriveFile = { id: string; name: string; mimeType: string; webViewLink: string; webContentLink?: string; thumbnailLink?: string }
type Crumb = { id: string; name: string }

async function loadRoots(uid: string): Promise<RootFolder[]> {
  try {
    const { data: enr, error: enrErr } = await supabase
      .from('enrollments')
      .select('batch_id')
      .eq('student_id', uid)
      .eq('is_active', true)

    if (!enrErr) {
      const batchIds = (enr ?? []).map((e) => e.batch_id).filter(Boolean)
      let q = (supabase as any)
        .from('question_paper_assignments')
        .select('folder:question_paper_folders(*)')

      if (batchIds.length > 0) {
        q = q.or(`student_id.eq.${uid},batch_id.in.(${batchIds.join(',')})`)
      } else {
        q = q.eq('student_id', uid)
      }

      const { data: assignments, error: aErr } = await q
      if (!aErr && assignments && assignments.length > 0) {
        const foldersMap = new Map<string, RootFolder>()
        for (const a of assignments as any[]) {
          if (a.folder?.drive_folder_id) {
            foldersMap.set(a.folder.drive_folder_id, a.folder)
          }
        }
        if (foldersMap.size > 0) {
          return Array.from(foldersMap.values())
        }
      }
    }
  } catch {
    // Fall back to API route
  }

  try {
    const res = await api<{ folders: RootFolder[] }>('/api/student/question-papers')
    return res.folders ?? []
  } catch {
    return []
  }
}

function fileType(mime: string): { label: string; ext: string; tone: BadgeTone; color: string; bg: string; border: string; glow: string } {
  const m = mime.toLowerCase()
  if (m.includes('pdf')) {
    return { label: 'PDF Document', ext: 'PDF', tone: 'destructive', color: palette.rose[600], bg: 'rgba(244,63,94,0.12)', border: 'rgba(244,63,94,0.28)', glow: palette.rose[500] }
  }
  if (m.startsWith('image')) {
    return { label: 'Image Asset', ext: 'IMG', tone: 'success', color: palette.emerald[600], bg: 'rgba(16,185,129,0.12)', border: 'rgba(16,185,129,0.28)', glow: palette.emerald[500] }
  }
  if (m.includes('word') || m.includes('document')) {
    return { label: 'Word Document', ext: 'DOC', tone: 'primary', color: palette.blue[600], bg: 'rgba(59,130,246,0.12)', border: 'rgba(59,130,246,0.28)', glow: palette.blue[500] }
  }
  if (m.includes('sheet') || m.includes('excel')) {
    return { label: 'Spreadsheet', ext: 'XLS', tone: 'success', color: palette.emerald[600], bg: 'rgba(16,185,129,0.12)', border: 'rgba(16,185,129,0.28)', glow: palette.emerald[500] }
  }
  return { label: 'Study Document', ext: 'FILE', tone: 'violet', color: palette.indigo[600], bg: 'rgba(99,102,241,0.12)', border: 'rgba(99,102,241,0.28)', glow: palette.indigo[500] }
}

/** 3D Realistic Root Folder Vector SVG */
function MiniFolderSvg({ size = 30 }: { size?: number }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
      <Defs>
        <LinearGradient id="qf-back" x1="10" y1="12" x2="54" y2="52" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#1E40AF" />
          <Stop offset="1" stopColor="#1D4ED8" />
        </LinearGradient>
        <LinearGradient id="qf-front" x1="8" y1="20" x2="56" y2="52" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#3B82F6" />
          <Stop offset="0.5" stopColor="#2563EB" />
          <Stop offset="1" stopColor="#1D4ED8" />
        </LinearGradient>
      </Defs>

      <Path
        d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z"
        fill="url(#qf-back)"
      />
      <Rect x={16} y={18} width={32} height={22} rx={3} fill="#FFFFFF" fillOpacity={0.92} />
      <Path
        d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z"
        fill="url(#qf-front)"
      />
      <Path d="M12 24H52" stroke="#FFFFFF" strokeOpacity={0.4} strokeWidth={1.5} strokeLinecap="round" />
    </Svg>
  )
}

/** 3D Realistic Amber Subfolder Vector SVG */
function SubfolderVectorSvg({ size = 32 }: { size?: number }) {
  return (
    <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
      <Defs>
        <LinearGradient id="sf-back" x1="10" y1="12" x2="54" y2="52" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#B45309" />
          <Stop offset="1" stopColor="#D97706" />
        </LinearGradient>
        <LinearGradient id="sf-front" x1="8" y1="22" x2="56" y2="52" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#F59E0B" />
          <Stop offset="0.5" stopColor="#D97706" />
          <Stop offset="1" stopColor="#B45309" />
        </LinearGradient>
        <LinearGradient id="sf-sheet" x1="16" y1="14" x2="48" y2="38" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#FFFFFF" />
          <Stop offset="1" stopColor="#FEF3C7" />
        </LinearGradient>
      </Defs>

      {/* Back Tab and Shell */}
      <Path
        d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z"
        fill="url(#sf-back)"
      />
      {/* Peeking Document Sheet */}
      <Rect x={16} y={16} width={32} height={22} rx={3} fill="url(#sf-sheet)" />
      <Rect x={20} y={20} width={14} height={2.5} rx={1.25} fill="#D97706" fillOpacity={0.45} />
      <Rect x={20} y={25} width={22} height={2} rx={1} fill="#D97706" fillOpacity={0.3} />
      {/* Front Folder Flap with 3D Depth */}
      <Path
        d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z"
        fill="url(#sf-front)"
      />
      {/* Sheen Highlight */}
      <Path d="M12 24H52" stroke="#FFFFFF" strokeOpacity={0.55} strokeWidth={1.5} strokeLinecap="round" />
    </Svg>
  )
}

/** 3D Realistic Semantic File Vector SVG */
function File3DVectorSvg({ mimeType, size = 30 }: { mimeType: string; size?: number }) {
  const m = mimeType.toLowerCase()

  if (m.includes('pdf')) {
    return (
      <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="pdf-grad" x1="14" y1="8" x2="50" y2="56" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#F43F5E" />
            <Stop offset="1" stopColor="#BE123C" />
          </LinearGradient>
          <LinearGradient id="pdf-fold" x1="38" y1="8" x2="50" y2="20" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#FFE4E6" />
            <Stop offset="1" stopColor="#FDA4AF" />
          </LinearGradient>
        </Defs>
        <Path
          d="M16 8C13.7909 8 12 9.79086 12 12V52C12 54.2091 13.7909 56 16 56H48C50.2091 56 52 54.2091 52 52V22L38 8H16Z"
          fill="url(#pdf-grad)"
        />
        <Path d="M38 8V20C38 21.1046 38.8954 22 40 22H52L38 8Z" fill="url(#pdf-fold)" />
        <Rect x={20} y={26} width={18} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.8} />
        <Rect x={20} y={32} width={24} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.6} />
        <Rect x={18} y={39} width={28} height={11} rx={3} fill="#FFFFFF" />
        <Path
          d="M22 47V42H24.5C25.3 42 26 42.6 26 43.4C26 44.2 25.3 44.8 24.5 44.8H23.5V47H22ZM23.5 43.8H24.5C24.7 43.8 25 43.6 25 43.4C25 43.2 24.7 43 24.5 43H23.5V43.8ZM27.5 47V42H29.5C31 42 32 43 32 44.5C32 46 31 47 29.5 47H27.5ZM29 46H29.5C30.2 46 30.6 45.4 30.6 44.5C30.6 43.6 30.2 43 29.5 43H29V46ZM33.5 47V42H37V43H35V44H36.8V45H35V47H33.5Z"
          fill="#BE123C"
        />
      </Svg>
    )
  }

  if (m.startsWith('image')) {
    return (
      <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="img-grad" x1="12" y1="10" x2="52" y2="54" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#10B981" />
            <Stop offset="1" stopColor="#047857" />
          </LinearGradient>
        </Defs>
        <Rect x={12} y={10} width={40} height={44} rx={8} fill="url(#img-grad)" />
        <Rect x={16} y={14} width={32} height={36} rx={5} fill="#065F46" fillOpacity={0.4} />
        <Circle cx={24} cy={22} r={4} fill="#FDE68A" />
        <Path d="M18 42L28 29L35 37L40 31L46 42H18Z" fill="#A7F3D0" />
      </Svg>
    )
  }

  if (m.includes('sheet') || m.includes('excel')) {
    return (
      <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="xls-grad" x1="14" y1="8" x2="50" y2="56" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#059669" />
            <Stop offset="1" stopColor="#065F46" />
          </LinearGradient>
        </Defs>
        <Path
          d="M16 8C13.7909 8 12 9.79086 12 12V52C12 54.2091 13.7909 56 16 56H48C50.2091 56 52 54.2091 52 52V22L38 8H16Z"
          fill="url(#xls-grad)"
        />
        <Rect x={38} y={8} width={14} height={14} rx={2} fill="#A7F3D0" fillOpacity={0.4} />
        <Rect x={20} y={24} width={24} height={22} rx={3} fill="#FFFFFF" fillOpacity={0.92} />
        <Line x1={20} y1={31} x2={44} y2={31} stroke="#059669" strokeWidth={1.5} />
        <Line x1={20} y1={38} x2={44} y2={38} stroke="#059669" strokeWidth={1} strokeOpacity={0.5} />
        <Line x1={31} y1={24} x2={31} y2={46} stroke="#059669" strokeWidth={1} strokeOpacity={0.5} />
      </Svg>
    )
  }

  if (m.includes('word') || m.includes('document')) {
    return (
      <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="doc-grad" x1="14" y1="8" x2="50" y2="56" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#2563EB" />
            <Stop offset="1" stopColor="#1E40AF" />
          </LinearGradient>
        </Defs>
        <Path
          d="M16 8C13.7909 8 12 9.79086 12 12V52C12 54.2091 13.7909 56 16 56H48C50.2091 56 52 54.2091 52 52V22L38 8H16Z"
          fill="url(#doc-grad)"
        />
        <Rect x={38} y={8} width={14} height={14} rx={2} fill="#93C5FD" fillOpacity={0.4} />
        <Rect x={20} y={26} width={16} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.85} />
        <Rect x={20} y={32} width={24} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.85} />
        <Rect x={20} y={38} width={20} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.85} />
        <Rect x={20} y={44} width={14} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.85} />
      </Svg>
    )
  }

  return (
    <Svg width={size} height={size} viewBox="0 0 64 64" fill="none">
      <Defs>
        <LinearGradient id="file-grad" x1="14" y1="8" x2="50" y2="56" gradientUnits="userSpaceOnUse">
          <Stop stopColor="#6366F1" />
          <Stop offset="1" stopColor="#4338CA" />
        </LinearGradient>
      </Defs>
      <Path
        d="M16 8C13.7909 8 12 9.79086 12 12V52C12 54.2091 13.7909 56 16 56H48C50.2091 56 52 54.2091 52 52V22L38 8H16Z"
        fill="url(#file-grad)"
      />
      <Rect x={38} y={8} width={14} height={14} rx={2} fill="#C7D2FE" fillOpacity={0.4} />
      <Rect x={20} y={28} width={18} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.85} />
      <Rect x={20} y={35} width={24} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.7} />
      <Rect x={20} y={42} width={16} height={2.5} rx={1.25} fill="#FFFFFF" fillOpacity={0.5} />
    </Svg>
  )
}

export default function QuestionPapersScreen({ navigation }: StudentScreenProps<'StudentQuestionPapers'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [crumbs, setCrumbs] = useState<Crumb[]>([])
  const [search, setSearch] = useState('')
  const [progress, setProgress] = useState<{ current: number; total: number } | null>(null)
  const abortRef = useRef<AbortController | null>(null)
  const current = crumbs[crumbs.length - 1] ?? null

  const roots = useAsyncData(() => loadRoots(uid), { cacheKey: `question-papers:${uid}:root`, deps: [uid] })
  const contents = useAsyncData(
    async () => {
      if (!current) return null
      try {
        return await api<{ folders: DriveFolder[]; files: DriveFile[] }>(
          `/api/student/question-papers/${current.id}/contents`
        )
      } catch (e) {
        toast.error('Failed to fetch folder contents')
        throw e
      }
    },
    { cacheKey: current ? `question-papers:${uid}:contents:${current.id}` : undefined, deps: [current?.id], enabled: !!current }
  )

  useEffect(() => { setSearch('') }, [current?.id])
  useEffect(() => () => { abortRef.current?.abort() }, [])

  // Android hardware back press: navigate up one folder level before exiting screen
  useEffect(() => {
    if (crumbs.length === 0) return
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      setCrumbs((c) => c.slice(0, -1))
      return true
    })
    return () => sub.remove()
  }, [crumbs.length])

  const q = search.trim().toLowerCase()
  const rootList = useMemo(
    () => (roots.data ?? []).filter((f) => !q || f.name.toLowerCase().includes(q) || (f.description || '').toLowerCase().includes(q)),
    [roots.data, q]
  )
  const subfolders = useMemo(
    () => (contents.data?.folders ?? []).filter((f) => !q || f.name.toLowerCase().includes(q)),
    [contents.data, q]
  )
  const files = useMemo(
    () => (contents.data?.files ?? []).filter((f) => !q || f.name.toLowerCase().includes(q)),
    [contents.data, q]
  )

  const fileUrl = (f: DriveFile) => {
    const clean = f.name?.trim() ? (/\.[a-z0-9]+$/i.test(f.name) ? f.name.trim() : `${f.name.trim()}.pdf`) : `file-${f.id}.pdf`
    return { url: `/api/student/question-papers/download/${encodeURIComponent(clean)}?fileId=${f.id}`, name: clean }
  }

  const downloadFile = (f: DriveFile) => {
    const { url, name } = fileUrl(f)
    return downloadAndShare(url, name, { resolveRedirect: false }).catch((e) =>
      toast.error(e instanceof Error ? e.message : 'Download failed')
    )
  }

  const downloadZip = async () => {
    if (!current) return
    const safe = current.name.replace(/[^a-z0-9-_]+/gi, '_')
    const name = `${safe}-Papers.zip`
    try {
      await downloadAndShare(
        `/api/student/question-papers/${current.id}/download-all?name=${encodeURIComponent(current.name)}`,
        name,
        { resolveRedirect: false }
      )
      toast.success(`"${name}" downloading to your device Downloads folder! 📁`)
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'ZIP download failed')
    }
  }

  const downloadAll = useCallback(async () => {
    const list = contents.data?.files ?? []
    if (!list.length) return
    // Android: native folder picker once (remembered). iOS: files land in Files › SVR Tuition › downloads.
    const dir = await getSaveDirectory()
    const ctrl = new AbortController()
    abortRef.current = ctrl
    setProgress({ current: 0, total: list.length })
    try {
      const { files, failed, cancelled } = await downloadMany(
        list.map((f) => ({ ...fileUrl(f), resolveRedirect: false })),
        { signal: ctrl.signal, onProgress: (p) => setProgress({ current: p.done + p.failed, total: p.total }) }
      )
      const saved = await saveToDevice(files, dir)
      if (cancelled) toast.info('Download cancelled.', files.length ? `${files.length} file${files.length === 1 ? '' : 's'} kept.` : undefined)
      else if (failed) toast.error(`${failed} of ${list.length} files failed.`, `${files.length} saved — tap Download All again to retry.`)
      else if (dir) toast.success(`${saved} file${saved === 1 ? '' : 's'} saved to your device folder 📁`)
      else if (Platform.OS === 'ios') toast.success(`${files.length} files saved 📁`, 'Files app › On My iPhone › SVR Tuition › downloads')
      else toast.success(`${files.length} files saved in the app 📁`, 'Available offline — tap a file to open or share it.')
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Download failed')
    } finally {
      setProgress(null)
      abortRef.current = null
    }
  }, [contents.data, toast])

  const loading = current ? contents.loading && !contents.data : roots.loading && !roots.data
  const error = current ? contents.error && !contents.data : roots.error && !roots.data
  const refreshing = current ? contents.refreshing : roots.refreshing
  const refresh = current ? contents.refresh : roots.refresh

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {/* 1. Top High-End Segmented Navigation Bar */}
      <View style={styles.topNavRow}>
        <Tap
          onPress={() => current ? setCrumbs((c) => c.slice(0, -1)) : navigation.navigate('StudentTabs', { screen: 'StudentPapers' })}
          style={[styles.navPill, { backgroundColor: colors.card, borderColor: isDark ? colors.cardBorder : palette.slate[200] }]}
          accessibilityRole="button"
        >
          <ArrowLeft size={14} color={colors.foreground} />
          <Text style={[styles.navPillText, { color: colors.foreground }]}>
            {current ? 'Back' : 'Papers Hub'}
          </Text>
        </Tap>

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
          <View
            style={[
              styles.segmentedActiveItem,
              shadow.card,
              {
                backgroundColor: colors.card,
                borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
              },
            ]}
          >
            <FolderOpen size={13} color={palette.blue[isDark ? 400 : 600]} />
            <Text style={[styles.segmentedActiveText, { color: palette.blue[isDark ? 400 : 600] }]}>
              Question Papers
            </Text>
          </View>

          <Tap
            onPress={() => navigation.replace('StudentTestPapers')}
            style={styles.segmentedInactiveItem}
            accessibilityRole="button"
          >
            <Layers size={13} color={colors.mutedForeground} />
            <Text style={[styles.segmentedInactiveText, { color: colors.mutedForeground }]}>
              Test Papers
            </Text>
          </Tap>
        </View>
      </View>

      {/* 2. Futuristic Glowing Ambient Header Card */}
      {(() => {
        const isInside = !!current
        const isSubfolder = crumbs.length > 1
        const parentCrumb = isSubfolder ? crumbs[crumbs.length - 2] : null

        return (
          <View
            style={[
              styles.heroCard,
              shadow.card,
              {
                backgroundColor: isDark
                  ? isSubfolder
                    ? 'rgba(45,28,15,0.45)'
                    : 'rgba(30,27,75,0.45)'
                  : isSubfolder
                  ? '#fffdfa'
                  : '#f6f9fe',
                borderColor: isDark
                  ? isSubfolder
                    ? 'rgba(245,158,11,0.3)'
                    : 'rgba(59,130,246,0.25)'
                  : isSubfolder
                  ? palette.amber[200]
                  : palette.blue[200],
              },
            ]}
          >
            {/* Ambient Lighting Orbs */}
            <View
              style={[
                styles.ambientOrb,
                styles.heroOrbRight,
                {
                  backgroundColor: isSubfolder ? palette.amber[500] : palette.blue[500],
                  opacity: isDark ? 0.16 : 0.1,
                },
              ]}
              pointerEvents="none"
            />
            <View
              style={[
                styles.ambientOrb,
                styles.heroOrbLeft,
                {
                  backgroundColor: isSubfolder ? palette.orange[500] : palette.cyan[500],
                  opacity: isDark ? 0.12 : 0.08,
                },
              ]}
              pointerEvents="none"
            />

            <View style={styles.heroRow}>
              {/* 3D Vector Folder Icon Box */}
              <View
                style={[
                  styles.heroIconSquircle,
                  shadow.card,
                  {
                    backgroundColor: isSubfolder
                      ? isDark ? 'rgba(245,158,11,0.18)' : '#fffbeb'
                      : isDark ? 'rgba(59,130,246,0.16)' : '#eff6ff',
                    borderColor: isSubfolder
                      ? isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200]
                      : isDark ? 'rgba(59,130,246,0.35)' : palette.blue[200],
                  },
                ]}
              >
                {isSubfolder ? <SubfolderVectorSvg size={28} /> : <MiniFolderSvg size={30} />}
              </View>

              <View style={{ flex: 1, gap: 3 }}>
                <View style={styles.heroTagRow}>
                  <Text style={[styles.heroHeading, { color: colors.foreground }]} numberOfLines={1}>
                    {current?.name || 'Question Papers'}
                  </Text>
                  <View
                    style={[
                      styles.heroBadge,
                      {
                        backgroundColor: isSubfolder
                          ? isDark ? 'rgba(245,158,11,0.2)' : palette.amber[50]
                          : isInside
                          ? isDark ? 'rgba(59,130,246,0.18)' : palette.blue[50]
                          : isDark ? 'rgba(99,102,241,0.18)' : palette.indigo[50],
                        borderColor: isSubfolder
                          ? isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200]
                          : isInside
                          ? isDark ? 'rgba(59,130,246,0.35)' : palette.blue[200]
                          : isDark ? 'rgba(99,102,241,0.35)' : palette.indigo[200],
                      },
                    ]}
                  >
                    <Text
                      style={[
                        styles.heroBadgeText,
                        {
                          color: isSubfolder
                            ? palette.amber[isDark ? 300 : 700]
                            : isInside
                            ? palette.blue[isDark ? 300 : 700]
                            : palette.indigo[isDark ? 300 : 700],
                        },
                      ]}
                    >
                      {isSubfolder ? `SUBFOLDER • LVL ${crumbs.length}` : isInside ? 'COLLECTION' : 'QUESTION BANK'}
                    </Text>
                  </View>
                </View>

                {/* Subtitle & Context */}
                {isSubfolder && parentCrumb ? (
                  <Pressable
                    onPress={() => setCrumbs((c) => c.slice(0, -1))}
                    style={styles.heroParentLink}
                    accessibilityRole="button"
                    accessibilityLabel={`Up to ${parentCrumb.name}`}
                  >
                    <CornerLeftUp size={11} color={palette.amber[isDark ? 400 : 600]} />
                    <Text style={[styles.heroParentText, { color: palette.amber[isDark ? 400 : 700] }]} numberOfLines={1}>
                      Inside: {parentCrumb.name}
                    </Text>
                  </Pressable>
                ) : (
                  <Text variant="caption" tone="muted">
                    {isInside
                      ? 'Folder documents & academic sub-collections'
                      : `${rootList.length} assigned question paper collections`}
                  </Text>
                )}

                {/* Live Count Stat Badges */}
                {isInside && (
                  <View style={styles.heroStatsRow}>
                    <View
                      style={[
                        styles.heroStatChip,
                        {
                          backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                          borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                        },
                      ]}
                    >
                      <Folder size={11} color={palette.amber[isDark ? 400 : 600]} />
                      <Text style={[styles.heroStatText, { color: colors.foreground }]}>
                        {subfolders.length} {subfolders.length === 1 ? 'Subfolder' : 'Subfolders'}
                      </Text>
                    </View>

                    <View
                      style={[
                        styles.heroStatChip,
                        {
                          backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                          borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                        },
                      ]}
                    >
                      <FileText size={11} color={palette.blue[isDark ? 400 : 600]} />
                      <Text style={[styles.heroStatText, { color: colors.foreground }]}>
                        {files.length} {files.length === 1 ? 'Document' : 'Documents'}
                      </Text>
                    </View>
                  </View>
                )}
              </View>
            </View>
          </View>
        )
      })()}

      {/* 3. Modern Breadcrumb Navigation Trail */}
      {current && (
        <View style={{ gap: 6, marginBottom: spacing.xs }}>
          <ScrollView
            horizontal
            showsHorizontalScrollIndicator={false}
            contentContainerStyle={styles.crumbRow}
          >
            <Pressable
              onPress={() => setCrumbs([])}
              style={[
                styles.crumbChip,
                {
                  backgroundColor: isDark ? 'rgba(59,130,246,0.15)' : palette.blue[50],
                  borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                },
              ]}
              accessibilityRole="button"
              accessibilityLabel="Navigate to Root Collections"
            >
              <Home size={12} color={palette.blue[isDark ? 300 : 600]} />
              <Text style={[styles.crumbText, { color: palette.blue[isDark ? 300 : 600], fontWeight: '800' }]}>
                Root
              </Text>
            </Pressable>

            {crumbs.map((c, i) => {
              const isLast = i === crumbs.length - 1
              return (
                <React.Fragment key={c.id}>
                  <ChevronRight size={13} color={colors.mutedForeground} />
                  <Pressable
                    onPress={() => setCrumbs((all) => all.slice(0, i + 1))}
                    style={[
                      styles.crumbChip,
                      {
                        backgroundColor: isLast
                          ? palette.blue[600]
                          : isDark
                          ? 'rgba(255,255,255,0.06)'
                          : palette.slate[100],
                        borderColor: isLast
                          ? palette.blue[600]
                          : isDark
                          ? 'rgba(255,255,255,0.1)'
                          : palette.slate[200],
                      },
                    ]}
                    accessibilityRole="button"
                    accessibilityLabel={`Navigate to folder ${c.name}`}
                  >
                    <FolderOpen size={11} color={isLast ? palette.white : colors.mutedForeground} />
                    <Text
                      style={[
                        styles.crumbText,
                        {
                          color: isLast ? palette.white : isDark ? palette.slate[300] : palette.slate[700],
                          fontWeight: isLast ? '800' : '600',
                        },
                      ]}
                      numberOfLines={1}
                    >
                      {c.name}
                    </Text>
                  </Pressable>
                </React.Fragment>
              )
            })}
          </ScrollView>

          {/* Quick "Up One Level" Shortcut Pill (when inside subfolders) */}
          {crumbs.length > 1 && (
            <Pressable
              onPress={() => setCrumbs((c) => c.slice(0, -1))}
              style={[
                styles.upOnePill,
                {
                  backgroundColor: isDark ? 'rgba(245,158,11,0.1)' : '#fefce8',
                  borderColor: isDark ? 'rgba(245,158,11,0.25)' : palette.amber[200],
                },
              ]}
              accessibilityRole="button"
            >
              <CornerLeftUp size={12} color={palette.amber[isDark ? 400 : 700]} />
              <Text style={[styles.upOneText, { color: palette.amber[isDark ? 300 : 800] }]} numberOfLines={1}>
                Up to "{crumbs[crumbs.length - 2].name}"
              </Text>
            </Pressable>
          )}
        </View>
      )}

      {/* 4. Sleek Search Input */}
      <Input
        placeholder={current ? 'Search files & subfolders in this directory...' : 'Search question paper folders...'}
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

      {/* 5. Content Views */}
      {loading ? (
        <View style={{ gap: spacing.md }}>
          <SkeletonList count={5} />
        </View>
      ) : error ? (
        <ErrorState error={current ? contents.error : roots.error} onRetry={current ? contents.refetch : roots.refetch} />
      ) : !current ? (
        /* ===== ROOT COLLECTIONS LIST ===== */
        rootList.length === 0 ? (
          <EmptyState
            title="No question folders found"
            description={search ? 'No folders match your search query.' : 'No question paper folders have been assigned to your batch yet.'}
            icon={<Folder size={28} color={colors.mutedForeground} />}
          />
        ) : (
          <Reveal style={{ gap: spacing.md }}>
            {rootList.map((f) => (
              <Tap
                key={f.drive_folder_id}
                onPress={() => setCrumbs([{ id: f.drive_folder_id, name: f.name }])}
                accessibilityRole="button"
                accessibilityLabel={`${f.name}, collection folder`}
                containerStyle={{ width: '100%' }}
                style={[
                  styles.folderCard,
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
                    styles.folderGlow,
                    { backgroundColor: palette.blue[500], opacity: isDark ? 0.12 : 0.08 },
                  ]}
                  pointerEvents="none"
                />

                <View style={styles.folderRow}>
                  {/* 3D Root Folder Squircle */}
                  <View
                    style={[
                      styles.folderIconBox,
                      shadow.card,
                      {
                        backgroundColor: isDark ? 'rgba(59,130,246,0.14)' : '#eff6ff',
                        borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                      },
                    ]}
                  >
                    <MiniFolderSvg size={28} />
                  </View>

                  <View style={{ flex: 1, gap: 3 }}>
                    <View style={styles.folderTitleRow}>
                      <Text style={[styles.folderTitle, { color: colors.foreground }]} numberOfLines={1}>
                        {f.name}
                      </Text>
                      <View
                        style={[
                          styles.cardBadge,
                          {
                            backgroundColor: isDark ? 'rgba(59,130,246,0.15)' : palette.blue[50],
                            borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                          },
                        ]}
                      >
                        <Text style={[styles.cardBadgeText, { color: palette.blue[isDark ? 400 : 700] }]}>
                          COLLECTION
                        </Text>
                      </View>
                    </View>

                    {f.description ? (
                      <Text variant="caption" tone="muted" numberOfLines={2}>
                        {f.description}
                      </Text>
                    ) : null}
                  </View>

                  {/* Right Arrow Button */}
                  <View
                    style={[
                      styles.arrowPill,
                      {
                        backgroundColor: isDark ? 'rgba(59,130,246,0.12)' : palette.blue[50],
                      },
                    ]}
                  >
                    <ChevronRight size={18} color={palette.blue[isDark ? 400 : 600]} />
                  </View>
                </View>
              </Tap>
            ))}
          </Reveal>
        )
      ) : subfolders.length === 0 && files.length === 0 ? (
        /* ===== DEDICATED HIGH-END EMPTY DIRECTORY STATE ===== */
        <View
          style={[
            styles.emptyDirCard,
            shadow.card,
            {
              backgroundColor: colors.card,
              borderColor: isDark ? colors.cardBorder : palette.slate[200],
            },
          ]}
        >
          <View
            style={[
              styles.emptyIconSquircle,
              {
                backgroundColor: isDark ? 'rgba(245,158,11,0.14)' : '#fffbeb',
                borderColor: isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200],
              },
            ]}
          >
            {crumbs.length > 1 ? <SubfolderVectorSvg size={36} /> : <MiniFolderSvg size={36} />}
          </View>

          <Text style={[styles.emptyDirTitle, { color: colors.foreground }]}>
            {crumbs.length > 1 ? 'Subfolder is Empty' : 'Folder is Empty'}
          </Text>

          <Text style={[styles.emptyDirSub, { color: colors.mutedForeground }]}>
            {search
              ? `No documents or subfolders match "${search}".`
              : `No question papers or subfolders found inside "${current.name}".`}
          </Text>

          <Pressable
            onPress={() => (crumbs.length > 1 ? setCrumbs((c) => c.slice(0, -1)) : setCrumbs([]))}
            style={[styles.emptyDirBtn, { backgroundColor: palette.blue[600] }]}
            accessibilityRole="button"
          >
            <CornerLeftUp size={15} color={palette.white} />
            <Text style={styles.emptyDirBtnText}>
              {crumbs.length > 1
                ? `Up to "${crumbs[crumbs.length - 2].name}"`
                : 'Back to All Collections'}
            </Text>
          </Pressable>
        </View>
      ) : (
        /* ===== FOLDER CONTENTS: SUBFOLDERS + FILES ===== */
        <View style={{ gap: spacing.lg }}>
          {/* Subfolders Grid */}
          {subfolders.length > 0 && (
            <View style={{ gap: spacing.sm }}>
              <View style={styles.sectionHeaderRow}>
                <View
                  style={[
                    styles.sectionIconBadge,
                    {
                      backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50],
                      borderColor: isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200],
                    },
                  ]}
                >
                  <Folder size={13} color={palette.amber[600]} />
                </View>
                <Text variant="label" tone="muted" style={styles.sectionHeaderText}>
                  SUBFOLDERS ({subfolders.length})
                </Text>
              </View>

              <View style={{ gap: spacing.sm }}>
                {subfolders.map((sf) => (
                  <Tap
                    key={sf.id}
                    onPress={() => setCrumbs((c) => [...c, { id: sf.id, name: sf.name }])}
                    accessibilityRole="button"
                    accessibilityLabel={`${sf.name}, subfolder`}
                    containerStyle={{ width: '100%' }}
                    style={[
                      styles.subfolderCard,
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
                        styles.sfGlow,
                        { backgroundColor: palette.amber[500], opacity: isDark ? 0.12 : 0.08 },
                      ]}
                      pointerEvents="none"
                    />

                    {/* 3D Realistic Amber Subfolder Icon */}
                    <View
                      style={[
                        styles.subfolderIconBox,
                        shadow.card,
                        {
                          backgroundColor: isDark ? 'rgba(245,158,11,0.14)' : '#fffbeb',
                          borderColor: isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200],
                        },
                      ]}
                    >
                      <SubfolderVectorSvg size={28} />
                    </View>

                    {/* Middle Info Column */}
                    <View style={{ flex: 1, gap: 2 }}>
                      <View style={styles.sfTitleRow}>
                        <Text style={[styles.subfolderTitle, { color: colors.foreground }]} numberOfLines={1}>
                          {sf.name}
                        </Text>
                        <View
                          style={[
                            styles.sfBadge,
                            {
                              backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50],
                              borderColor: isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200],
                            },
                          ]}
                        >
                          <Text style={[styles.sfBadgeText, { color: palette.amber[isDark ? 400 : 700] }]}>
                            SUBFOLDER
                          </Text>
                        </View>
                      </View>
                    </View>

                    {/* Right Chevron Action */}
                    <View
                      style={[
                        styles.sfArrowPill,
                        {
                          backgroundColor: isDark ? 'rgba(245,158,11,0.12)' : palette.amber[50],
                        },
                      ]}
                    >
                      <ChevronRight size={17} color={palette.amber[isDark ? 400 : 600]} />
                    </View>
                  </Tap>
                ))}
              </View>
            </View>
          )}

          {/* Files List */}
          {files.length > 0 && (
            <View style={{ gap: spacing.sm }}>
              {/* Batch Action Toolbar */}
              <View style={styles.batchToolbar}>
                <View style={styles.batchLeftRow}>
                  <View
                    style={[
                      styles.sectionIconBadge,
                      {
                        backgroundColor: isDark ? 'rgba(59,130,246,0.15)' : palette.blue[50],
                        borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                      },
                    ]}
                  >
                    <FileText size={13} color={palette.blue[600]} />
                  </View>
                  <Text variant="label" tone="muted" style={styles.sectionHeaderText}>
                    DOCUMENTS & PAPERS ({files.length})
                  </Text>
                </View>

                <View style={styles.batchBtnRow}>
                  {progress ? (
                    <Button
                      title="Cancel"
                      size="sm"
                      variant="outline"
                      onPress={() => abortRef.current?.abort()}
                    />
                  ) : null}
                  <Button
                    title="ZIP"
                    size="sm"
                    variant="outline"
                    onPress={downloadZip}
                    disabled={!!progress}
                    icon={<Archive size={13} color={colors.foreground} />}
                  />
                  <Button
                    title={progress ? `Saving ${progress.current}/${progress.total}...` : 'Download All'}
                    size="sm"
                    onPress={downloadAll}
                    disabled={!!progress}
                    loading={false}
                    icon={<Download size={13} color={palette.white} />}
                    style={{ backgroundColor: palette.blue[600] }}
                  />
                </View>
              </View>

              {/* Active Download Progress Card */}
              {progress && (
                <View
                  style={[
                    styles.progressCard,
                    shadow.card,
                    {
                      backgroundColor: colors.card,
                      borderColor: palette.blue[isDark ? 500 : 400],
                    },
                  ]}
                >
                  <View style={styles.progressHeaderRow}>
                    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                      <Download size={14} color={palette.blue[600]} />
                      <Text style={[styles.progressTitle, { color: colors.foreground }]}>
                        Saving {progress.current} of {progress.total} documents...
                      </Text>
                    </View>
                    <Text style={[styles.progressPercent, { color: palette.blue[isDark ? 400 : 600] }]}>
                      {progress.total > 0 ? Math.round((progress.current / progress.total) * 100) : 0}%
                    </Text>
                  </View>
                  <View
                    style={[
                      styles.progressBarTrack,
                      { backgroundColor: isDark ? 'rgba(255,255,255,0.08)' : palette.slate[200] },
                    ]}
                  >
                    <View
                      style={[
                        styles.progressBarFill,
                        {
                          width: `${progress.total > 0 ? (progress.current / progress.total) * 100 : 0}%`,
                          backgroundColor: palette.blue[600],
                        },
                      ]}
                    />
                  </View>
                </View>
              )}

              {/* Individual File Cards */}
              <Reveal style={{ gap: spacing.sm }}>
                {files.map((file) => {
                  const t = fileType(file.mimeType)
                  return (
                    <View
                      key={file.id}
                      style={[
                        styles.fileCard,
                        shadow.card,
                        {
                          backgroundColor: colors.card,
                          borderColor: isDark ? colors.cardBorder : palette.slate[200],
                        },
                      ]}
                    >
                      {/* Ambient File Glow Orb */}
                      <View
                        style={[
                          styles.ambientOrb,
                          styles.fileGlow,
                          { backgroundColor: t.glow, opacity: isDark ? 0.12 : 0.07 },
                        ]}
                        pointerEvents="none"
                      />

                      {/* Left 3D Vector File Icon */}
                      <View
                        style={[
                          styles.fileIconBox,
                          shadow.card,
                          {
                            backgroundColor: t.bg,
                            borderColor: t.border,
                          },
                        ]}
                      >
                        <File3DVectorSvg mimeType={file.mimeType} size={28} />
                      </View>

                      {/* Middle File Info */}
                      <View style={{ flex: 1, gap: 3, minWidth: 0 }}>
                        <Text style={[styles.fileName, { color: colors.foreground }]} numberOfLines={2}>
                          {file.name}
                        </Text>
                        <View style={styles.fileTagRow}>
                          <View
                            style={[
                              styles.fileBadge,
                              {
                                backgroundColor: t.bg,
                                borderColor: t.border,
                              },
                            ]}
                          >
                            <Text style={[styles.fileBadgeText, { color: t.color }]}>
                              {t.label}
                            </Text>
                          </View>

                          <View
                            style={[
                              styles.fileExtBadge,
                              {
                                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                              },
                            ]}
                          >
                            <Text style={[styles.fileExtText, { color: colors.mutedForeground }]}>
                              .{t.ext}
                            </Text>
                          </View>
                        </View>
                      </View>

                      {/* Right Action Buttons */}
                      <View style={styles.fileActions}>
                        <Tap
                          onPress={() => openExternal(file.webViewLink)}
                          style={[
                            styles.actionBtn,
                            shadow.card,
                            {
                              backgroundColor: isDark ? 'rgba(59,130,246,0.15)' : palette.blue[50],
                              borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
                            },
                          ]}
                          accessibilityRole="button"
                          accessibilityLabel={`View ${file.name}`}
                        >
                          <Eye size={16} color={palette.blue[isDark ? 300 : 600]} />
                        </Tap>

                        <Tap
                          onPress={() => downloadFile(file)}
                          style={[
                            styles.actionBtn,
                            shadow.card,
                            {
                              backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50],
                              borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                            },
                          ]}
                          accessibilityRole="button"
                          accessibilityLabel={`Download ${file.name}`}
                        >
                          <Download size={16} color={palette.emerald[isDark ? 400 : 600]} />
                        </Tap>
                      </View>
                    </View>
                  )
                })}
              </Reveal>
            </View>
          )}
        </View>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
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
    width: 52,
    height: 52,
    borderRadius: 16,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  heroTagRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  heroHeading: {
    fontSize: 18,
    fontWeight: '900',
    letterSpacing: -0.3,
    flexShrink: 1,
  },
  heroBadge: {
    paddingHorizontal: 8,
    paddingVertical: 2.5,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  heroBadgeText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.8,
  },
  heroParentLink: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingVertical: 1,
  },
  heroParentText: {
    fontSize: 11,
    fontWeight: '700',
  },
  heroStatsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    marginTop: 2,
  },
  heroStatChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  heroStatText: {
    fontSize: 10,
    fontWeight: '700',
  },
  crumbRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingVertical: 2,
  },
  crumbChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 11,
    paddingVertical: 6,
    borderRadius: radius.full,
    borderWidth: 1,
    maxWidth: 160,
  },
  crumbText: {
    fontSize: 11,
  },
  upOnePill: {
    flexDirection: 'row',
    alignItems: 'center',
    alignSelf: 'flex-start',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 4.5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  upOneText: {
    fontSize: 11,
    fontWeight: '700',
  },
  folderCard: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
  },
  folderGlow: {
    top: -15,
    right: -15,
    width: 110,
    height: 110,
  },
  folderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    zIndex: 1,
  },
  folderIconBox: {
    width: 48,
    height: 48,
    borderRadius: 15,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  folderTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  folderTitle: {
    fontSize: 15,
    fontWeight: '900',
    letterSpacing: -0.2,
    flexShrink: 1,
  },
  cardBadge: {
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  cardBadgeText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  arrowPill: {
    width: 36,
    height: 36,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  sectionHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 2,
  },
  sectionIconBadge: {
    width: 22,
    height: 22,
    borderRadius: 7,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  sectionHeaderText: {
    fontSize: 11,
    fontWeight: '800',
    letterSpacing: 0.8,
  },
  subfolderCard: {
    position: 'relative',
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
  },
  sfGlow: {
    top: -10,
    right: -10,
    width: 90,
    height: 90,
  },
  subfolderIconBox: {
    width: 46,
    height: 46,
    borderRadius: 14,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    zIndex: 1,
  },
  sfTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  subfolderTitle: {
    fontSize: 14,
    fontWeight: '900',
    letterSpacing: -0.1,
    flexShrink: 1,
  },
  sfBadge: {
    paddingHorizontal: 6,
    paddingVertical: 1.5,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  sfBadgeText: {
    fontSize: 8.5,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  sfArrowPill: {
    width: 34,
    height: 34,
    borderRadius: 11,
    alignItems: 'center',
    justifyContent: 'center',
    zIndex: 1,
  },
  batchToolbar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    flexWrap: 'wrap',
    gap: spacing.xs,
  },
  batchLeftRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  batchBtnRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  progressCard: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 8,
  },
  progressHeaderRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  progressTitle: {
    fontSize: 12,
    fontWeight: '800',
  },
  progressPercent: {
    fontSize: 12,
    fontWeight: '900',
  },
  progressBarTrack: {
    height: 6,
    borderRadius: 3,
    overflow: 'hidden',
  },
  progressBarFill: {
    height: '100%',
    borderRadius: 3,
  },
  fileCard: {
    position: 'relative',
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
  },
  fileGlow: {
    top: -10,
    right: -10,
    width: 90,
    height: 90,
  },
  fileIconBox: {
    width: 48,
    height: 48,
    borderRadius: 15,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    zIndex: 1,
  },
  fileName: {
    fontSize: 13.5,
    fontWeight: '800',
    letterSpacing: -0.1,
    lineHeight: 18,
  },
  fileTagRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    flexWrap: 'wrap',
  },
  fileBadge: {
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  fileBadgeText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.4,
  },
  fileExtBadge: {
    paddingHorizontal: 6,
    paddingVertical: 2,
    borderRadius: radius.sm,
    borderWidth: 1,
  },
  fileExtText: {
    fontSize: 9,
    fontWeight: '700',
  },
  fileActions: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    zIndex: 1,
  },
  actionBtn: {
    width: 38,
    height: 38,
    borderRadius: 12,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },
  emptyDirCard: {
    alignItems: 'center',
    justifyContent: 'center',
    padding: spacing.xxl,
    borderRadius: radius.xxl,
    borderWidth: 1,
    gap: spacing.sm,
    marginVertical: spacing.md,
  },
  emptyIconSquircle: {
    width: 64,
    height: 64,
    borderRadius: 20,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 4,
  },
  emptyDirTitle: {
    fontSize: 16,
    fontWeight: '900',
    letterSpacing: -0.2,
  },
  emptyDirSub: {
    fontSize: 12,
    textAlign: 'center',
    maxWidth: 260,
    lineHeight: 17,
  },
  emptyDirBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 14,
    paddingVertical: 8,
    borderRadius: radius.xl,
    marginTop: 6,
  },
  emptyDirBtnText: {
    color: palette.white,
    fontSize: 12,
    fontWeight: '800',
  },
})
