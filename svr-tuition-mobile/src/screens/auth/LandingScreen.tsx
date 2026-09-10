import React from 'react'
import { StyleSheet, View } from 'react-native'
import { ArrowRight, BookOpen, Calendar, CheckCircle2, GraduationCap, LineChart, Zap } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Button, Card, Screen, Text } from '../../components/ui'
import { Logo } from '../../components/brand/Logo'
import { IconTile, TextLink } from '../../components/auth/AuthBits'
import type { AuthScreenProps } from '../../navigation/types'

// Copy ported from web components/landing/{LandingPageContent,BentoGrid}.tsx. PWA install button dropped (native app).
const REVEAL_COPY = "Learning shouldn't be a chore. It should be an experience. We built SVR Tuition to automate the boring stuff, so you can focus on what matters: achieving excellence."
const BARS = [40, 70, 55, 90, 65, 100]

export default function LandingScreen({ navigation }: AuthScreenProps<'Landing'>) {
  const { colors, isDark } = useTheme()
  const toLogin = () => navigation.navigate('Login')
  const toSignup = () => navigation.navigate('Signup')
  const blue = isDark ? palette.blue[400] : palette.blue[600]
  const indigo = isDark ? palette.indigo[400] : palette.indigo[600]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]
  const amber = isDark ? palette.amber[400] : palette.amber[600]

  return (
    <Screen keyboard={false} contentStyle={{ gap: spacing.xxl }}>
      {/* Nav row */}
      <View style={styles.between}>
        <Logo size="sm" />
        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <Button title="Sign In" variant="ghost" size="sm" onPress={toLogin} />
          <Button title="Get Started" size="sm" onPress={toSignup} />
        </View>
      </View>

      {/* HERO */}
      <View style={{ alignItems: 'center', gap: spacing.lg, paddingTop: spacing.xl }}>
        <View style={[styles.pill, { borderColor: isDark ? palette.blue[800] : palette.blue[200], backgroundColor: isDark ? 'rgba(30,58,138,0.25)' : palette.blue[50] }]}>
          <View style={{ width: 8, height: 8, borderRadius: 4, backgroundColor: palette.blue[600] }} />
          <Text variant="small" style={{ color: isDark ? palette.blue[300] : palette.blue[700], textTransform: 'uppercase', letterSpacing: 0.8, fontWeight: '600' }}>The Next Generation of Learning</Text>
        </View>
        <Text style={[styles.h1, { color: colors.foreground }]}>
          Dominate your{' '}
          <Text style={[styles.h1, { color: indigo }]}>Academic Journey</Text>
        </Text>
        <Text tone="muted" style={{ textAlign: 'center', fontWeight: '500' }}>
          A powerful, cinematic, all-in-one suite designed for tutors, students, and parents to track progress, schedule batches, and unlock potential.
        </Text>
        <View style={{ alignSelf: 'stretch', gap: spacing.md, marginTop: spacing.sm }}>
          <Button title="Join as Student" size="lg" fullWidth onPress={toSignup} iconRight={<ArrowRight size={20} color="#ffffff" />} />
          <Button title="I have an account" variant="outline" size="lg" fullWidth onPress={toLogin} />
        </View>
      </View>

      {/* Text reveal (inverted colors on the web) */}
      <View style={{ backgroundColor: colors.foreground, borderRadius: radius.xxl, padding: spacing.xxl }}>
        <Text style={{ color: colors.background, fontSize: 24, lineHeight: 32, fontWeight: '700', letterSpacing: -0.3 }}>{REVEAL_COPY}</Text>
      </View>

      {/* Bento grid */}
      <View style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: 4, marginBottom: spacing.sm }}>
          <Text variant="display" style={{ textAlign: 'center' }}>Everything you need.</Text>
          <Text tone="muted" style={{ fontWeight: '500' }}>Flawlessly executed without compromise.</Text>
        </View>

        <Card style={{ overflow: 'hidden', gap: spacing.md }}>
          <IconTile color={blue} size={56}><LineChart size={28} color={blue} /></IconTile>
          <Text variant="title">Performance Analytics</Text>
          <Text tone="muted">Visualize student progress with deep analytics, performance scoring, and actionable insights to focus on areas of improvement.</Text>
          <View style={styles.bars}>
            {BARS.map((h, i) => <View key={i} style={{ flex: 1, height: `${h}%`, borderTopLeftRadius: 8, borderTopRightRadius: 8, backgroundColor: i % 2 ? palette.cyan[400] : palette.blue[600], opacity: 0.85 }} />)}
          </View>
        </Card>

        <Card style={{ gap: spacing.sm }}>
          <IconTile color={indigo}><Calendar size={24} color={indigo} /></IconTile>
          <Text variant="heading">Smart Scheduling</Text>
          <Text tone="muted">Automate your entire class schedule effortlessly.</Text>
        </Card>

        <View style={{ flexDirection: 'row', gap: spacing.md }}>
          <Card style={{ flex: 1, gap: spacing.sm }}>
            <IconTile color={emerald}><CheckCircle2 size={24} color={emerald} /></IconTile>
            <Text variant="heading">Attendance</Text>
            <Text variant="caption" tone="muted">Digital roll calls & push notifications.</Text>
          </Card>
          <Card style={{ flex: 1, gap: spacing.sm }}>
            <IconTile color={amber}><GraduationCap size={24} color={amber} /></IconTile>
            <Text variant="heading">Workspaces</Text>
            <Text variant="caption" tone="muted">Online tests and assignments.</Text>
          </Card>
        </View>
      </View>

      {/* Final CTA */}
      <Card style={{ alignItems: 'center', gap: spacing.lg, padding: spacing.xxl, borderColor: palette.blue[500] + '55' }}>
        <Zap size={56} color={palette.blue[500]} />
        <Text variant="display" style={{ textAlign: 'center' }}>Your grades won't raise themselves.</Text>
        <Text tone="muted" style={{ textAlign: 'center', fontWeight: '500' }}>Join a community dedicated to educational excellence. Get access to the best tutors, smartest workflows, and instant insights.</Text>
        <Button title="Join SVR Tuition Today" size="lg" fullWidth onPress={toSignup} iconRight={<ArrowRight size={20} color="#ffffff" />} />
      </Card>

      {/* Footer */}
      <View style={{ alignItems: 'center', gap: spacing.sm, borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: colors.border, paddingTop: spacing.xl }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md }}>
          <View style={{ width: 40, height: 40, borderRadius: 12, backgroundColor: colors.foreground + '1a', alignItems: 'center', justifyContent: 'center' }}>
            <BookOpen size={20} color={colors.foreground} />
          </View>
          <Text variant="heading">SVR Tuition</Text>
        </View>
        <View style={{ flexDirection: 'row', gap: spacing.xxl }}>
          <TextLink onPress={() => navigation.navigate('Privacy')}>Privacy</TextLink>
          <TextLink onPress={() => navigation.navigate('Terms')}>Terms</TextLink>
          <TextLink onPress={() => navigation.navigate('Contact')}>Contact</TextLink>
        </View>
        <Text variant="small" tone="muted">© {new Date().getFullYear()} SVR Tuition. Level up.</Text>
      </View>
    </Screen>
  )
}

const styles = StyleSheet.create({
  between: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingHorizontal: 14, paddingVertical: 8, borderRadius: 999, borderWidth: 1 },
  h1: { fontSize: 40, lineHeight: 44, fontWeight: '900', letterSpacing: -1, textAlign: 'center' },
  bars: { flexDirection: 'row', alignItems: 'flex-end', gap: 8, height: 120, marginTop: spacing.sm },
})
