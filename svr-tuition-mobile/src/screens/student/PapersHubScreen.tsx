import React from 'react'
import { StyleSheet, View } from 'react-native'
import Svg, { Circle, Defs, G, LinearGradient, Path, Rect, Stop } from 'react-native-svg'
import { ArrowRight, BookOpen, Download, Sparkles, Upload } from 'lucide-react-native'
import { Reveal, Screen, Tap, Text } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { StudentTabProps } from '../../navigation/types'

async function loadPendingCount(uid: string): Promise<number> {
  const { data: enr } = await supabase
    .from('enrollments')
    .select('batch_id')
    .eq('student_id', uid)
    .eq('is_active', true)

  const batchIds = (enr ?? []).map((e) => e.batch_id)
  const [own, batch, subs] = await Promise.all([
    supabase.from('test_papers').select('id, test_type').eq('student_id', uid),
    batchIds.length
      ? supabase.from('test_papers').select('id, test_type').in('batch_id', batchIds)
      : Promise.resolve({ data: [] as { id: string; test_type: string }[] }),
    supabase.from('test_submissions').select('test_paper_id').eq('student_id', uid),
  ])

  const submitted = new Set((subs.data ?? []).map((s) => s.test_paper_id))
  const seen = new Map<string, string>()
  for (const p of [...(own.data ?? []), ...(batch.data ?? [])]) seen.set(p.id, p.test_type)
  let pending = 0
  seen.forEach((type, id) => {
    if (type !== 'tuition' && !submitted.has(id)) pending++
  })
  return pending
}

/** 3D Realistic Paper Stack Illustration matching SVR PWA */
function PaperStackIllustration() {
  return (
    <View style={[styles.heroIconBox, shadow.raised]}>
      <Svg width={46} height={46} viewBox="0 0 48 48" fill="none">
        <Defs>
          <LinearGradient id="hero-badge-grad" x1="26" y1="26" x2="42" y2="42" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#6366F1" />
            <Stop offset="1" stopColor="#A855F7" />
          </LinearGradient>
        </Defs>

        {/* Back Layer Sheet */}
        <G rotation={-6} origin="10, 8">
          <Rect x={10} y={8} width={28} height={34} rx={5} fill="#FFFFFF" fillOpacity={0.25} />
        </G>

        {/* Middle Layer Sheet */}
        <G rotation={3} origin="11, 7">
          <Rect x={11} y={7} width={28} height={34} rx={5} fill="#FFFFFF" fillOpacity={0.5} />
        </G>

        {/* Front White Document Sheet */}
        <Rect x={10} y={7} width={28} height={34} rx={5} fill="#FFFFFF" stroke="#E0E7FF" strokeWidth={1.5} />

        {/* Paper Content Lines */}
        <Rect x={15} y={14} width={10} height={3} rx={1.5} fill="#4F46E5" />
        <Rect x={15} y={20} width={18} height={2.5} rx={1.25} fill="#818CF8" />
        <Rect x={15} y={25} width={15} height={2.5} rx={1.25} fill="#A5B4FC" />
        <Rect x={15} y={30} width={12} height={2.5} rx={1.25} fill="#C7D2FE" />

        {/* Floating Gradient Badge with Checkmark */}
        <Circle cx={34} cy={34} r={8} fill="url(#hero-badge-grad)" />
        <Path d="M31.5 34 L33.5 36 L37 32" stroke="#FFFFFF" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" />
      </Svg>
    </View>
  )
}

/** 3D Realistic Question Papers Folder Icon matching SVR PWA */
function FolderIllustration({ isDark }: { isDark: boolean }) {
  return (
    <View
      style={[
        styles.actionIconBox,
        shadow.card,
        {
          backgroundColor: isDark ? 'rgba(59,130,246,0.14)' : '#eff6ff',
          borderColor: isDark ? 'rgba(59,130,246,0.3)' : palette.blue[200],
        },
      ]}
    >
      <Svg width={38} height={38} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="folder-back" x1="10" y1="12" x2="54" y2="52" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#1E40AF" />
            <Stop offset="1" stopColor="#1D4ED8" />
          </LinearGradient>
          <LinearGradient id="folder-front" x1="8" y1="20" x2="56" y2="52" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#3B82F6" />
            <Stop offset="0.5" stopColor="#2563EB" />
            <Stop offset="1" stopColor="#1D4ED8" />
          </LinearGradient>
        </Defs>

        {/* Folder Backing Tab */}
        <Path
          d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z"
          fill="url(#folder-back)"
        />

        {/* Inner Paper Sheets Peeking Out */}
        <Rect x={16} y={18} width={32} height={22} rx={3} fill="#FFFFFF" fillOpacity={0.92} />
        <Rect x={20} y={23} width={14} height={2.5} rx={1.25} fill="#3B82F6" />
        <Rect x={20} y={28} width={24} height={2} rx={1} fill="#93C5FD" />
        <Rect x={20} y={32} width={18} height={2} rx={1} fill="#BFDBFE" />

        {/* Folder Front Cover with Gloss Gradient */}
        <Path
          d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z"
          fill="url(#folder-front)"
        />

        {/* Front Flap Highlight Accent */}
        <Path d="M12 24H52" stroke="#FFFFFF" strokeOpacity={0.4} strokeWidth={1.5} strokeLinecap="round" />

        {/* Search / Archive Badge */}
        <Circle cx={44} cy={42} r={7.5} fill="#1D4ED8" />
        <Path d="M41 42 H47 M44 39 V45" stroke="#FFFFFF" strokeWidth={1.8} strokeLinecap="round" />
      </Svg>
    </View>
  )
}

