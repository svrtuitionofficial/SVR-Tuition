import React, { useCallback, useMemo, useState } from 'react'
import {
  ActivityIndicator,
  Image,
  Platform,
  Pressable,
  RefreshControl,
  ScrollView,
  StyleSheet,
  View,
} from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { WebView } from 'react-native-webview'
import {
  AlertCircle,
  ArrowLeft,
  Award,
  BookOpen,
  CalendarDays,
  CheckCircle2,
  Clock,
  Download,
  Eye,
  FileText,
  Maximize2,
  Paperclip,
  PenLine,
  RefreshCw,
  RotateCcw,
  Sparkles,
  Upload,
  X,
} from 'lucide-react-native'
import {
  Badge,
  Button,
  Card,
  ErrorState,
  LoadingState,
  Reveal,
  Screen,
  Sheet,
  Tap,
  Text,
  useToast,
} from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { resolveFileUrl } from '../../lib/api'
import { openFile } from '../../lib/files'
import { pickAttachment, uploadFile } from '../../lib/upload'
import { validateFile, type PickedFile } from '../../lib/file-validation'
import { sendOrQueue } from '../../lib/offline-queue'
import type { StudentScreenProps } from '../../navigation/types'
import { getDueStatus, getSubjectTheme } from './HomeworkScreen'

type HomeworkView = {
  id: string
  title: string
  description: string | null
  batch_id: string
  student_id: string | null
  due_date: string | null
  file_url: string | null
  homework_type: 'study' | 'write'
}

type SubmissionView = {
  id: string
  file_url: string | null
  submitted_at: string
  grade: string | null
  feedback: string | null
}

const ACCEPT = ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png']

function isImageFile(url: string | null): boolean {
  if (!url) return false
  const clean = url.split('?')[0].toLowerCase()
  return /\.(png|jpe?g|webp|gif|svg)$/i.test(clean)
}

function fmtDate(d: string) {
  return new Date(d).toLocaleDateString('en-US', {
    month: 'short',
    day: 'numeric',
    year: 'numeric',
  })
}

async function loadHomeworkView(id: string, uid: string) {
  const { data: hw, error } = await supabase
    .from('homework')
    .select('id, title, description, batch_id, student_id, due_date, file_url, homework_type')
    .eq('id', id)
    .single()

  if (error || !hw) throw new Error('Assignment not found.')
  const homework = hw as HomeworkView
  if (homework.student_id && homework.student_id !== uid) {
    throw new Error('You are not authorized to view this assignment.')
  }
  if (!homework.student_id) {
    const { data: enr } = await supabase
      .from('enrollments')
      .select('id')
      .eq('student_id', uid)
      .eq('batch_id', homework.batch_id)
      .eq('is_active', true)
      .maybeSingle()
    if (!enr) throw new Error('You are not authorized to view this assignment.')
  }

  const [batchRes, subRes] = await Promise.all([
    supabase.from('batches').select('id, name, subject').eq('id', homework.batch_id).maybeSingle(),
    supabase
      .from('homework_submissions')
      .select('id, file_url, submitted_at, grade, feedback')
      .eq('student_id', uid)
      .eq('homework_id', id)
      .order('submitted_at', { ascending: false })
      .maybeSingle(),
  ])

  let materialUrl: string | null = null
  if (homework.file_url) {
    try {
      materialUrl = await resolveFileUrl(`/api/student/homework/${id}/material`)
    } catch {
      // Fallback
    }
  }

  return {
    homework,
    batch: batchRes.data,
    submission: (subRes.data as SubmissionView) ?? null,
    materialUrl,
  }
}

