export type UserRole = 'admin' | 'tutor' | 'student' | 'parent'
export type AttendanceStatus = 'present' | 'absent' | 'late'
export type ExamCategory = 'tuition' | 'school'
export type TestPaperType = 'hometest' | 'tuition'
export type SubmissionStatus = 'pending' | 'submitted' | 'reviewed' | 'late'
export type PaymentStatus = 'pending' | 'paid' | 'failed' | 'refunded'
export type ExportStatus = 'pending' | 'processing' | 'completed' | 'failed'
export type PaymentEventType = 'created' | 'paid' | 'overdue' | 'waived' | 'refunded' | 'grace_extended'

export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  public: {
    Tables: {
      profiles: {
        Row: {
          id: string
          email: string
          full_name: string | null
          role: UserRole
          is_active: boolean
          phone: string | null
          father_name: string | null
          father_phone: string | null
          mother_name: string | null
          mother_phone: string | null
          address: string | null
          date_of_birth: string | null
          avatar_url: string | null
          is_payment_locked: boolean
          payment_locked_at: string | null
          payment_lock_reason: string | null
          is_suspended: boolean
          suspended_at: string | null
          suspended_by: string | null
          suspension_reason: string | null
          suspension_ends_at: string | null
          show_read_receipts: boolean
          show_online_status: boolean
          created_at: string
          updated_at: string
        }
        Insert: {
          id: string
          email: string
          full_name?: string | null
          role?: UserRole
          is_active?: boolean
          phone?: string | null
          father_name?: string | null
          father_phone?: string | null
          mother_name?: string | null
          mother_phone?: string | null
          address?: string | null
          date_of_birth?: string | null
          avatar_url?: string | null
          is_payment_locked?: boolean
          payment_locked_at?: string | null
          payment_lock_reason?: string | null
          is_suspended?: boolean
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_reason?: string | null
          suspension_ends_at?: string | null
          show_read_receipts?: boolean
          show_online_status?: boolean
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          email?: string
          full_name?: string | null
          role?: UserRole
          is_active?: boolean
          phone?: string | null
          father_name?: string | null
          father_phone?: string | null
          mother_name?: string | null
          mother_phone?: string | null
          address?: string | null
          date_of_birth?: string | null
          avatar_url?: string | null
          is_payment_locked?: boolean
          payment_locked_at?: string | null
          payment_lock_reason?: string | null
          is_suspended?: boolean
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_reason?: string | null
          suspension_ends_at?: string | null
          show_read_receipts?: boolean
          show_online_status?: boolean
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      batches: {
        Row: {
          id: string
          name: string
          description: string | null
          subject: string
          capacity: number
          schedule: Json | null
          is_active: boolean
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          name: string
          description?: string | null
          subject: string
          capacity?: number
          schedule?: Json | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          name?: string
          description?: string | null
          subject?: string
          capacity?: number
          schedule?: Json | null
          is_active?: boolean
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      enrollments: {
        Row: {
          id: string
          student_id: string
          batch_id: string
          enrolled_at: string
          is_active: boolean
        }
        Insert: {
          id?: string
          student_id: string
          batch_id: string
          enrolled_at?: string
          is_active?: boolean
        }
        Update: {
          id?: string
          student_id?: string
          batch_id?: string
          enrolled_at?: string
          is_active?: boolean
        }
        Relationships: []
      }
      batch_tutors: {
        Row: {
          id: string
          batch_id: string
          tutor_id: string
          is_primary: boolean
          assigned_at: string
        }
        Insert: {
          id?: string
          batch_id: string
          tutor_id: string
          is_primary?: boolean
          assigned_at?: string
        }
        Update: {
          id?: string
          batch_id?: string
          tutor_id?: string
          is_primary?: boolean
          assigned_at?: string
        }
        Relationships: []
      }
      attendance: {
        Row: {
          id: string
          student_id: string
          batch_id: string
          date: string
          status: AttendanceStatus
          marked_by: string | null
          notes: string | null
          created_at: string
        }
        Insert: {
          id?: string
          student_id: string
          batch_id: string
          date: string
          status?: AttendanceStatus
          marked_by?: string | null
          notes?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          student_id?: string
          batch_id?: string
          date?: string
          status?: AttendanceStatus
          marked_by?: string | null
          notes?: string | null
          created_at?: string
        }
        Relationships: []
      }
      attendance_history: {
        Row: {
          id: string
          attendance_id: string
          student_id: string
          batch_id: string
          date: string
          status: AttendanceStatus
          old_status: AttendanceStatus | null
          changed_by: string
          change_reason: string | null
          changed_at: string
        }
        Insert: {
          id?: string
          attendance_id: string
          student_id: string
          batch_id: string
          date: string
          status: AttendanceStatus
          old_status?: AttendanceStatus | null
          changed_by: string
          change_reason?: string | null
          changed_at?: string
        }
        Update: {
          id?: string
          attendance_id?: string
          student_id?: string
          batch_id?: string
          date?: string
          status?: AttendanceStatus
          old_status?: AttendanceStatus | null
          changed_by?: string
          change_reason?: string | null
          changed_at?: string
        }
        Relationships: []
      }
      test_papers: {
        Row: {
          id: string
          title: string
          description: string | null
          batch_id: string | null
          student_id: string | null
          file_url: string
          test_type: TestPaperType
          test_date: string
          uploaded_by: string | null
          is_locked: boolean
          locked_at: string | null
          locked_by: string | null
          version: number
          created_at: string
        }
        Insert: {
          id?: string
          title: string
          description?: string | null
          batch_id?: string | null
          student_id?: string | null
          file_url: string
          test_type?: TestPaperType
          test_date?: string
          uploaded_by?: string | null
          is_locked?: boolean
          locked_at?: string | null
          locked_by?: string | null
          version?: number
          created_at?: string
        }
        Update: {
          id?: string
          title?: string
          description?: string | null
          batch_id?: string | null
          student_id?: string | null
          file_url?: string
          test_type?: TestPaperType
          test_date?: string
          uploaded_by?: string | null
          is_locked?: boolean
          locked_at?: string | null
          locked_by?: string | null
          version?: number
          created_at?: string
        }
        Relationships: []
      }
      test_submissions: {
        Row: {
          id: string
          test_paper_id: string
          student_id: string
          file_url: string
          file_name: string | null
          submitted_at: string
          grade: string | null
          feedback: string | null
          graded_by: string | null
          graded_at: string | null
          is_locked: boolean
        }
        Insert: {
          id?: string
          test_paper_id: string
          student_id: string
          file_url: string
          file_name?: string | null
          submitted_at?: string
          grade?: string | null
          feedback?: string | null
          graded_by?: string | null
          graded_at?: string | null
          is_locked?: boolean
        }
        Update: {
          id?: string
          test_paper_id?: string
          student_id?: string
          file_url?: string
          file_name?: string | null
          submitted_at?: string
          grade?: string | null
          feedback?: string | null
          graded_by?: string | null
          graded_at?: string | null
          is_locked?: boolean
        }
        Relationships: []
      }
      exams: {
        Row: {
          id: string
          name: string
          description: string | null
          batch_id: string
          category: string | null
          exam_date: string
          start_time: string | null
          end_time: string | null
          total_marks: number
          created_by: string | null
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          name: string
          description?: string | null
          batch_id: string
          category?: string | null
          exam_date: string
          start_time?: string | null
          end_time?: string | null
          total_marks?: number
          created_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          name?: string
          description?: string | null
          batch_id?: string
          category?: string | null
          exam_date?: string
          start_time?: string | null
          end_time?: string | null
          total_marks?: number
          created_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      marks: {
        Row: {
          id: string
          exam_id: string
          student_id: string
          score: number
          remarks: string | null
          marksheet_url: string | null
          marksheet_file_name: string | null
          marksheet_photos: Json | null
          graded_by: string | null
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          exam_id: string
          student_id: string
          score: number
          remarks?: string | null
          marksheet_url?: string | null
          marksheet_file_name?: string | null
          marksheet_photos?: Json | null
          graded_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          exam_id?: string
          student_id?: string
          score?: number
          remarks?: string | null
          marksheet_url?: string | null
          marksheet_file_name?: string | null
          marksheet_photos?: Json | null
          graded_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      marks_history: {
        Row: {
          id: string
          marks_id: string
          exam_id: string
          student_id: string
          old_score: number | null
          new_score: number
          old_remarks: string | null
          new_remarks: string | null
          changed_by: string
          change_reason: string | null
          changed_at: string
        }
        Insert: {
          id?: string
          marks_id: string
          exam_id: string
          student_id: string
          old_score?: number | null
          new_score: number
          old_remarks?: string | null
          new_remarks?: string | null
          changed_by: string
          change_reason?: string | null
          changed_at?: string
        }
        Update: {
          id?: string
          marks_id?: string
          exam_id?: string
          student_id?: string
          old_score?: number | null
          new_score?: number
          old_remarks?: string | null
          new_remarks?: string | null
          changed_by?: string
          change_reason?: string | null
          changed_at?: string
        }
        Relationships: []
      }
      batch_materials: {
        Row: {
          id: string
          batch_id: string
          uploaded_by: string
          title: string
          description: string | null
          file_url: string
          file_name: string | null
          created_at: string
        }
        Insert: {
          id?: string
          batch_id: string
          uploaded_by: string
          title: string
          description?: string | null
          file_url: string
          file_name?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          batch_id?: string
          uploaded_by?: string
          title?: string
          description?: string | null
          file_url?: string
          file_name?: string | null
          created_at?: string
        }
        Relationships: []
      }
      homework: {
        Row: {
          id: string
          title: string
          description: string | null
          batch_id: string
          student_id: string | null
          due_date: string | null
          file_url: string | null
          homework_type: 'study' | 'write'
          created_by: string | null
          is_locked: boolean
          auto_lock_after_due: boolean
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          title: string
          description?: string | null
          batch_id: string
          student_id?: string | null
          due_date?: string | null
          file_url?: string | null
          homework_type?: 'study' | 'write'
          created_by?: string | null
          is_locked?: boolean
          auto_lock_after_due?: boolean
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          title?: string
          description?: string | null
          batch_id?: string
          student_id?: string | null
          due_date?: string | null
          file_url?: string | null
          homework_type?: 'study' | 'write'
          created_by?: string | null
          is_locked?: boolean
          auto_lock_after_due?: boolean
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      homework_submissions: {
        Row: {
          id: string
          homework_id: string
          student_id: string
          file_url: string | null
          submitted_at: string
          grade: string | null
          feedback: string | null
          graded_by: string | null
          graded_at: string | null
          is_locked: boolean
        }
        Insert: {
          id?: string
          homework_id: string
          student_id: string
          file_url?: string | null
          submitted_at?: string
          grade?: string | null
          feedback?: string | null
          graded_by?: string | null
          graded_at?: string | null
          is_locked?: boolean
        }
        Update: {
          id?: string
          homework_id?: string
          student_id?: string
          file_url?: string | null
          submitted_at?: string
          grade?: string | null
          feedback?: string | null
          graded_by?: string | null
          graded_at?: string | null
          is_locked?: boolean
        }
        Relationships: []
      }
      messages: {
        Row: {
          id: string
          sender_id: string
          receiver_id: string
          text: string | null
          attachment_url: string | null
          attachment_name: string | null
          is_read: boolean
          delivered_at: string | null
          is_muted: boolean
          muted_by: string | null
          muted_at: string | null
          is_flagged: boolean
          flagged_reason: string | null
          deleted_at?: string | null
          created_at: string
        }
        Insert: {
          id?: string
          sender_id: string
          receiver_id: string
          text?: string | null
          attachment_url?: string | null
          attachment_name?: string | null
          is_read?: boolean
          delivered_at?: string | null
          is_muted?: boolean
          muted_by?: string | null
          muted_at?: string | null
          is_flagged?: boolean
          flagged_reason?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          sender_id?: string
          receiver_id?: string
          text?: string | null
          attachment_url?: string | null
          attachment_name?: string | null
          is_read?: boolean
          delivered_at?: string | null
          is_muted?: boolean
          muted_by?: string | null
          muted_at?: string | null
          is_flagged?: boolean
          flagged_reason?: string | null
          deleted_at?: string | null
          created_at?: string
        }
        Relationships: []
      }
      payments: {
        Row: {
          id: string
          student_id: string
          amount: number
          currency: string
          stripe_payment_id: string | null
          stripe_session_id: string | null
          payment_method: string | null
          transaction_id: string | null
          status: PaymentStatus
          description: string | null
          month: number | null
          year: number | null
          due_date: string | null
          paid_at: string | null
          grace_period_days: number
          is_overdue: boolean
          overdue_at: string | null
          reminder_sent_at: string | null
          waived_by: string | null
          waived_at: string | null
          waived_reason: string | null
          paid_by: string | null
          reference_id: string | null
          verified_by: string | null
          verified_at: string | null
          notes: string | null
          proof_url: string | null
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          student_id: string
          amount: number
          currency?: string
          stripe_payment_id?: string | null
          stripe_session_id?: string | null
          payment_method?: string | null
          transaction_id?: string | null
          status?: PaymentStatus
          description?: string | null
          month?: number | null
          year?: number | null
          due_date?: string | null
          paid_at?: string | null
          grace_period_days?: number
          is_overdue?: boolean
          overdue_at?: string | null
          reminder_sent_at?: string | null
          waived_by?: string | null
          waived_at?: string | null
          waived_reason?: string | null
          paid_by?: string | null
          reference_id?: string | null
          verified_by?: string | null
          verified_at?: string | null
          notes?: string | null
          proof_url?: string | null
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          student_id?: string
          amount?: number
          currency?: string
          stripe_payment_id?: string | null
          stripe_session_id?: string | null
          payment_method?: string | null
          transaction_id?: string | null
          status?: PaymentStatus
          description?: string | null
          month?: number | null
          year?: number | null
          due_date?: string | null
          paid_at?: string | null
          grace_period_days?: number
          is_overdue?: boolean
          overdue_at?: string | null
          reminder_sent_at?: string | null
          waived_by?: string | null
          waived_at?: string | null
          waived_reason?: string | null
          paid_by?: string | null
          reference_id?: string | null
          verified_by?: string | null
          verified_at?: string | null
          notes?: string | null
          proof_url?: string | null
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      payment_events: {
        Row: {
          id: string
          payment_id: string
          event_type: string
          old_status: PaymentStatus | null
          new_status: PaymentStatus | null
          amount_change: number
          metadata: Json
          created_by: string | null
          created_at: string
        }
        Insert: {
          id?: string
          payment_id: string
          event_type: string
          old_status?: PaymentStatus | null
          new_status?: PaymentStatus | null
          amount_change?: number
          metadata?: Json
          created_by?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          payment_id?: string
          event_type?: string
          old_status?: PaymentStatus | null
          new_status?: PaymentStatus | null
          amount_change?: number
          metadata?: Json
          created_by?: string | null
          created_at?: string
        }
        Relationships: []
      }
      parent_student: {
        Row: {
          id: string
          parent_id: string
          student_id: string
          relationship: string
          is_primary: boolean
          can_receive_notifications: boolean
          created_at: string
        }
        Insert: {
          id?: string
          parent_id: string
          student_id: string
          relationship?: string
          is_primary?: boolean
          can_receive_notifications?: boolean
          created_at?: string
        }
        Update: {
          id?: string
          parent_id?: string
          student_id?: string
          relationship?: string
          is_primary?: boolean
          can_receive_notifications?: boolean
          created_at?: string
        }
        Relationships: []
      }
      chat_windows: {
        Row: {
          id: string
          batch_id: string | null
          day_of_week: number | null
          start_time: string
          end_time: string
          is_active: boolean
          created_at: string
        }
        Insert: {
          id?: string
          batch_id?: string | null
          day_of_week?: number | null
          start_time?: string
          end_time?: string
          is_active?: boolean
          created_at?: string
        }
        Update: {
          id?: string
          batch_id?: string | null
          day_of_week?: number | null
          start_time?: string
          end_time?: string
          is_active?: boolean
          created_at?: string
        }
        Relationships: []
      }
      chat_settings: {
        Row: {
          id: string
          setting_key: string
          setting_value: Json
          updated_by: string | null
          updated_at: string
        }
        Insert: {
          id?: string
          setting_key: string
          setting_value: Json
          updated_by?: string | null
          updated_at?: string
        }
        Update: {
          id?: string
          setting_key?: string
          setting_value?: Json
          updated_by?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      file_uploads: {
        Row: {
          id: string
          uploaded_by: string
          bucket_name: string
          file_path: string
          file_name: string
          file_size: number
          mime_type: string | null
          entity_type: string | null
          entity_id: string | null
          is_deleted: boolean
          deleted_at: string | null
          deleted_by: string | null
          created_at: string
        }
        Insert: {
          id?: string
          uploaded_by: string
          bucket_name: string
          file_path: string
          file_name: string
          file_size: number
          mime_type?: string | null
          entity_type?: string | null
          entity_id?: string | null
          is_deleted?: boolean
          deleted_at?: string | null
          deleted_by?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          uploaded_by?: string
          bucket_name?: string
          file_path?: string
          file_name?: string
          file_size?: number
          mime_type?: string | null
          entity_type?: string | null
          entity_id?: string | null
          is_deleted?: boolean
          deleted_at?: string | null
          deleted_by?: string | null
          created_at?: string
        }
        Relationships: []
      }
      notifications: {
        Row: {
          id: string
          user_id: string
          title: string
          message: string
          type: string | null
          link: string | null
          is_read: boolean
          read: boolean
          sender_id: string | null
          sender_name: string | null
          priority: string | null
          related_id: string | null
          created_at: string
        }
        Insert: {
          id?: string
          user_id: string
          title: string
          message: string
          type?: string | null
          link?: string | null
          is_read?: boolean
          read?: boolean
          sender_id?: string | null
          sender_name?: string | null
          priority?: string | null
          related_id?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          user_id?: string
          title?: string
          message?: string
          type?: string | null
          link?: string | null
          is_read?: boolean
          read?: boolean
          sender_id?: string | null
          sender_name?: string | null
          priority?: string | null
          related_id?: string | null
          created_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          }
        ]
      },
      file_limits: {
        Row: {
          id: string
          entity_type: string
          max_file_size_mb: number
          max_files_per_entity: number
          allowed_extensions: string[]
          updated_at: string
        }
        Insert: {
          id?: string
          entity_type: string
          max_file_size_mb?: number
          max_files_per_entity?: number
          allowed_extensions?: string[]
          updated_at?: string
        }
        Update: {
          id?: string
          entity_type?: string
          max_file_size_mb?: number
          max_files_per_entity?: number
          allowed_extensions?: string[]
          updated_at?: string
        }
        Relationships: []
      }
      analytics_daily: {
        Row: {
          id: string
          date: string
          total_students: number
          active_students: number
          total_tutors: number
          active_tutors: number
          total_batches: number
          active_batches: number
          attendance_rate: number | null
          payments_collected: number
          payments_pending: number
          new_enrollments: number
          homework_submitted: number
          tests_taken: number
          messages_sent: number
          created_at: string
        }
        Insert: {
          id?: string
          date?: string
          total_students?: number
          active_students?: number
          total_tutors?: number
          active_tutors?: number
          total_batches?: number
          active_batches?: number
          attendance_rate?: number | null
          payments_collected?: number
          payments_pending?: number
          new_enrollments?: number
          homework_submitted?: number
          tests_taken?: number
          messages_sent?: number
          created_at?: string
        }
        Update: {
          id?: string
          date?: string
          total_students?: number
          active_students?: number
          total_tutors?: number
          active_tutors?: number
          total_batches?: number
          active_batches?: number
          attendance_rate?: number | null
          payments_collected?: number
          payments_pending?: number
          new_enrollments?: number
          homework_submitted?: number
          tests_taken?: number
          messages_sent?: number
          created_at?: string
        }
        Relationships: []
      }
      export_jobs: {
        Row: {
          id: string
          export_type: string
          status: ExportStatus
          filters: Json
          file_url: string | null
          file_name: string | null
          record_count: number | null
          requested_by: string
          started_at: string | null
          completed_at: string | null
          error_message: string | null
          created_at: string
        }
        Insert: {
          id?: string
          export_type: string
          status?: ExportStatus
          filters?: Json
          file_url?: string | null
          file_name?: string | null
          record_count?: number | null
          requested_by: string
          started_at?: string | null
          completed_at?: string | null
          error_message?: string | null
          created_at?: string
        }
        Update: {
          id?: string
          export_type?: string
          status?: ExportStatus
          filters?: Json
          file_url?: string | null
          file_name?: string | null
          record_count?: number | null
          requested_by?: string
          started_at?: string | null
          completed_at?: string | null
          error_message?: string | null
          created_at?: string
        }
        Relationships: []
      }
      access_logs: {
        Row: {
          id: string
          user_id: string
          action: string
          ip_address: string | null
          user_agent: string | null
          metadata: Json
          created_at: string
        }
        Insert: {
          id?: string
          user_id: string
          action: string
          ip_address?: string | null
          user_agent?: string | null
          metadata?: Json
          created_at?: string
        }
        Update: {
          id?: string
          user_id?: string
          action?: string
          ip_address?: string | null
          user_agent?: string | null
          metadata?: Json
          created_at?: string
        }
        Relationships: []
      }
      tuition_timings: {
        Row: {
          id: string
          batch_id: string | null
          date: string
          morning_start_time: string | null
          morning_end_time: string | null
          morning_active: boolean
          morning_notes: string | null
          evening_start_time: string | null
          evening_end_time: string | null
          evening_active: boolean
          evening_notes: string | null
          is_holiday: boolean
          holiday_reason: string | null
          created_by: string | null
          updated_by: string | null
          created_at: string
          updated_at: string
        }
        Insert: {
          id?: string
          batch_id?: string | null
          date: string
          morning_start_time?: string | null
          morning_end_time?: string | null
          morning_active?: boolean
          morning_notes?: string | null
          evening_start_time?: string | null
          evening_end_time?: string | null
          evening_active?: boolean
          evening_notes?: string | null
          is_holiday?: boolean
          holiday_reason?: string | null
          created_by?: string | null
          updated_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Update: {
          id?: string
          batch_id?: string | null
          date?: string
          morning_start_time?: string | null
          morning_end_time?: string | null
          morning_active?: boolean
          morning_notes?: string | null
          evening_start_time?: string | null
          evening_end_time?: string | null
          evening_active?: boolean
          evening_notes?: string | null
          is_holiday?: boolean
          holiday_reason?: string | null
          created_by?: string | null
          updated_by?: string | null
          created_at?: string
          updated_at?: string
        }
        Relationships: []
      }
      quizzes: {
        Row: {
          id: string
          batch_id: string
          exam_id: string | null
          title: string
          description: string | null
          questions: Json
          duration_minutes: number
          max_score: number
          is_published: boolean
          created_by: string
          created_at: string
          student_ids: string[] | null
        }
        Insert: {
          id?: string
          batch_id: string
          exam_id?: string | null
          title: string
          description?: string | null
          questions: Json
          duration_minutes?: number
          max_score?: number
          is_published?: boolean
          created_by?: string
          created_at?: string
          student_ids?: string[] | null
        }
        Update: {
          title?: string
          description?: string | null
          is_published?: boolean
        }
        Relationships: []
      }
      quiz_submissions: {
        Row: {
          id: string
          quiz_id: string
          student_id: string
          answers: Json
          score: number | null
          max_score: number | null
          started_at: string
          submitted_at: string | null
          timed_out: boolean
        }
        Insert: never
        Update: never
        Relationships: []
      }
      doubts: {
        Row: {
          id: string
          student_id: string
          batch_id: string
          subject: string | null
          chapter: string | null
          question: string
          attachment_url: string | null
          attachment_name: string | null
          status: 'open' | 'resolved'
          first_response_at: string | null
          resolved_at: string | null
          resolved_by: string | null
          created_at: string
        }
        Insert: {
          id?: string
          student_id?: string
          batch_id: string
          subject?: string | null
          chapter?: string | null
          question: string
          attachment_url?: string | null
          attachment_name?: string | null
          status?: 'open' | 'resolved'
        }
        Update: {
          status?: 'open' | 'resolved'
          resolved_at?: string | null
          resolved_by?: string | null
        }
        Relationships: []
      }
      doubt_replies: {
        Row: {
          id: string
          doubt_id: string
          sender_id: string
          text: string | null
          attachment_url: string | null
          attachment_name: string | null
          created_at: string
        }
        Insert: {
          id?: string
          doubt_id: string
          sender_id?: string
          text?: string | null
          attachment_url?: string | null
          attachment_name?: string | null
        }
        Update: never
        Relationships: []
      }
    }
    Views: {
      overdue_payments: {
        Row: {
          id: string
          student_id: string
          amount: number
          status: PaymentStatus
          due_date: string
          student_name: string | null
          student_email: string
          student_phone: string | null
          days_overdue: number
        }
        Relationships: []
      }
      student_payment_summary: {
        Row: {
          student_id: string
          full_name: string | null
          email: string
          pending_count: number
          completed_count: number
          pending_amount: number
          paid_amount: number
          last_payment_date: string | null
        }
        Relationships: []
      }
      batch_attendance_summary: {
        Row: {
          batch_id: string
          batch_name: string
          date: string
          total_students: number
          present_count: number
          absent_count: number
          late_count: number
          attendance_rate: number
        }
        Relationships: []
      }
    }
    Functions: {
      is_chat_allowed: {
        Args: Record<string, never>
        Returns: boolean
      }
      has_payment_dues: {
        Args: { user_id: string }
        Returns: boolean
      }
      get_overdue_amount: {
        Args: { user_id: string }
        Returns: number
      }
      update_daily_analytics: {
        Args: Record<string, never>
        Returns: void
      }
      student_quizzes: {
        Args: Record<string, never>
        Returns: {
          id: string
          batch_id: string
          batch_name: string
          title: string
          description: string | null
          duration_minutes: number
          max_score: number
          question_count: number
          created_at: string
          started_at: string | null
          submitted_at: string | null
          score: number | null
          timed_out: boolean
        }[]
      }
      student_quiz_open: {
        Args: { p_quiz_id: string }
        Returns: Json
      }
      student_quiz_save: {
        Args: { p_quiz_id: string; p_answers: Json }
        Returns: void
      }
      student_quiz_submit: {
        Args: { p_quiz_id: string; p_answers: Json }
        Returns: Json
      }
      tutor_quiz_overview: {
        Args: { p_quiz_ids: string[] }
        Returns: {
          quiz_id: string
          student_id: string
          student_name: string
          started_at: string | null
          submitted_at: string | null
          score: number | null
          timed_out: boolean
        }[]
      }
    }
    Enums: {
      user_role: UserRole
      attendance_status: AttendanceStatus
      exam_category: ExamCategory
      submission_status: SubmissionStatus
      payment_status: PaymentStatus
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

// Existing table types
export type Profile = Database['public']['Tables']['profiles']['Row']
export type ProfileInsert = Database['public']['Tables']['profiles']['Insert']
export type ProfileUpdate = Database['public']['Tables']['profiles']['Update']

export type Batch = Database['public']['Tables']['batches']['Row']
export type BatchMaterial = Database['public']['Tables']['batch_materials']['Row']
export type BatchInsert = Database['public']['Tables']['batches']['Insert']
export type BatchUpdate = Database['public']['Tables']['batches']['Update']

export type Enrollment = Database['public']['Tables']['enrollments']['Row']
export type EnrollmentInsert = Database['public']['Tables']['enrollments']['Insert']

export type BatchTutor = Database['public']['Tables']['batch_tutors']['Row']
export type BatchTutorInsert = Database['public']['Tables']['batch_tutors']['Insert']

export type Attendance = Database['public']['Tables']['attendance']['Row']
export type AttendanceInsert = Database['public']['Tables']['attendance']['Insert']

export type AttendanceHistory = Database['public']['Tables']['attendance_history']['Row']
export type AttendanceHistoryInsert = Database['public']['Tables']['attendance_history']['Insert']

export type TestPaper = Database['public']['Tables']['test_papers']['Row']
export type TestPaperInsert = Database['public']['Tables']['test_papers']['Insert']

export type TestSubmission = Database['public']['Tables']['test_submissions']['Row']
export type TestSubmissionInsert = Database['public']['Tables']['test_submissions']['Insert']

export type Exam = Database['public']['Tables']['exams']['Row']
export type ExamInsert = Database['public']['Tables']['exams']['Insert']

export type Marks = Database['public']['Tables']['marks']['Row']
export type MarksInsert = Database['public']['Tables']['marks']['Insert']

export type MarksHistory = Database['public']['Tables']['marks_history']['Row']
export type MarksHistoryInsert = Database['public']['Tables']['marks_history']['Insert']

export type Homework = Database['public']['Tables']['homework']['Row']
export type HomeworkInsert = Database['public']['Tables']['homework']['Insert']

export type HomeworkSubmission = Database['public']['Tables']['homework_submissions']['Row']
export type HomeworkSubmissionInsert = Database['public']['Tables']['homework_submissions']['Insert']

export type Message = Database['public']['Tables']['messages']['Row']
export type MessageInsert = Database['public']['Tables']['messages']['Insert']

export type Payment = Database['public']['Tables']['payments']['Row']
export type PaymentInsert = Database['public']['Tables']['payments']['Insert']

export type PaymentEvent = Database['public']['Tables']['payment_events']['Row']
export type PaymentEventInsert = Database['public']['Tables']['payment_events']['Insert']

export type ParentStudent = Database['public']['Tables']['parent_student']['Row']
export type ParentStudentInsert = Database['public']['Tables']['parent_student']['Insert']

export type ChatWindow = Database['public']['Tables']['chat_windows']['Row']
export type ChatWindowInsert = Database['public']['Tables']['chat_windows']['Insert']

export type ChatSetting = Database['public']['Tables']['chat_settings']['Row']
export type ChatSettingInsert = Database['public']['Tables']['chat_settings']['Insert']

export type FileUpload = Database['public']['Tables']['file_uploads']['Row']
export type FileUploadInsert = Database['public']['Tables']['file_uploads']['Insert']

export type FileLimit = Database['public']['Tables']['file_limits']['Row']
export type FileLimitInsert = Database['public']['Tables']['file_limits']['Insert']

export type AnalyticsDaily = Database['public']['Tables']['analytics_daily']['Row']
export type AnalyticsDailyInsert = Database['public']['Tables']['analytics_daily']['Insert']

export type ExportJob = Database['public']['Tables']['export_jobs']['Row']
export type ExportJobInsert = Database['public']['Tables']['export_jobs']['Insert']

export type AccessLog = Database['public']['Tables']['access_logs']['Row']
export type AccessLogInsert = Database['public']['Tables']['access_logs']['Insert']

export type TuitionTiming = Database['public']['Tables']['tuition_timings']['Row']
export type TuitionTimingInsert = Database['public']['Tables']['tuition_timings']['Insert']
export type TuitionTimingUpdate = Database['public']['Tables']['tuition_timings']['Update']

export type Quiz = Database['public']['Tables']['quizzes']['Row']
export type QuizSubmission = Database['public']['Tables']['quiz_submissions']['Row']
export type StudentQuiz = Database['public']['Functions']['student_quizzes']['Returns'][number]
export type TutorQuizOverviewRow = Database['public']['Functions']['tutor_quiz_overview']['Returns'][number]
export type Doubt = Database['public']['Tables']['doubts']['Row']
export type DoubtReply = Database['public']['Tables']['doubt_replies']['Row']

// View types
export type OverduePayment = Database['public']['Views']['overdue_payments']['Row']
export type StudentPaymentSummary = Database['public']['Views']['student_payment_summary']['Row']
export type BatchAttendanceSummary = Database['public']['Views']['batch_attendance_summary']['Row']

// File upload entity types
export type FileEntityType = 'homework' | 'homework_submission' | 'test_paper' | 'test_submission' | 'chat_attachment' | 'avatar'

// Constants for file limits
export const FILE_SIZE_LIMITS = {
  homework: 10 * 1024 * 1024, // 10MB
  homework_submission: 10 * 1024 * 1024, // 10MB
  test_paper: 20 * 1024 * 1024, // 20MB
  test_submission: 15 * 1024 * 1024, // 15MB
  chat_attachment: 5 * 1024 * 1024, // 5MB
  avatar: 2 * 1024 * 1024, // 2MB
} as const

export const ALLOWED_EXTENSIONS = {
  homework: ['pdf', 'doc', 'docx'],
  homework_submission: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
  test_paper: ['pdf'],
  test_submission: ['pdf', 'jpg', 'jpeg', 'png'],
  chat_attachment: ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'],
  avatar: ['jpg', 'jpeg', 'png', 'webp'],
} as const

export const MAX_FILES_PER_ENTITY = {
  homework: 1,
  homework_submission: 3,
  test_paper: 1,
  test_submission: 5,
  chat_attachment: 1,
  avatar: 1,
} as const