/** 3D Realistic Exam Clipboard & Sheet Icon matching SVR PWA */
function TestPapersIllustration({ isDark }: { isDark: boolean }) {
  return (
    <View
      style={[
        styles.actionIconBox,
        shadow.card,
        {
          backgroundColor: isDark ? 'rgba(147,51,234,0.14)' : '#faf5ff',
          borderColor: isDark ? 'rgba(147,51,234,0.3)' : palette.purple[200],
        },
      ]}
    >
      <Svg width={38} height={38} viewBox="0 0 64 64" fill="none">
        <Defs>
          <LinearGradient id="board-base" x1="12" y1="10" x2="52" y2="58" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#6D28D9" />
            <Stop offset="1" stopColor="#4C1D95" />
          </LinearGradient>
          <LinearGradient id="clip-metal" x1="24" y1="6" x2="40" y2="14" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#E2E8F0" />
            <Stop offset="1" stopColor="#94A3B8" />
          </LinearGradient>
          <LinearGradient id="stamp-grad" x1="35" y1="35" x2="53" y2="53" gradientUnits="userSpaceOnUse">
            <Stop stopColor="#10B981" />
            <Stop offset="1" stopColor="#059669" />
          </LinearGradient>
        </Defs>

        {/* Clipboard Base */}
        <Rect x={12} y={10} width={40} height={48} rx={8} fill="url(#board-base)" />

        {/* Metal Clip Top */}
        <Rect x={24} y={6} width={16} height={8} rx={3} fill="url(#clip-metal)" stroke="#94A3B8" strokeWidth={1} />
        <Circle cx={32} cy={10} r={2} fill="#475569" />

        {/* White Exam Sheet */}
        <Rect x={16} y={15} width={32} height={38} rx={4} fill="#FFFFFF" />

        {/* Question Header */}
        <Rect x={20} y={21} width={12} height={3} rx={1.5} fill="#7C3AED" />
        <Rect x={34} y={21} width={10} height={3} rx={1.5} fill="#C4B5FD" />

        {/* Question Row 1 with Checkmark */}
        <Circle cx={23} cy={29} r={2.5} fill="#10B981" />
        <Rect x={28} y={28} width={16} height={2} rx={1} fill="#94A3B8" />

        {/* Question Row 2 with Checkmark */}
        <Circle cx={23} cy={36} r={2.5} fill="#10B981" />
        <Rect x={28} y={35} width={14} height={2} rx={1} fill="#94A3B8" />

        {/* Question Row 3 */}
        <Circle cx={23} cy={43} r={2.5} fill="#CBD5E1" />
        <Rect x={28} y={42} width={12} height={2} rx={1} fill="#CBD5E1" />

        {/* Floating Verified Stamp / Grade Badge */}
        <Circle cx={44} cy={44} r={8.5} fill="url(#stamp-grad)" />
        <Path d="M41 44 L43.5 46.5 L47.5 42.5" stroke="#FFFFFF" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" />
      </Svg>
    </View>
  )
}

