import React, { useEffect, useRef } from 'react'
import { Animated, Easing, Platform, Pressable, StyleSheet, View } from 'react-native'
import { createBottomTabNavigator, type BottomTabBarButtonProps, type BottomTabNavigationOptions } from '@react-navigation/bottom-tabs'
import { createNativeStackNavigator, type NativeStackNavigationOptions } from '@react-navigation/native-stack'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { AppHeader } from '../components/shell/AppHeader'
import { Icon } from '../components/ui/Icon'
import { useTheme } from '../theme'
import { ROLE_TABS, ROLE_THEME } from './roleNav'
import { haptics } from '../lib/haptics'
import { FLUID_EASING, prefersReducedMotion } from '../components/ui/Motion'
import type { UserRole } from '../types/database'
import type { AdminStackParamList, AdminTabParamList, ParentStackParamList, ParentTabParamList, StudentStackParamList, StudentTabParamList, TutorStackParamList, TutorTabParamList } from './types'

// Shared screens
import NotificationsScreen from '../screens/shared/NotificationsScreen'
import ProfileScreen from '../screens/shared/ProfileScreen'
import WebViewerScreen from '../screens/shared/WebViewerScreen'
import DoubtsScreen from '../screens/shared/DoubtsScreen'
import DoubtThreadScreen from '../screens/shared/DoubtThreadScreen'
import ContactScreen from '../screens/auth/ContactScreen'
import PrivacyScreen from '../screens/auth/PrivacyScreen'
import TermsScreen from '../screens/auth/TermsScreen'

// Student
import StudentDashboardScreen from '../screens/student/DashboardScreen'
import StudentPapersHubScreen from '../screens/student/PapersHubScreen'
import StudentHomeworkScreen from '../screens/student/HomeworkScreen'
import StudentHomeworkViewScreen from '../screens/student/HomeworkViewScreen'
import StudentResultsScreen from '../screens/student/ResultsScreen'
import StudentChatListScreen from '../screens/student/ChatListScreen'
import StudentChatScreen from '../screens/student/ChatScreen'
import StudentAttendanceScreen from '../screens/student/AttendanceScreen'
import StudentPaymentsScreen from '../screens/student/PaymentsScreen'
import StudentCalendarScreen from '../screens/student/CalendarScreen'
import StudentExamsScreen from '../screens/student/ExamsScreen'
import StudentTestPapersScreen from '../screens/student/TestPapersScreen'
import StudentQuestionPapersScreen from '../screens/student/QuestionPapersScreen'
import StudentMaterialsScreen from '../screens/student/MaterialsScreen'
import StudentQuizzesScreen from '../screens/student/QuizzesScreen'
import StudentQuizAttemptScreen from '../screens/student/QuizAttemptScreen'

// Tutor
import TutorDashboardScreen from '../screens/tutor/DashboardScreen'
import TutorTimingsScreen from '../screens/tutor/TimingsScreen'
import TutorCalendarScreen from '../screens/tutor/CalendarScreen'
import TutorBatchesScreen from '../screens/tutor/BatchesScreen'
import TutorAttendanceScreen from '../screens/tutor/AttendanceScreen'
import TutorFeesScreen from '../screens/tutor/FeesScreen'
import TutorMaterialsScreen from '../screens/tutor/MaterialsScreen'
import TutorTestPapersScreen from '../screens/tutor/TestPapersScreen'
import TutorTestPaperUploadScreen from '../screens/tutor/TestPaperUploadScreen'
import TutorTestPaperSubmissionsScreen from '../screens/tutor/TestPaperSubmissionsScreen'
import TutorQuizBuilderScreen from '../screens/tutor/QuizBuilderScreen'
import TutorMarksScreen from '../screens/tutor/MarksScreen'
import TutorHomeworkScreen from '../screens/tutor/HomeworkScreen'
import TutorHomeworkSubmissionsScreen from '../screens/tutor/HomeworkSubmissionsScreen'
import TutorChatListScreen from '../screens/tutor/ChatListScreen'
import TutorChatScreen from '../screens/tutor/ChatScreen'