export default function HomeworkViewScreen({
  navigation,
  route,
}: StudentScreenProps<'StudentHomeworkView'>) {
  const { id } = route.params
  const insets = useSafeAreaInsets()
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id

  const { data, loading, error, refetch, refreshing, refresh } = useAsyncData(
    () => loadHomeworkView(id, uid),
    { deps: [id, uid] }
  )
  const pull = usePullRefresh(refresh, refreshing)

  const [webError, setWebError] = useState(false)
  const [submitSheetOpen, setSubmitSheetOpen] = useState(false)
  const [selectedFile, setSelectedFile] = useState<PickedFile | null>(null)
  const [uploading, setUploading] = useState(false)
  const [imageLightbox, setImageLightbox] = useState(false)

  const materialRoute = `/api/student/homework/${id}/material`

  const handlePickFile = async () => {
    const f = await pickAttachment({ documentExtensions: ACCEPT })
    if (!f) return
    const v = validateFile(f, 'homework_submission')
    if (!v.valid) {
      toast.error(v.error || 'Invalid file')
      return
    }
    setSelectedFile(f)
  }

  const handleConfirmSubmit = async () => {
    if (!selectedFile) return
    setUploading(true)
    try {
      const up = await uploadFile(selectedFile, 'homework_submission', uid)
      const res = await sendOrQueue(
        '/api/student/homework/submit',
        { homeworkId: id, fileUrl: up.url },
        {
          kind: 'homework-submit',
          clientId: id,
          label: `Homework: ${data?.homework.title ?? 'Assignment'} submission`,
        }
      )
      if (res.queued) {
        toast.info('You are offline. Submission queued for sync.')
      } else {
        toast.success('Homework submitted successfully!')
      }
      setSubmitSheetOpen(false)
      setSelectedFile(null)
      await refetch()
    } catch (e) {
      const msg = e instanceof Error ? e.message : 'Failed to submit homework'
      toast.error(
        /google drive is required/i.test(msg)
          ? 'Google Drive is not configured. Please contact admin.'
          : msg
      )
    } finally {
      setUploading(false)
    }
  }

  if (loading && !data) {
    return (
      <Screen scroll={false} padded={false}>
        <View style={[styles.topHeader, { paddingTop: Math.max(insets.top, 12) }]}>
          <Pressable onPress={() => navigation.goBack()} style={styles.backBtn} hitSlop={8}>
            <ArrowLeft size={18} color={colors.foreground} />
          </Pressable>
          <Text style={[styles.topHeaderTitle, { color: colors.foreground }]}>Loading...</Text>
          <View style={{ width: 36 }} />
        </View>
        <LoadingState label="Loading assignment material..." />
      </Screen>
    )
  }

  if (error || !data) {
    return (
      <Screen scroll={false} padded={false}>
        <View style={[styles.topHeader, { paddingTop: Math.max(insets.top, 12) }]}>
          <Pressable onPress={() => navigation.goBack()} style={styles.backBtn} hitSlop={8}>
            <ArrowLeft size={18} color={colors.foreground} />
          </Pressable>
          <Text style={[styles.topHeaderTitle, { color: colors.foreground }]}>Assignment</Text>
          <View style={{ width: 36 }} />
        </View>
        <ErrorState title="Unable to open assignment" error={error} onRetry={refetch} />
      </Screen>
    )
  }

  const { homework, batch, submission, materialUrl } = data
  const write = homework.homework_type === 'write'
  const due = getDueStatus(homework.due_date)
  const subTheme = getSubjectTheme(batch?.subject, isDark)
  const isImage = isImageFile(materialUrl || homework.file_url)

  const googleViewerUrl = materialUrl
    ? `https://docs.google.com/gview?embedded=true&url=${encodeURIComponent(materialUrl)}`
    : null

  return (
    <Screen scroll={false} padded={false}>
      {/* 1. Immersive Top Navigation Bar */}
      <View
        style={[
          styles.topHeader,
          {
            paddingTop: Math.max(insets.top, 12),
            backgroundColor: colors.card,
            borderBottomColor: colors.cardBorder,
          },
        ]}
      >
        <Tap
          onPress={() => navigation.goBack()}
          containerStyle={{ flexShrink: 0 }}
          style={styles.backBtn}
          hitSlop={8}
          accessibilityLabel="Back to Homework"
        >
          <ArrowLeft size={18} color={colors.foreground} />
        </Tap>

        <View style={styles.headerTitleWrap}>
          <Text style={[styles.topHeaderTitle, { color: colors.foreground }]} numberOfLines={1}>
            {homework.title}
          </Text>
          <Text style={[styles.topHeaderSubtitle, { color: colors.mutedForeground }]} numberOfLines={1}>
            {batch?.name ?? 'Tuition Batch'}{batch?.subject ? ` • ${batch.subject}` : ''}
          </Text>
        </View>

        <View style={styles.topActionsRow}>
          {homework.file_url ? (
            <Tap
              onPress={() => openFile(materialRoute).catch((e) => toast.error(e instanceof Error ? e.message : 'Unable to open file'))}
              containerStyle={{ flexShrink: 0 }}
              style={[
                styles.topActionIconBtn,
                {
                  backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                  borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                },
              ]}
              hitSlop={8}
              accessibilityLabel="Download material"
            >
              <Download size={15} color={colors.foreground} />
            </Tap>
          ) : null}

          <Tap
            onPress={refetch}
            containerStyle={{ flexShrink: 0 }}
            style={[
              styles.topActionIconBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
              },
            ]}
            hitSlop={8}
            accessibilityLabel="Refresh"
          >
            <RefreshCw size={14} color={colors.foreground} />
          </Tap>
        </View>
      </View>

      {/* 2. Scrollable Body Content */}
      <ScrollView
        contentContainerStyle={{ padding: spacing.md, gap: spacing.md, paddingBottom: 60 }}
        refreshControl={
          <RefreshControl
            refreshing={pull.refreshing}
            onRefresh={pull.onRefresh}
            tintColor={colors.primary}
            colors={[colors.primary]}
            progressBackgroundColor={colors.card}
          />
        }
        keyboardShouldPersistTaps="handled"
      >
        {/* Assignment Details Card */}
        <Reveal>
          <View
            style={[
              styles.detailsCard,
              shadow.card,
              { backgroundColor: colors.card, borderColor: colors.cardBorder },
            ]}
          >
            {/* Ambient Corner Glow */}
            <View
              style={[
                styles.ambientOrb,
                styles.detailsGlow,
                {
                  backgroundColor: write ? '#F59E0B' : '#6366F1',
                  opacity: isDark ? 0.12 : 0.06,
                },
              ]}
              pointerEvents="none"
            />

            {/* Badges Row */}
            <View style={styles.badgeRow}>
              {batch?.subject ? (
                <View
                  style={[
                    styles.subjectTag,
                    { backgroundColor: subTheme.bg, borderColor: subTheme.border },
                  ]}
                >
                  <View style={[styles.subjectDot, { backgroundColor: subTheme.dot }]} />
                  <Text style={[styles.subjectTagText, { color: subTheme.text }]}>
                    {batch.subject}
                  </Text>
                </View>
              ) : null}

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
                  <PenLine size={11} color={write ? '#D97706' : '#4F46E5'} />
                ) : (
                  <BookOpen size={11} color={write ? '#D97706' : '#4F46E5'} />
                )}
                <Text
                  style={[
                    styles.typePillText,
                    { color: write ? (isDark ? '#FCD34D' : '#B45309') : isDark ? '#A5B4FC' : '#4338CA' },
                  ]}
                >
                  {write ? 'WRITTEN TASK' : 'SELF-STUDY'}
                </Text>
              </View>

              {homework.due_date ? (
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
                    Due: {fmtDate(homework.due_date)}
                  </Text>
                </View>
              ) : null}
            </View>

            {/* Assignment Title */}
            <Text style={[styles.mainTitle, { color: colors.foreground }]}>{homework.title}</Text>

            {/* Description / Instructions */}
            {homework.description ? (
              <View
                style={[
                  styles.descriptionWrap,
                  {
                    backgroundColor: isDark ? 'rgba(255,255,255,0.03)' : palette.slate[50],
                    borderColor: colors.cardBorder,
                  },
                ]}
              >
                <Text style={[styles.descriptionHeader, { color: colors.mutedForeground }]}>
                  INSTRUCTIONS & NOTES
                </Text>
                <Text style={[styles.descriptionBody, { color: colors.foreground }]}>
                  {homework.description}
                </Text>
              </View>
            ) : null}
          </View>
        </Reveal>

        {/* 3. In-Screen Submission Status OR Submission Trigger */}
        <Reveal delay={60}>
          {submission ? (
            /* Student has already submitted */
            <View
              style={[
                styles.submissionReceiptCard,
                shadow.card,
                {
                  backgroundColor: isDark ? 'rgba(16,185,129,0.1)' : '#ECFDF5',
                  borderColor: isDark ? 'rgba(16,185,129,0.3)' : '#A7F3D0',
                },
              ]}
            >
              <View style={styles.submissionReceiptTop}>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 7, flex: 1 }}>
                  <CheckCircle2 size={18} color="#059669" />
                  <View>
                    <Text style={[styles.submissionReceiptTitle, { color: isDark ? '#6EE7B7' : '#047857' }]}>
                      Assignment Submitted
                    </Text>
                    <Text style={[styles.submissionReceiptDate, { color: isDark ? '#A7F3D0' : '#065F46' }]}>
                      {new Date(submission.submitted_at).toLocaleDateString('en-US', {
                        month: 'short',
                        day: 'numeric',
                        year: 'numeric',
                        hour: '2-digit',
                        minute: '2-digit',
                      })}
                    </Text>
                  </View>
                </View>

                {/* Actions: View Sheet & Resubmit */}
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                  {submission.id ? (
                    <Pressable
                      onPress={() =>
                        openFile(`/api/student/homework/submissions/${submission.id}/view`).catch(
                          (e) => toast.error(e instanceof Error ? e.message : 'Unable to open submission')
                        )
                      }
                      style={({ pressed }) => [
                        styles.subReceiptActionBtn,
                        {
                          backgroundColor: isDark ? 'rgba(255,255,255,0.1)' : '#ffffff',
                          borderColor: isDark ? 'rgba(255,255,255,0.15)' : '#D1FAE5',
                          opacity: pressed ? 0.75 : 1,
                        },
                      ]}
                    >
                      <Eye size={12} color={colors.foreground} />
                      <Text style={[styles.subReceiptActionText, { color: colors.foreground }]}>
                        View Sheet
                      </Text>
                    </Pressable>
                  ) : null}

                  {!submission.grade ? (
                    <Pressable
                      onPress={() => {
                        setSelectedFile(null)
                        setSubmitSheetOpen(true)
                      }}
                      style={({ pressed }) => [
                        styles.subReceiptActionBtn,
                        {
                          backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : '#FFFBEB',
                          borderColor: isDark ? 'rgba(245,158,11,0.3)' : '#FDE68A',
                          opacity: pressed ? 0.75 : 1,
                        },
                      ]}
                    >
                      <Text style={[styles.subReceiptActionText, { color: '#D97706' }]}>Resubmit</Text>
                    </Pressable>
                  ) : null}
                </View>
              </View>

              {/* Evaluation Grade & Remarks */}
              {submission.grade ? (
                <View style={styles.evaluationReceiptBox}>
                  <View style={styles.receiptGradeBadge}>
                    <Award size={14} color="#ffffff" />
                    <Text style={styles.receiptGradeBadgeText}>Grade: {submission.grade}</Text>
                  </View>

                  {submission.feedback ? (
                    <View
                      style={[
                        styles.receiptQuote,
                        {
                          backgroundColor: isDark ? 'rgba(0,0,0,0.2)' : 'rgba(255,255,255,0.85)',
                          borderColor: isDark ? 'rgba(16,185,129,0.2)' : '#D1FAE5',
                        },
                      ]}
                    >
                      <Text style={[styles.receiptQuoteLabel, { color: isDark ? '#6EE7B7' : '#047857' }]}>
                        Tutor Evaluation Remark:
                      </Text>
                      <Text style={[styles.receiptQuoteText, { color: isDark ? '#D1FAE5' : '#065F46' }]}>
                        "{submission.feedback}"
                      </Text>
                    </View>
                  ) : null}
                </View>
              ) : null}
            </View>
          ) : write ? (
            /* Student has not yet submitted a written task */
            <View
              style={[
                styles.unsubmittedBannerCard,
                shadow.card,
                {
                  backgroundColor: colors.card,
                  borderColor: due.isOverdue ? 'rgba(244,63,94,0.35)' : '#FED7AA',
                },
              ]}
            >
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 10 }}>
                <View style={[styles.unsubmittedIconWrap, { backgroundColor: '#FFFBEB' }]}>
                  <Upload size={20} color="#D97706" />
                </View>
                <View style={{ flex: 1 }}>
                  <Text style={[styles.unsubmittedTitle, { color: colors.foreground }]}>
                    Ready to submit your solution?
                  </Text>
                  <Text style={[styles.unsubmittedSubtitle, { color: colors.mutedForeground }]}>
                    Upload your written homework as PDF, DOC, or photo.
                  </Text>
                </View>
              </View>

              <Pressable
                onPress={() => {
                  setSelectedFile(null)
                  setSubmitSheetOpen(true)
                }}
                style={({ pressed }) => [
                  styles.submitInScreenBtn,
                  { opacity: pressed ? 0.85 : 1 },
                ]}
              >
                <Upload size={14} color="#ffffff" />
                <Text style={styles.submitInScreenBtnText}>Upload & Submit Solution</Text>
              </Pressable>
            </View>
          ) : null}
        </Reveal>

        {/* 4. Assignment Document / Material Viewer */}
        <Reveal delay={100}>
          <View
            style={[
              styles.viewerCard,
              shadow.card,
              { backgroundColor: colors.card, borderColor: colors.cardBorder },
            ]}
          >
            <View
              style={[
                styles.viewerHeader,
                { borderBottomColor: isDark ? colors.cardBorder : palette.slate[100] },
              ]}
            >
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 7, flex: 1 }}>
                <FileText size={16} color={palette.indigo[500]} />
                <Text style={[styles.viewerHeaderText, { color: colors.foreground }]} numberOfLines={1}>
                  Assignment Material
                </Text>
              </View>

              {homework.file_url ? (
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
                  <Pressable
                    onPress={() => openFile(materialRoute).catch((e) => toast.error(e instanceof Error ? e.message : 'Unable to open file'))}
                    style={({ pressed }) => [
                      styles.viewerActionBtn,
                      {
                        backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                        borderColor: isDark ? 'rgba(255,255,255,0.1)' : palette.slate[200],
                        opacity: pressed ? 0.75 : 1,
                      },
                    ]}
                  >
                    <Maximize2 size={12} color={colors.foreground} />
                    <Text style={[styles.viewerActionBtnText, { color: colors.foreground }]}>
                      Fullscreen
                    </Text>
                  </Pressable>
                </View>
              ) : null}
            </View>

            {/* Content Preview Container */}
            {!homework.file_url ? (
              <View style={styles.noAttachmentBox}>
                <View
                  style={[
                    styles.noAttachmentIconWrap,
                    { backgroundColor: isDark ? 'rgba(255,255,255,0.05)' : palette.slate[100] },
                  ]}
                >
                  <FileText size={24} color={colors.mutedForeground} />
                </View>
                <Text style={[styles.noAttachmentTitle, { color: colors.foreground }]}>
                  No Attachment Attached
                </Text>
                <Text style={[styles.noAttachmentSubtitle, { color: colors.mutedForeground }]}>
                  This assignment has no file attached. Please follow the instructions and notes
                  given above.
                </Text>
              </View>
            ) : isImage && materialUrl ? (
              /* Image Preview Mode */
              <View style={styles.imagePreviewContainer}>
                <Pressable onPress={() => setImageLightbox(true)} style={{ width: '100%' }}>
                  <Image
                    source={{ uri: materialUrl }}
                    style={styles.previewImage}
                    resizeMode="contain"
                  />
                </Pressable>
                <Text style={[styles.imageTapHint, { color: colors.mutedForeground }]}>
                  Tap image to view full screen
                </Text>
              </View>
            ) : materialUrl && !webError ? (
              /* WebView Document Viewer Mode */
              <View style={styles.webContainer}>
                <WebView
                  source={{ uri: googleViewerUrl || materialUrl }}
                  style={{ height: 480, backgroundColor: colors.surface }}
                  onError={() => setWebError(true)}
                  startInLoadingState
                  renderLoading={() => (
                    <View style={styles.webLoadingWrap}>
                      <ActivityIndicator color="#5B4DF0" size="small" />
                      <Text style={[styles.webLoadingText, { color: colors.mutedForeground }]}>
                        Rendering document...
                      </Text>
                    </View>
                  )}
                />
              </View>
            ) : (
              /* Error / Native Fallback */
              <View style={styles.fallbackBox}>
                <FileText size={28} color={palette.indigo[500]} />
                <Text style={[styles.fallbackTitle, { color: colors.foreground }]}>
                  Document Ready
                </Text>
                <Text style={[styles.fallbackSubtitle, { color: colors.mutedForeground }]}>
                  Tap below to open or download the assignment file in your device's viewer.
                </Text>
                <Button
                  title="Open Document in Fullscreen"
                  variant="outline"
                  onPress={() => openFile(materialRoute).catch((e) => toast.error(e instanceof Error ? e.message : 'Unable to open file'))}
                  icon={<Maximize2 size={14} color={colors.foreground} />}
                  style={{ marginTop: 6, borderRadius: radius.lg }}
                />
              </View>
            )}
          </View>
        </Reveal>
      </ScrollView>

      {/* 5. In-Screen Submit Homework Sheet */}
      <Sheet
        visible={submitSheetOpen}
        onClose={() => !uploading && setSubmitSheetOpen(false)}
        title="Submit Homework"
        subtitle={`${homework.title} • ${batch?.name ?? ''}`}
      >
        <Pressable
          onPress={handlePickFile}
          disabled={uploading}
          style={[
            styles.dropzone,
            {
              borderColor: selectedFile ? '#F59E0B' : colors.inputBorder,
              backgroundColor: isDark ? 'rgba(255,255,255,0.03)' : palette.slate[50],
            },
          ]}
          accessibilityRole="button"
        >
          <View
            style={[
              styles.dropzoneIconWrap,
              { backgroundColor: selectedFile ? 'rgba(245,158,11,0.15)' : colors.surface },
            ]}
          >
            <Upload size={22} color={selectedFile ? '#D97706' : colors.mutedForeground} />
          </View>
          {selectedFile ? (
            <>
              <Text
                style={[styles.dropzoneFileName, { color: colors.foreground }]}
                numberOfLines={2}
              >
                {selectedFile.name}
              </Text>
              <Text style={[styles.dropzoneFileSize, { color: colors.mutedForeground }]}>
                {((selectedFile.size ?? 0) / (1024 * 1024)).toFixed(2)} MB • Ready to submit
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
            onPress={() => setSubmitSheetOpen(false)}
            disabled={uploading}
            style={{ flex: 1, borderRadius: radius.lg }}
          />
          <Button
            title={uploading ? 'Uploading...' : 'Confirm Submit'}
            onPress={handleConfirmSubmit}
            disabled={!selectedFile}
            loading={uploading}
            style={{ flex: 1, backgroundColor: '#F59E0B', borderRadius: radius.lg }}
          />
        </View>
      </Sheet>

      {/* 6. Image Lightbox Modal Sheet */}
      <Sheet
        visible={imageLightbox}
        onClose={() => setImageLightbox(false)}
        title={homework.title}
        subtitle="Assignment Image Material"
        maxHeight="90%"
      >
        {materialUrl ? (
          <Image
            source={{ uri: materialUrl }}
            style={{ width: '100%', height: 420, borderRadius: radius.lg }}
            resizeMode="contain"
          />
        ) : null}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  ambientOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  detailsGlow: {
    top: -20,
    right: -20,
    width: 80,
    height: 80,
  },

  // Top Header Bar
  topHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
    paddingBottom: 10,
    borderBottomWidth: StyleSheet.hairlineWidth,
    gap: 8,
  },
  backBtn: {
    width: 36,
    height: 36,
    borderRadius: 18,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  headerTitleWrap: {
    flex: 1,
    minWidth: 0,
    alignItems: 'center',
  },
  topHeaderTitle: {
    fontSize: 15.5,
    fontWeight: '800',
    letterSpacing: -0.2,
  },
  topHeaderSubtitle: {
    fontSize: 11,
    fontWeight: '500',
  },
  topActionsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    flexShrink: 0,
  },
  topActionIconBtn: {
    width: 34,
    height: 34,
    borderRadius: 17,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
  },

  // Details Card
  detailsCard: {
    position: 'relative',
    overflow: 'hidden',
    padding: 16,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 10,
  },
  badgeRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    flexWrap: 'wrap',
  },
  subjectTag: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4.5,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  subjectDot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  subjectTagText: {
    fontSize: 10.5,
    fontWeight: '800',
  },
  typePill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 7.5,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  typePillText: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 0.4,
  },
  dueBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4.5,
    paddingHorizontal: 8.5,
    paddingVertical: 3,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  dueBadgeText: {
    fontSize: 10.5,
    fontWeight: '700',
  },
  mainTitle: {
    fontSize: 19,
    fontWeight: '900',
    letterSpacing: -0.4,
    lineHeight: 24,
  },
  descriptionWrap: {
    padding: 12,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: 5,
    marginTop: 2,
  },
  descriptionHeader: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.6,
  },
  descriptionBody: {
    fontSize: 13,
    lineHeight: 19,
  },

  // Submission Receipt Card
  submissionReceiptCard: {
    padding: 14,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 10,
  },
  submissionReceiptTop: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: 8,
    flexWrap: 'wrap',
  },
  submissionReceiptTitle: {
    fontSize: 13.5,
    fontWeight: '800',
  },
  submissionReceiptDate: {
    fontSize: 11,
    fontWeight: '600',
  },
  subReceiptActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 9,
    paddingVertical: 4.5,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  subReceiptActionText: {
    fontSize: 11,
    fontWeight: '700',
  },

  // Evaluation Receipt
  evaluationReceiptBox: {
    gap: 6,
    paddingTop: 8,
    borderTopWidth: StyleSheet.hairlineWidth,
    borderTopColor: 'rgba(16,185,129,0.2)',
  },
  receiptGradeBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    backgroundColor: '#059669',
    paddingHorizontal: 8,
    paddingVertical: 3.5,
    borderRadius: radius.md,
    alignSelf: 'flex-start',
  },
  receiptGradeBadgeText: {
    color: '#ffffff',
    fontSize: 11,
    fontWeight: '800',
  },
  receiptQuote: {
    padding: 8.5,
    borderRadius: radius.md,
    borderWidth: 1,
    gap: 2,
  },
  receiptQuoteLabel: {
    fontSize: 9.5,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  receiptQuoteText: {
    fontSize: 12,
    fontStyle: 'italic',
    lineHeight: 17,
  },

  // Unsubmitted Banner Card
  unsubmittedBannerCard: {
    padding: 14,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 12,
  },
  unsubmittedIconWrap: {
    width: 38,
    height: 38,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  unsubmittedTitle: {
    fontSize: 13.5,
    fontWeight: '800',
  },
  unsubmittedSubtitle: {
    fontSize: 11,
    marginTop: 1,
  },
  submitInScreenBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    backgroundColor: '#F59E0B',
    paddingVertical: 9,
    paddingHorizontal: 16,
    borderRadius: radius.lg,
  },
  submitInScreenBtnText: {
    color: '#ffffff',
    fontSize: 12.5,
    fontWeight: '800',
  },

  // Document Viewer Card
  viewerCard: {
    borderRadius: radius.xl,
    borderWidth: 1,
    overflow: 'hidden',
  },
  viewerHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 14,
    paddingVertical: 10,
    borderBottomWidth: 1,
    gap: 8,
  },
  viewerHeaderText: {
    fontSize: 13,
    fontWeight: '800',
  },
  viewerActionBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 4,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  viewerActionBtnText: {
    fontSize: 11,
    fontWeight: '700',
  },

  // No Attachment Box
  noAttachmentBox: {
    alignItems: 'center',
    padding: 24,
    gap: 6,
  },
  noAttachmentIconWrap: {
    width: 46,
    height: 46,
    borderRadius: 23,
    alignItems: 'center',
    justifyContent: 'center',
    marginBottom: 2,
  },
  noAttachmentTitle: {
    fontSize: 14,
    fontWeight: '800',
  },
  noAttachmentSubtitle: {
    fontSize: 11.5,
    textAlign: 'center',
    maxWidth: 280,
    lineHeight: 16,
  },

  // Image Preview
  imagePreviewContainer: {
    padding: 12,
    alignItems: 'center',
    gap: 6,
  },
  previewImage: {
    width: '100%',
    height: 340,
    borderRadius: radius.lg,
  },
  imageTapHint: {
    fontSize: 11,
    fontWeight: '500',
  },

  // Web Container
  webContainer: {
    width: '100%',
  },
  webLoadingWrap: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    bottom: 0,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
  },
  webLoadingText: {
    fontSize: 12,
    fontWeight: '600',
  },

  // Fallback Box
  fallbackBox: {
    alignItems: 'center',
    padding: 24,
    gap: 6,
  },
  fallbackTitle: {
    fontSize: 14.5,
    fontWeight: '800',
  },
  fallbackSubtitle: {
    fontSize: 11.5,
    textAlign: 'center',
    maxWidth: 260,
    lineHeight: 16,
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
})
