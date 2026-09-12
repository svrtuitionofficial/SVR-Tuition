import type { CompositeScreenProps, NavigatorScreenParams } from '@react-navigation/native'
import type { NativeStackScreenProps } from '@react-navigation/native-stack'
import type { BottomTabScreenProps } from '@react-navigation/bottom-tabs'
import type { UserRole } from '../types/database'

// ---------- Auth / public ----------
export type AuthStackParamList = {
  Landing: undefined
  Login: { redirect?: string; error?: string; message?: string } | undefined
  Signup: undefined
  ForgotPassword: undefined
  ResetPassword: undefined
  Contact: undefined
  Privacy: undefined
  Terms: undefined
  DeleteAccount: undefined
}

// ---------- Shared screens (registered in every role stack) ----------
export type SharedStackParams = {
  Notifications: undefined
  Profile: undefined
  WebViewer: { url: string; title?: string; resolve?: boolean }
  Doubts: undefined
  DoubtThread: { id: string }
  Contact: undefined
  Privacy: undefined
  Terms: undefined
}

// ---------- Student ----------
export type StudentTabParamList = {
  StudentDashboard: undefined
  StudentPapers: undefined
  StudentHomework: undefined
  StudentResults: undefined
  StudentMessages: undefined
}
export type StudentStackParamList = SharedStackParams & {
  StudentTabs: NavigatorScreenParams<StudentTabParamList> | undefined
  StudentAttendance: undefined
  StudentPayments: { payId?: string } | undefined
  StudentCalendar: undefined
  StudentExams: undefined
  StudentTestPapers: undefined
  StudentQuestionPapers: undefined
  StudentMaterials: undefined
  StudentQuizzes: undefined
  StudentQuizAttempt: { id: string }
  StudentHomeworkView: { id: string }
  StudentChat: { tutorId: string; tutorName?: string | null; tutorEmail?: string | null }
}

// ---------- Tutor ----------
export type TutorTabParamList = {
  TutorDashboard: undefined
  TutorTestPapers: undefined
  TutorHomework: undefined
  TutorMarks: undefined
  TutorMessages: undefined
}
export type TutorStackParamList = SharedStackParams & {
  TutorTabs: NavigatorScreenParams<TutorTabParamList> | undefined
  TutorTimings: undefined
  TutorCalendar: undefined
  TutorBatches: undefined
  TutorAttendance: { batchId?: string; preset?: 'present' } | undefined
  TutorFees: { studentId?: string } | undefined
  TutorMaterials: { batchId?: string } | undefined
  TutorQuizBuilder: undefined
  TutorTestPaperUpload: undefined
  TutorTestPaperSubmissions: { id: string }
  TutorHomeworkSubmissions: { id: string }
  TutorChat: { studentId: string; studentName?: string | null; studentEmail?: string | null }
}

// ---------- Parent ----------
export type ParentTabParamList = {
  ParentDashboard: undefined
  ParentCalendar: undefined
  ParentAttendance: undefined
  ParentResults: undefined
  ParentPayments: undefined
}
export type ParentStackParamList = SharedStackParams & {
  ParentTabs: NavigatorScreenParams<ParentTabParamList> | undefined
}

// ---------- Admin ----------
export type AdminTabParamList = {
  AdminDashboard: undefined
  AdminStudents: undefined
  AdminTutors: undefined
  AdminBatches: undefined
  AdminPayments: undefined
}
export type AdminStackParamList = SharedStackParams & {
  AdminTabs: NavigatorScreenParams<AdminTabParamList> | undefined
  AdminTimings: undefined
  AdminLinking: undefined
  AdminExams: undefined
  AdminAnalytics: undefined
  AdminQuestionPapers: undefined
  AdminSheets: undefined
  AdminBatchEnrollments: { batchId: string }
}

// ---------- Root ----------
export type RootStackParamList = {
  Splash: undefined
  Auth: NavigatorScreenParams<AuthStackParamList> | undefined
  CompleteProfile: undefined
  Student: NavigatorScreenParams<StudentStackParamList> | undefined
  Tutor: NavigatorScreenParams<TutorStackParamList> | undefined
  Parent: NavigatorScreenParams<ParentStackParamList> | undefined
  Admin: NavigatorScreenParams<AdminStackParamList> | undefined
}

export type RoleStackParamList = StudentStackParamList & TutorStackParamList & ParentStackParamList & AdminStackParamList

// Convenience prop types. Tab screens are composite so they can navigate to sibling stack screens.
export type AuthScreenProps<T extends keyof AuthStackParamList> = NativeStackScreenProps<AuthStackParamList, T>
export type StudentScreenProps<T extends keyof StudentStackParamList> = NativeStackScreenProps<StudentStackParamList, T>
export type StudentTabProps<T extends keyof StudentTabParamList> = CompositeScreenProps<BottomTabScreenProps<StudentTabParamList, T>, NativeStackScreenProps<StudentStackParamList>>
export type TutorScreenProps<T extends keyof TutorStackParamList> = NativeStackScreenProps<TutorStackParamList, T>
export type TutorTabProps<T extends keyof TutorTabParamList> = CompositeScreenProps<BottomTabScreenProps<TutorTabParamList, T>, NativeStackScreenProps<TutorStackParamList>>
export type ParentScreenProps<T extends keyof ParentStackParamList> = NativeStackScreenProps<ParentStackParamList, T>
export type ParentTabProps<T extends keyof ParentTabParamList> = CompositeScreenProps<BottomTabScreenProps<ParentTabParamList, T>, NativeStackScreenProps<ParentStackParamList>>
export type AdminScreenProps<T extends keyof AdminStackParamList> = NativeStackScreenProps<AdminStackParamList, T>
export type AdminTabProps<T extends keyof AdminTabParamList> = CompositeScreenProps<BottomTabScreenProps<AdminTabParamList, T>, NativeStackScreenProps<AdminStackParamList>>

export type AppRole = UserRole

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace ReactNavigation {
    // eslint-disable-next-line @typescript-eslint/no-empty-object-type
    interface RootParamList extends RootStackParamList {}
  }
}