// Parent
import ParentDashboardScreen from '../screens/parent/DashboardScreen'
import ParentCalendarScreen from '../screens/parent/CalendarScreen'
import ParentAttendanceScreen from '../screens/parent/AttendanceScreen'
import ParentResultsScreen from '../screens/parent/ResultsScreen'
import ParentPaymentsScreen from '../screens/parent/PaymentsScreen'

// Admin
import AdminDashboardScreen from '../screens/admin/DashboardScreen'
import AdminStudentsScreen from '../screens/admin/StudentsScreen'
import AdminTutorsScreen from '../screens/admin/TutorsScreen'
import AdminBatchesScreen from '../screens/admin/BatchesScreen'
import AdminBatchEnrollmentsScreen from '../screens/admin/BatchEnrollmentsScreen'
import AdminLinkingScreen from '../screens/admin/LinkingScreen'
import AdminExamsScreen from '../screens/admin/ExamsScreen'
import AdminPaymentsScreen from '../screens/admin/PaymentsScreen'
import AdminAnalyticsScreen from '../screens/admin/AnalyticsScreen'
import AdminQuestionPapersScreen from '../screens/admin/QuestionPapersScreen'
import AdminSheetsScreen from '../screens/admin/SheetsScreen'
import AdminTimingsScreen from '../screens/admin/TimingsScreen'

/** High-performance animated tab button: spring bounce, pill expansion & tactile feedback. */
function AnimatedTabButton({
  accessibilityState,
  style,
  children,
  pill,
  bar,
  onPress,
  onPressIn,
  onPressOut,
  ref: _ref,
  href: _href,
  ...rest
}: BottomTabBarButtonProps & { pill: string; bar: string }) {
  const selected = Boolean(accessibilityState?.selected)
  const pressScale = useRef(new Animated.Value(1)).current
  const activeAnim = useRef(new Animated.Value(selected ? 1 : 0)).current
  const iconBounce = useRef(new Animated.Value(1)).current

  useEffect(() => {
    if (prefersReducedMotion()) {
      activeAnim.setValue(selected ? 1 : 0)
      return
    }

    Animated.timing(activeAnim, {
      toValue: selected ? 1 : 0,
      duration: 220,
      easing: FLUID_EASING,
      useNativeDriver: true,
    }).start()

    if (selected) {
      Animated.sequence([
        Animated.spring(iconBounce, {
          toValue: 1.12,
          speed: 50,
          bounciness: 6,
          useNativeDriver: true,
        }),
        Animated.spring(iconBounce, {
          toValue: 1,
          speed: 45,
          bounciness: 3,
          useNativeDriver: true,
        }),
      ]).start()
    }
  }, [selected, activeAnim, iconBounce])

  const onIn = (e: any) => {
    if (!prefersReducedMotion()) {
      Animated.spring(pressScale, {
        toValue: 0.94,
        speed: 55,
        bounciness: 3,
        useNativeDriver: true,
      }).start()
    }
    onPressIn?.(e)
  }

  const onOut = (e: any) => {
    if (!prefersReducedMotion()) {
      Animated.spring(pressScale, {
        toValue: 1,
        speed: 55,
        bounciness: 3,
        useNativeDriver: true,
      }).start()
    }
    onPressOut?.(e)
  }

  const handlePress = (e: any) => {
    haptics.lightClick()
    onPress?.(e)
  }

  return (
    <Pressable
      {...rest}
      accessibilityState={accessibilityState}
      onPress={handlePress}
      onPressIn={onIn}
      onPressOut={onOut}
      style={[style, tabStyles.btn]}
    >
      <Animated.View style={[tabStyles.inner, { transform: [{ scale: pressScale }] }]}>
        <Animated.View
          style={[
            StyleSheet.absoluteFill,
            {
              backgroundColor: pill,
              borderRadius: 16,
              opacity: activeAnim,
              transform: [
                {
                  scale: activeAnim.interpolate({
                    inputRange: [0, 1],
                    outputRange: [0.88, 1],
                  }),
                },
              ],
            },
          ]}
        />
        <Animated.View
          style={[
            tabStyles.bar,
            {
              backgroundColor: bar,
              opacity: activeAnim,
              transform: [{ scaleX: activeAnim }],
            },
          ]}
        />
        <View style={{ alignItems: 'center', justifyContent: 'center', width: '100%' }}>
          {children}
        </View>
      </Animated.View>
    </Pressable>
  )
}