export default function PapersHubScreen({ navigation }: StudentTabProps<'StudentPapers'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data: pending, refreshing, refresh } = useAsyncData(
    () => loadPendingCount(uid),
    { cacheKey: `student-papers-pending:${uid}`, deps: [uid] }
  )

  const go = (screen: 'StudentQuestionPapers' | 'StudentTestPapers') =>
    navigation.getParent()?.navigate(screen)

  const indigo = palette.indigo[isDark ? 400 : 600]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {/* 1. Futuristic Glowing Hero Header Card */}
      <Reveal delay={0}>
        <View
          style={[
            styles.hero,
            shadow.card,
            {
              backgroundColor: isDark ? 'rgba(30,27,75,0.45)' : '#f5f7ff',
              borderColor: isDark ? 'rgba(99,102,241,0.25)' : palette.indigo[200],
            },
          ]}
        >
          {/* Ambient Glowing Orbs */}
          <View
            style={[
              styles.ambientOrb,
              styles.heroOrbRight,
              { backgroundColor: palette.indigo[500], opacity: isDark ? 0.18 : 0.12 },
            ]}
            pointerEvents="none"
          />
          <View
            style={[
              styles.ambientOrb,
              styles.heroOrbLeft,
              { backgroundColor: palette.pink[500], opacity: isDark ? 0.14 : 0.08 },
            ]}
            pointerEvents="none"
          />

          <View style={{ flex: 1, gap: 6, zIndex: 1 }}>
            {/* Academic Hub Pill */}
            <View
              style={[
                styles.heroChip,
                {
                  backgroundColor: isDark ? 'rgba(99,102,241,0.22)' : palette.white,
                  borderColor: isDark ? 'rgba(99,102,241,0.4)' : palette.indigo[200],
                },
              ]}
            >
              <Sparkles size={13} color={indigo} />
              <Text style={[styles.heroChipText, { color: indigo }]}>ACADEMIC HUB</Text>
            </View>

            {/* Headline */}
            <Text style={[styles.heroTitle, { color: colors.foreground }]}>
              Academic Papers
            </Text>

            {/* Subtitle */}
            <Text variant="caption" tone="muted" style={{ lineHeight: 18 }}>
              Access question banks and submit test answer sheets.
            </Text>
          </View>

          {/* 3D Floating Realistic Paper Stack Icon */}
          <PaperStackIllustration />
        </View>
      </Reveal>

      {/* 2. Question Papers Action Card */}
      <Reveal delay={80}>
        <Tap
          onPress={() => go('StudentQuestionPapers')}
          accessibilityRole="button"
          accessibilityLabel="Question Papers, Question Bank"
          containerStyle={{ width: '100%' }}
          style={[
            styles.actionCard,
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
              { backgroundColor: palette.blue[500], opacity: isDark ? 0.14 : 0.08 },
            ]}
            pointerEvents="none"
          />

          <View style={styles.cardContentRow}>
            {/* Left Realistic 3D Folder Logo */}
            <FolderIllustration isDark={isDark} />

            {/* Center Content Column */}
            <View style={styles.cardMiddle}>
              <View style={styles.cardTitleRow}>
                <Text
                  style={[styles.cardTitle, { color: colors.foreground }]}
                  numberOfLines={1}
                >
                  Question Papers
                </Text>

                <View
                  style={[
                    styles.cardBadge,
                    {
                      backgroundColor: isDark ? 'rgba(59,130,246,0.18)' : palette.blue[50],
                      borderColor: isDark ? 'rgba(59,130,246,0.35)' : palette.blue[200],
                    },
                  ]}
                >
                  <Text
                    style={[
                      styles.cardBadgeText,
                      { color: palette.blue[isDark ? 300 : 700] },
                    ]}
                    numberOfLines={1}
                  >
                    QUESTION BANK
                  </Text>
                </View>
              </View>

              <Text variant="caption" tone="muted" numberOfLines={1}>
                Model question papers & study materials
              </Text>

              {/* Micro Chips Row */}
              <View style={styles.chipsRow}>
                <View
                  style={[
                    styles.chip,
                    {
                      backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    },
                  ]}
                >
                  <BookOpen size={12} color={palette.blue[500]} />
                  <Text style={[styles.chipText, { color: isDark ? palette.slate[300] : palette.slate[600] }]}>
                    Model Sets
                  </Text>
                </View>

                <View
                  style={[
                    styles.chip,
                    {
                      backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    },
                  ]}
                >
                  <Download size={12} color={palette.cyan[500]} />
                  <Text style={[styles.chipText, { color: isDark ? palette.slate[300] : palette.slate[600] }]}>
                    Drive Files
                  </Text>
                </View>
              </View>
            </View>

            {/* Right Action Arrow Button */}
            <View
              style={[
                styles.arrowBtn,
                {
                  backgroundColor: isDark ? 'rgba(59,130,246,0.16)' : palette.blue[50],
                },
              ]}
            >
              <ArrowRight size={18} color={palette.blue[isDark ? 300 : 600]} />
            </View>
          </View>
        </Tap>
      </Reveal>

      {/* 3. Exam & Test Papers Action Card */}
      <Reveal delay={160}>
        <Tap
          onPress={() => go('StudentTestPapers')}
          accessibilityRole="button"
          accessibilityLabel={`Exam and Test Papers, ${pending && pending > 0 ? `${pending} Pending` : 'Submissions'}`}
          containerStyle={{ width: '100%' }}
          style={[
            styles.actionCard,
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
              { backgroundColor: palette.purple[500], opacity: isDark ? 0.14 : 0.08 },
            ]}
            pointerEvents="none"
          />

          <View style={styles.cardContentRow}>
            {/* Left Realistic 3D Exam Clipboard Logo */}
            <TestPapersIllustration isDark={isDark} />

            {/* Center Content Column */}
            <View style={styles.cardMiddle}>
              <View style={styles.cardTitleRow}>
                <Text
                  style={[styles.cardTitle, { color: colors.foreground }]}
                  numberOfLines={1}
                >
                  Exam & Test Papers
                </Text>

                {pending !== null && pending > 0 ? (
                  <View
                    style={[
                      styles.cardBadge,
                      {
                        backgroundColor: palette.amber[500],
                        borderColor: palette.amber[600],
                      },
                    ]}
                  >
                    <View style={styles.pulsingDot} />
                    <Text style={[styles.cardBadgeText, { color: palette.white }]} numberOfLines={1}>
                      {pending} Pending
                    </Text>
                  </View>
                ) : (
                  <View
                    style={[
                      styles.cardBadge,
                      {
                        backgroundColor: isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[50],
                        borderColor: isDark ? 'rgba(16,185,129,0.35)' : palette.emerald[200],
                      },
                    ]}
                  >
                    <Text
                      style={[
                        styles.cardBadgeText,
                        { color: palette.emerald[isDark ? 400 : 700] },
                      ]}
                      numberOfLines={1}
                    >
                      SUBMISSIONS
                    </Text>
                  </View>
                )}
              </View>

              <Text variant="caption" tone="muted" numberOfLines={1}>
                Download papers, upload answer sheets & check grades
              </Text>

              {/* Micro Chips Row */}
              <View style={styles.chipsRow}>
                <View
                  style={[
                    styles.chip,
                    {
                      backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    },
                  ]}
                >
                  <Download size={12} color={palette.purple[500]} />
                  <Text style={[styles.chipText, { color: isDark ? palette.slate[300] : palette.slate[600] }]}>
                    Question Papers
                  </Text>
                </View>

                <View
                  style={[
                    styles.chip,
                    {
                      backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100],
                    },
                  ]}
                >
                  <Upload size={12} color={palette.emerald[500]} />
                  <Text style={[styles.chipText, { color: isDark ? palette.slate[300] : palette.slate[600] }]}>
                    Answer Sheets
                  </Text>
                </View>
              </View>
            </View>

            {/* Right Action Arrow Button */}
            <View
              style={[
                styles.arrowBtn,
                {
                  backgroundColor: isDark ? 'rgba(147,51,234,0.16)' : palette.purple[50],
                },
              ]}
            >
              <ArrowRight size={18} color={palette.purple[isDark ? 300 : 600]} />
            </View>
          </View>
        </Tap>
      </Reveal>
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: {
    position: 'relative',
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: spacing.lg,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
    marginBottom: spacing.md,
  },
  ambientOrb: {
    position: 'absolute',
    borderRadius: 999,
  },
  heroOrbRight: {
    top: -40,
    right: -40,
    width: 150,
    height: 150,
  },
  heroOrbLeft: {
    bottom: -30,
    left: -30,
    width: 130,
    height: 130,
  },
  heroChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    alignSelf: 'flex-start',
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  heroChipText: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 1,
  },
  heroTitle: {
    fontSize: 22,
    fontWeight: '900',
    letterSpacing: -0.4,
  },
  heroIconBox: {
    width: 68,
    height: 68,
    borderRadius: 22,
    backgroundColor: palette.indigo[600],
    alignItems: 'center',
    justifyContent: 'center',
    marginLeft: spacing.sm,
    shadowColor: palette.indigo[600],
  },
  actionCard: {
    position: 'relative',
    padding: spacing.md,
    borderRadius: radius.xxl,
    borderWidth: 1,
    overflow: 'hidden',
    marginBottom: spacing.md,
  },
  cardGlow: {
    top: -20,
    right: -20,
    width: 130,
    height: 130,
  },
  cardContentRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
  },
  actionIconBox: {
    width: 54,
    height: 54,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  cardMiddle: {
    flex: 1,
    gap: 4,
    minWidth: 0,
  },
  cardTitleRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  cardTitle: {
    fontSize: 15,
    fontWeight: '900',
    letterSpacing: -0.2,
    flexShrink: 1,
  },
  cardBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 7,
    paddingVertical: 2.5,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  cardBadgeText: {
    fontSize: 9,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  pulsingDot: {
    width: 5,
    height: 5,
    borderRadius: 2.5,
    backgroundColor: palette.white,
  },
  chipsRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    flexWrap: 'wrap',
    marginTop: 2,
  },
  chip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 8,
    paddingVertical: 3,
    borderRadius: radius.md,
  },
  chipText: {
    fontSize: 10,
    fontWeight: '700',
    color: palette.slate[600],
  },
  arrowBtn: {
    width: 38,
    height: 38,
    borderRadius: radius.lg,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
})