const tabStyles = StyleSheet.create({
  btn: { flex: 1, paddingHorizontal: 2, paddingVertical: 2 },
  inner: { flex: 1, alignSelf: 'stretch', alignItems: 'center', justifyContent: 'center', borderRadius: 14 },
  bar: { position: 'absolute', top: 0, width: 32, height: 2.5, borderRadius: 2 },
})

function useTabOptions(role: UserRole): BottomTabNavigationOptions {
  const { colors } = useTheme()
  const insets = useSafeAreaInsets()
  const theme = ROLE_THEME[role]
  const bottomInset = Math.max(insets.bottom, Platform.OS === 'android' ? 6 : 20)
  const tabHeight = (Platform.OS === 'android' ? 58 : 56) + bottomInset

  return {
    header: () => <AppHeader role={role} />,
    tabBarButton: (props) => <AnimatedTabButton {...props} pill={theme.soft} bar={theme.primary} />,
    tabBarActiveTintColor: theme.primary,
    tabBarInactiveTintColor: colors.mutedForeground,
    tabBarStyle: {
      backgroundColor: colors.tabBar,
      borderTopColor: colors.border,
      borderTopWidth: StyleSheet.hairlineWidth,
      height: tabHeight,
      paddingTop: 4,
      paddingBottom: bottomInset,
      paddingHorizontal: 4,
      shadowColor: '#0f172a',
      shadowOffset: { width: 0, height: -4 },
      shadowOpacity: 0.04,
      shadowRadius: 8,
      elevation: 8,
    },
    tabBarLabelStyle: { fontSize: 11, fontWeight: '600', marginTop: 2, marginBottom: Platform.OS === 'android' ? 4 : 0 },
    tabBarHideOnKeyboard: true,
    animation: 'none',
    lazy: true,
  }
}

function useStackOptions(): NativeStackNavigationOptions {
  const { colors } = useTheme()
  return {
    headerStyle: { backgroundColor: colors.card },
    headerTintColor: colors.foreground,
    headerTitleStyle: { fontWeight: '700', fontSize: 17 },
    headerShadowVisible: false,
    headerBackButtonDisplayMode: 'minimal',
    contentStyle: { backgroundColor: colors.background },
    animation: 'slide_from_right',
  }
}

/** Specialized high-speed 60/120 FPS native stack options for Student screens. */
function useStudentStackOptions(): NativeStackNavigationOptions {
  const { colors, isDark } = useTheme()
  return {
    headerStyle: { backgroundColor: colors.card },
    headerTintColor: colors.foreground,
    headerTitleStyle: { fontWeight: '700', fontSize: 17 },
    headerShadowVisible: false,
    headerBackButtonDisplayMode: 'minimal',
    contentStyle: { backgroundColor: colors.background },
    animation: 'slide_from_right',
    animationDuration: 180,
    gestureEnabled: true,
    fullScreenGestureEnabled: true,
    navigationBarColor: colors.card,
    statusBarStyle: isDark ? 'light' : 'dark',
    statusBarAnimation: 'fade',
  }
}

const tabIcon = (name: string) => ({ color, size }: { color: string; size: number }) => <Icon name={name} size={size} color={color} />
const tabListeners = { tabPress: () => { haptics.lightClick() } }

function tabScreenOptions(role: UserRole, route: string): BottomTabNavigationOptions {
  const t = ROLE_TABS[role].find((x) => x.route === route)!
  return { title: t.label, tabBarIcon: tabIcon(t.icon) }
}

// ---------------- Student ----------------
const StudentTab = createBottomTabNavigator<StudentTabParamList>()
const StudentStack = createNativeStackNavigator<StudentStackParamList>()

function StudentTabs() {
  const opts = useTabOptions('student')
  return (
    <StudentTab.Navigator screenOptions={opts} screenListeners={tabListeners}>
      <StudentTab.Screen name="StudentDashboard" component={StudentDashboardScreen} options={tabScreenOptions('student', 'StudentDashboard')} />
      <StudentTab.Screen name="StudentPapers" component={StudentPapersHubScreen} options={tabScreenOptions('student', 'StudentPapers')} />
      <StudentTab.Screen name="StudentHomework" component={StudentHomeworkScreen} options={tabScreenOptions('student', 'StudentHomework')} />
      <StudentTab.Screen name="StudentResults" component={StudentResultsScreen} options={tabScreenOptions('student', 'StudentResults')} />
      <StudentTab.Screen name="StudentMessages" component={StudentChatListScreen} options={tabScreenOptions('student', 'StudentMessages')} />
    </StudentTab.Navigator>
  )
}

export function StudentNavigator() {
  const opts = useStudentStackOptions()
  return (
    <StudentStack.Navigator screenOptions={opts}>
      <StudentStack.Screen name="StudentTabs" component={StudentTabs} options={{ headerShown: false }} />
      <StudentStack.Screen name="StudentAttendance" component={StudentAttendanceScreen} options={{ title: 'Attendance' }} />
      <StudentStack.Screen name="StudentPayments" component={StudentPaymentsScreen} options={{ title: 'Fee Status' }} />
      <StudentStack.Screen name="StudentCalendar" component={StudentCalendarScreen} options={{ title: 'Calendar' }} />
      <StudentStack.Screen name="StudentExams" component={StudentExamsScreen} options={{ title: 'Exam Timetable' }} />
      <StudentStack.Screen name="StudentTestPapers" component={StudentTestPapersScreen} options={{ title: 'Test Papers' }} />
      <StudentStack.Screen name="StudentQuestionPapers" component={StudentQuestionPapersScreen} options={{ title: 'Question Papers' }} />
      <StudentStack.Screen name="StudentMaterials" component={StudentMaterialsScreen} options={{ title: 'Class Materials' }} />
      <StudentStack.Screen name="StudentQuizzes" component={StudentQuizzesScreen} options={{ title: 'Quizzes' }} />
      <StudentStack.Screen name="StudentQuizAttempt" component={StudentQuizAttemptScreen} options={{ title: 'Quiz', gestureEnabled: false, fullScreenGestureEnabled: false }} />
      <StudentStack.Screen
        name="StudentHomeworkView"
        component={StudentHomeworkViewScreen}
        options={{
          headerShown: false,
          animation: 'slide_from_right',
          animationDuration: 250,
          gestureEnabled: true,
          fullScreenGestureEnabled: true,
        }}
      />
      <StudentStack.Screen
        name="StudentChat"
        component={StudentChatScreen}
        options={{
          headerShown: false,
          animation: 'slide_from_right',
          animationDuration: 250,
          gestureEnabled: true,
          fullScreenGestureEnabled: true,
        }}
      />
      {sharedScreens(StudentStack)}
    </StudentStack.Navigator>
  )
}


// ---------------- Tutor ----------------
const TutorTab = createBottomTabNavigator<TutorTabParamList>()
const TutorStack = createNativeStackNavigator<TutorStackParamList>()

function TutorTabs() {
  const opts = useTabOptions('tutor')
  return (
    <TutorTab.Navigator screenOptions={opts} screenListeners={tabListeners}>
      <TutorTab.Screen name="TutorDashboard" component={TutorDashboardScreen} options={tabScreenOptions('tutor', 'TutorDashboard')} />
      <TutorTab.Screen name="TutorTestPapers" component={TutorTestPapersScreen} options={tabScreenOptions('tutor', 'TutorTestPapers')} />
      <TutorTab.Screen name="TutorHomework" component={TutorHomeworkScreen} options={tabScreenOptions('tutor', 'TutorHomework')} />
      <TutorTab.Screen name="TutorMarks" component={TutorMarksScreen} options={tabScreenOptions('tutor', 'TutorMarks')} />
      <TutorTab.Screen name="TutorMessages" component={TutorChatListScreen} options={tabScreenOptions('tutor', 'TutorMessages')} />
    </TutorTab.Navigator>
  )
}

export function TutorNavigator() {
  const opts = useStackOptions()
  return (
    <TutorStack.Navigator screenOptions={opts}>
      <TutorStack.Screen name="TutorTabs" component={TutorTabs} options={{ headerShown: false }} />
      <TutorStack.Screen name="TutorTimings" component={TutorTimingsScreen} options={{ title: 'Tuition Timings' }} />
      <TutorStack.Screen name="TutorCalendar" component={TutorCalendarScreen} options={{ title: 'Calendar' }} />
      <TutorStack.Screen name="TutorBatches" component={TutorBatchesScreen} options={{ title: 'My Batches' }} />
      <TutorStack.Screen name="TutorAttendance" component={TutorAttendanceScreen} options={{ title: 'Attendance' }} />
      <TutorStack.Screen name="TutorFees" component={TutorFeesScreen} options={{ title: 'Fee Collection' }} />
      <TutorStack.Screen name="TutorMaterials" component={TutorMaterialsScreen} options={{ title: 'Class Materials' }} />
      <TutorStack.Screen name="TutorQuizBuilder" component={TutorQuizBuilderScreen} options={{ title: 'Quiz Builder' }} />
      <TutorStack.Screen name="TutorTestPaperUpload" component={TutorTestPaperUploadScreen} options={{ title: 'Assign New Test' }} />
      <TutorStack.Screen name="TutorTestPaperSubmissions" component={TutorTestPaperSubmissionsScreen} options={{ title: 'Submissions' }} />
      <TutorStack.Screen name="TutorHomeworkSubmissions" component={TutorHomeworkSubmissionsScreen} options={{ title: 'Homework Submissions' }} />
      <TutorStack.Screen name="TutorChat" component={TutorChatScreen} options={{ headerShown: false }} />
      {sharedScreens(TutorStack)}
    </TutorStack.Navigator>
  )
}

// ---------------- Parent ----------------
const ParentTab = createBottomTabNavigator<ParentTabParamList>()
const ParentStack = createNativeStackNavigator<ParentStackParamList>()

function ParentTabs() {
  const opts = useTabOptions('parent')
  return (
    <ParentTab.Navigator screenOptions={opts} screenListeners={tabListeners}>
      <ParentTab.Screen name="ParentDashboard" component={ParentDashboardScreen} options={tabScreenOptions('parent', 'ParentDashboard')} />
      <ParentTab.Screen name="ParentCalendar" component={ParentCalendarScreen} options={tabScreenOptions('parent', 'ParentCalendar')} />
      <ParentTab.Screen name="ParentAttendance" component={ParentAttendanceScreen} options={tabScreenOptions('parent', 'ParentAttendance')} />
      <ParentTab.Screen name="ParentResults" component={ParentResultsScreen} options={tabScreenOptions('parent', 'ParentResults')} />
      <ParentTab.Screen name="ParentPayments" component={ParentPaymentsScreen} options={tabScreenOptions('parent', 'ParentPayments')} />
    </ParentTab.Navigator>
  )
}

export function ParentNavigator() {
  const opts = useStackOptions()
  return (
    <ParentStack.Navigator screenOptions={opts}>
      <ParentStack.Screen name="ParentTabs" component={ParentTabs} options={{ headerShown: false }} />
      {sharedScreens(ParentStack)}
    </ParentStack.Navigator>
  )
}

// ---------------- Admin ----------------
const AdminTab = createBottomTabNavigator<AdminTabParamList>()
const AdminStack = createNativeStackNavigator<AdminStackParamList>()

function AdminTabs() {
  const opts = useTabOptions('admin')
  return (
    <AdminTab.Navigator screenOptions={opts} screenListeners={tabListeners}>
      <AdminTab.Screen name="AdminDashboard" component={AdminDashboardScreen} options={tabScreenOptions('admin', 'AdminDashboard')} />
      <AdminTab.Screen name="AdminStudents" component={AdminStudentsScreen} options={tabScreenOptions('admin', 'AdminStudents')} />
      <AdminTab.Screen name="AdminTutors" component={AdminTutorsScreen} options={tabScreenOptions('admin', 'AdminTutors')} />
      <AdminTab.Screen name="AdminBatches" component={AdminBatchesScreen} options={tabScreenOptions('admin', 'AdminBatches')} />
      <AdminTab.Screen name="AdminPayments" component={AdminPaymentsScreen} options={tabScreenOptions('admin', 'AdminPayments')} />
    </AdminTab.Navigator>
  )
}

export function AdminNavigator() {
  const opts = useStackOptions()
  return (
    <AdminStack.Navigator screenOptions={opts}>
      <AdminStack.Screen name="AdminTabs" component={AdminTabs} options={{ headerShown: false }} />
      <AdminStack.Screen name="AdminTimings" component={AdminTimingsScreen} options={{ title: 'Tuition Timings' }} />
      <AdminStack.Screen name="AdminLinking" component={AdminLinkingScreen} options={{ title: 'Link Audit' }} />
      <AdminStack.Screen name="AdminExams" component={AdminExamsScreen} options={{ title: 'Exam Timetable' }} />
      <AdminStack.Screen name="AdminAnalytics" component={AdminAnalyticsScreen} options={{ title: 'Analytics' }} />
      <AdminStack.Screen name="AdminQuestionPapers" component={AdminQuestionPapersScreen} options={{ title: 'Question Papers' }} />
      <AdminStack.Screen name="AdminSheets" component={AdminSheetsScreen} options={{ title: 'Export Data' }} />
      <AdminStack.Screen name="AdminBatchEnrollments" component={AdminBatchEnrollmentsScreen} options={{ title: 'Batch Roster' }} />
      {sharedScreens(AdminStack)}
    </AdminStack.Navigator>
  )
}

// Shared screens registered in every role stack (Notifications, Profile, WebViewer, legal pages)
function sharedScreens(Stack: any) {
  return (
    <>
      <Stack.Screen name="Notifications" component={NotificationsScreen} options={{ title: 'Notifications' }} />
      <Stack.Screen name="Profile" component={ProfileScreen} options={{ title: 'Profile' }} />
      <Stack.Screen name="WebViewer" component={WebViewerScreen} options={{ title: 'Document' }} />
      <Stack.Screen name="Doubts" component={DoubtsScreen} options={{ title: 'Doubt Desk' }} />
      <Stack.Screen name="DoubtThread" component={DoubtThreadScreen} options={{ title: 'Doubt' }} />
      <Stack.Screen name="Contact" component={ContactScreen} options={{ title: 'Contact' }} />
      <Stack.Screen name="Privacy" component={PrivacyScreen} options={{ title: 'Privacy Policy' }} />
      <Stack.Screen name="Terms" component={TermsScreen} options={{ title: 'Terms of Service' }} />
    </>
  )
}
