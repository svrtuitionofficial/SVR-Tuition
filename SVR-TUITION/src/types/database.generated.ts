// Generated from Supabase Production (vgdlqzytxbgphqfkqfyl) public schema on 2026-12-25.
// Keep src/types/database.ts for manual domain aliases & backward compatibility.

export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  // Allows to automatically instantiate createClient with right options
  // instead of createClient<Database, { PostgrestVersion: 'XX' }>(URL, KEY)
  __InternalSupabase: {
    PostgrestVersion: "14.1"
  }
  public: {
    Tables: {
      access_logs: {
        Row: {
          action: string
          created_at: string
          id: string
          ip_address: string | null
          metadata: Json | null
          user_agent: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          action: string
          created_at?: string
          id?: string
          ip_address?: string | null
          metadata?: Json | null
          user_agent?: string | null
          user_id: string
        }
        Update: {
          action?: string
          created_at?: string
          id?: string
          ip_address?: string | null
          metadata?: Json | null
          user_agent?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "access_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "access_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "access_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "access_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      admin_scopes: {
        Row: {
          admin_id: string
          sections: string[]
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          admin_id: string
          sections?: string[]
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          admin_id?: string
          sections?: string[]
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "admin_scopes_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_admin_id_fkey"
            columns: ["admin_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "admin_scopes_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "admin_scopes_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      ai_answer_feedback: {
        Row: {
          chapter: string | null
          created_at: string
          id: string
          max_marks: number | null
          question: string | null
          result: NonNullable<Json>
          student_id: string
          subject: string | null
        }
        ComputedFields: never
        Insert: {
          chapter?: string | null
          created_at?: string
          id?: string
          max_marks?: number | null
          question?: string | null
          result: NonNullable<Json>
          student_id: string
          subject?: string | null
        }
        Update: {
          chapter?: string | null
          created_at?: string
          id?: string
          max_marks?: number | null
          question?: string | null
          result?: NonNullable<Json>
          student_id?: string
          subject?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "ai_answer_feedback_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_answer_feedback_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_answer_feedback_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_answer_feedback_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      ai_generated_papers: {
        Row: {
          batch_id: string | null
          class_level: string | null
          created_at: string
          created_by: string
          id: string
          paper: NonNullable<Json>
          subject: string | null
          title: string
          total_marks: number | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          class_level?: string | null
          created_at?: string
          created_by?: string
          id?: string
          paper: NonNullable<Json>
          subject?: string | null
          title: string
          total_marks?: number | null
          updated_at?: string
        }
        Update: {
          batch_id?: string | null
          class_level?: string | null
          created_at?: string
          created_by?: string
          id?: string
          paper?: NonNullable<Json>
          subject?: string | null
          title?: string
          total_marks?: number | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "ai_generated_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "ai_generated_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_generated_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_generated_papers_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_generated_papers_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_generated_papers_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_generated_papers_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      ai_usage: {
        Row: {
          created_at: string
          feature: string
          id: string
          latency_ms: number | null
          model: string | null
          ok: boolean
          provider: string | null
          tokens: number | null
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          feature: string
          id?: string
          latency_ms?: number | null
          model?: string | null
          ok?: boolean
          provider?: string | null
          tokens?: number | null
          user_id?: string | null
        }
        Update: {
          created_at?: string
          feature?: string
          id?: string
          latency_ms?: number | null
          model?: string | null
          ok?: boolean
          provider?: string | null
          tokens?: number | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "ai_usage_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_usage_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_usage_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "ai_usage_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      analytics_daily: {
        Row: {
          active_batches: number | null
          active_students: number | null
          active_tutors: number | null
          attendance_rate: number | null
          created_at: string
          date: string
          homework_submitted: number | null
          id: string
          messages_sent: number | null
          new_enrollments: number | null
          payments_collected: number | null
          payments_pending: number | null
          tests_taken: number | null
          total_batches: number | null
          total_students: number | null
          total_tutors: number | null
        }
        ComputedFields: never
        Insert: {
          active_batches?: number | null
          active_students?: number | null
          active_tutors?: number | null
          attendance_rate?: number | null
          created_at?: string
          date?: string
          homework_submitted?: number | null
          id?: string
          messages_sent?: number | null
          new_enrollments?: number | null
          payments_collected?: number | null
          payments_pending?: number | null
          tests_taken?: number | null
          total_batches?: number | null
          total_students?: number | null
          total_tutors?: number | null
        }
        Update: {
          active_batches?: number | null
          active_students?: number | null
          active_tutors?: number | null
          attendance_rate?: number | null
          created_at?: string
          date?: string
          homework_submitted?: number | null
          id?: string
          messages_sent?: number | null
          new_enrollments?: number | null
          payments_collected?: number | null
          payments_pending?: number | null
          tests_taken?: number | null
          total_batches?: number | null
          total_students?: number | null
          total_tutors?: number | null
        }
        Relationships: []
      }
      announcements: {
        Row: {
          audience_label: string | null
          created_at: string
          emailed: boolean
          id: string
          include_parents: boolean
          message: string
          priority: string
          recipient_count: number
          recipients: string[]
          sender_id: string | null
          sender_name: string | null
          sender_role: string | null
          title: string
          type: string
        }
        ComputedFields: never
        Insert: {
          audience_label?: string | null
          created_at?: string
          emailed?: boolean
          id?: string
          include_parents?: boolean
          message: string
          priority?: string
          recipient_count?: number
          recipients?: string[]
          sender_id?: string | null
          sender_name?: string | null
          sender_role?: string | null
          title: string
          type?: string
        }
        Update: {
          audience_label?: string | null
          created_at?: string
          emailed?: boolean
          id?: string
          include_parents?: boolean
          message?: string
          priority?: string
          recipient_count?: number
          recipients?: string[]
          sender_id?: string | null
          sender_name?: string | null
          sender_role?: string | null
          title?: string
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "announcements_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcements_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcements_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "announcements_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      api_rate_limits: {
        Row: {
          count: number
          key: string
          window_start: string
        }
        ComputedFields: never
        Insert: {
          count?: number
          key: string
          window_start: string
        }
        Update: {
          count?: number
          key?: string
          window_start?: string
        }
        Relationships: []
      }
      app_error_reports: {
        Row: {
          app_version: string | null
          context: NonNullable<Json>
          device: string | null
          fingerprint: string
          first_seen: string
          id: string
          kind: string
          last_seen: string
          message: string
          note: string | null
          occurrences: number
          platform: string | null
          resolved_at: string | null
          resolved_by: string | null
          route: string | null
          stack: string | null
          status: string
          user_id: string | null
          user_role: string | null
          users_affected: number
        }
        ComputedFields: never
        Insert: {
          app_version?: string | null
          context?: NonNullable<Json>
          device?: string | null
          fingerprint: string
          first_seen?: string
          id?: string
          kind?: string
          last_seen?: string
          message: string
          note?: string | null
          occurrences?: number
          platform?: string | null
          resolved_at?: string | null
          resolved_by?: string | null
          route?: string | null
          stack?: string | null
          status?: string
          user_id?: string | null
          user_role?: string | null
          users_affected?: number
        }
        Update: {
          app_version?: string | null
          context?: NonNullable<Json>
          device?: string | null
          fingerprint?: string
          first_seen?: string
          id?: string
          kind?: string
          last_seen?: string
          message?: string
          note?: string | null
          occurrences?: number
          platform?: string | null
          resolved_at?: string | null
          resolved_by?: string | null
          route?: string | null
          stack?: string | null
          status?: string
          user_id?: string | null
          user_role?: string | null
          users_affected?: number
        }
        Relationships: [
          {
            foreignKeyName: "app_error_reports_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "app_error_reports_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_error_reports_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      app_release: {
        Row: {
          latest_build: number
          latest_version: string
          min_build: number
          notes: string | null
          platform: string
          store_url: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          latest_build: number
          latest_version: string
          min_build?: number
          notes?: string | null
          platform: string
          store_url?: string | null
          updated_at?: string
        }
        Update: {
          latest_build?: number
          latest_version?: string
          min_build?: number
          notes?: string | null
          platform?: string
          store_url?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      app_settings: {
        Row: {
          key: string
          updated_at: string
          updated_by: string | null
          value: string | null
        }
        ComputedFields: never
        Insert: {
          key: string
          updated_at?: string
          updated_by?: string | null
          value?: string | null
        }
        Update: {
          key?: string
          updated_at?: string
          updated_by?: string | null
          value?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "app_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "app_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      approval_requests: {
        Row: {
          amount: number | null
          created_at: string
          decided_at: string | null
          decided_by: string | null
          id: string
          note: string | null
          payload: NonNullable<Json>
          reason: string | null
          requested_by: string
          result: Json | null
          status: string
          summary: string
          type: string
        }
        ComputedFields: never
        Insert: {
          amount?: number | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          note?: string | null
          payload?: NonNullable<Json>
          reason?: string | null
          requested_by?: string
          result?: Json | null
          status?: string
          summary: string
          type: string
        }
        Update: {
          amount?: number | null
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          note?: string | null
          payload?: NonNullable<Json>
          reason?: string | null
          requested_by?: string
          result?: Json | null
          status?: string
          summary?: string
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "approval_requests_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "approval_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "approval_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      assignment_push_queue: {
        Row: {
          attempts: number
          available_at: string
          created_at: string
          delivered_at: string | null
          id: string
          kind: string
          last_error: string | null
          link: string
          message: string
          title: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          attempts?: number
          available_at?: string
          created_at?: string
          delivered_at?: string | null
          id: string
          kind: string
          last_error?: string | null
          link: string
          message: string
          title: string
          user_id: string
        }
        Update: {
          attempts?: number
          available_at?: string
          created_at?: string
          delivered_at?: string | null
          id?: string
          kind?: string
          last_error?: string | null
          link?: string
          message?: string
          title?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "assignment_push_queue_id_fkey"
            columns: ["id"]
            isOneToOne: true
            referencedRelation: "notifications"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "assignment_push_queue_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "assignment_push_queue_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "assignment_push_queue_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "assignment_push_queue_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      attendance: {
        Row: {
          batch_id: string
          created_at: string
          date: string
          id: string
          late_minutes: number | null
          marked_by: string | null
          notes: string | null
          status: Database["public"]["Enums"]["attendance_status"]
          student_id: string
          updated_at: string | null
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          created_at?: string
          date: string
          id?: string
          late_minutes?: number | null
          marked_by?: string | null
          notes?: string | null
          status?: Database["public"]["Enums"]["attendance_status"]
          student_id: string
          updated_at?: string | null
          updated_by?: string | null
        }
        Update: {
          batch_id?: string
          created_at?: string
          date?: string
          id?: string
          late_minutes?: number | null
          marked_by?: string | null
          notes?: string | null
          status?: Database["public"]["Enums"]["attendance_status"]
          student_id?: string
          updated_at?: string | null
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "attendance_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "attendance_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_marked_by_fkey"
            columns: ["marked_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_marked_by_fkey"
            columns: ["marked_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_marked_by_fkey"
            columns: ["marked_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_marked_by_fkey"
            columns: ["marked_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "attendance_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      attendance_changes: {
        Row: {
          action: string
          attendance_id: string | null
          batch_id: string | null
          changed_at: string
          changed_by: string | null
          date: string | null
          id: string
          new_late_minutes: number | null
          new_notes: string | null
          new_status: string | null
          old_late_minutes: number | null
          old_notes: string | null
          old_status: string | null
          student_id: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          attendance_id?: string | null
          batch_id?: string | null
          changed_at?: string
          changed_by?: string | null
          date?: string | null
          id?: string
          new_late_minutes?: number | null
          new_notes?: string | null
          new_status?: string | null
          old_late_minutes?: number | null
          old_notes?: string | null
          old_status?: string | null
          student_id?: string | null
        }
        Update: {
          action?: string
          attendance_id?: string | null
          batch_id?: string | null
          changed_at?: string
          changed_by?: string | null
          date?: string | null
          id?: string
          new_late_minutes?: number | null
          new_notes?: string | null
          new_status?: string | null
          old_late_minutes?: number | null
          old_notes?: string | null
          old_status?: string | null
          student_id?: string | null
        }
        Relationships: []
      }
      attendance_checkins: {
        Row: {
          batch_id: string | null
          checkin_date: string
          created_at: string
          id: string
          qr_id: string | null
          source: string
          tutor_id: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          checkin_date?: string
          created_at?: string
          id?: string
          qr_id?: string | null
          source: string
          tutor_id: string
        }
        Update: {
          batch_id?: string | null
          checkin_date?: string
          created_at?: string
          id?: string
          qr_id?: string | null
          source?: string
          tutor_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "attendance_checkins_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "attendance_checkins_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_qr_id_fkey"
            columns: ["qr_id"]
            isOneToOne: false
            referencedRelation: "class_qr_codes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_checkins_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      attendance_history: {
        Row: {
          attendance_id: string
          batch_id: string
          change_reason: string | null
          changed_at: string
          changed_by: string
          date: string
          id: string
          old_status: Database["public"]["Enums"]["attendance_status"] | null
          status: Database["public"]["Enums"]["attendance_status"]
          student_id: string
        }
        ComputedFields: never
        Insert: {
          attendance_id: string
          batch_id: string
          change_reason?: string | null
          changed_at?: string
          changed_by: string
          date: string
          id?: string
          old_status?: Database["public"]["Enums"]["attendance_status"] | null
          status: Database["public"]["Enums"]["attendance_status"]
          student_id: string
        }
        Update: {
          attendance_id?: string
          batch_id?: string
          change_reason?: string | null
          changed_at?: string
          changed_by?: string
          date?: string
          id?: string
          old_status?: Database["public"]["Enums"]["attendance_status"] | null
          status?: Database["public"]["Enums"]["attendance_status"]
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "attendance_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "attendance_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      audit_log: {
        Row: {
          action: string
          actor: string | null
          created_at: string
          diff: NonNullable<Json>
          id: number
          row_id: string | null
          table_name: string
        }
        ComputedFields: never
        Insert: {
          action: string
          actor?: string | null
          created_at?: string
          diff?: NonNullable<Json>
          id?: never
          row_id?: string | null
          table_name: string
        }
        Update: {
          action?: string
          actor?: string | null
          created_at?: string
          diff?: NonNullable<Json>
          id?: never
          row_id?: string | null
          table_name?: string
        }
        Relationships: []
      }
      backup_runs: {
        Row: {
          drive_file_url: string | null
          drive_folder_url: string | null
          error: string | null
          finished_at: string | null
          id: string
          size_bytes: number | null
          started_at: string
          status: string
          table_counts: Json | null
          trigger: string
          triggered_by: string | null
        }
        ComputedFields: never
        Insert: {
          drive_file_url?: string | null
          drive_folder_url?: string | null
          error?: string | null
          finished_at?: string | null
          id?: string
          size_bytes?: number | null
          started_at?: string
          status?: string
          table_counts?: Json | null
          trigger: string
          triggered_by?: string | null
        }
        Update: {
          drive_file_url?: string | null
          drive_folder_url?: string | null
          error?: string | null
          finished_at?: string | null
          id?: string
          size_bytes?: number | null
          started_at?: string
          status?: string
          table_counts?: Json | null
          trigger?: string
          triggered_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "backup_runs_triggered_by_fkey"
            columns: ["triggered_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "backup_runs_triggered_by_fkey"
            columns: ["triggered_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "backup_runs_triggered_by_fkey"
            columns: ["triggered_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "backup_runs_triggered_by_fkey"
            columns: ["triggered_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      bank_statement_imports: {
        Row: {
          bank: string | null
          created_at: string
          created_by: string | null
          credit_count: number
          duplicate_count: number
          file_name: string
          id: string
          matched_count: number
          new_count: number
        }
        ComputedFields: never
        Insert: {
          bank?: string | null
          created_at?: string
          created_by?: string | null
          credit_count?: number
          duplicate_count?: number
          file_name: string
          id?: string
          matched_count?: number
          new_count?: number
        }
        Update: {
          bank?: string | null
          created_at?: string
          created_by?: string | null
          credit_count?: number
          duplicate_count?: number
          file_name?: string
          id?: string
          matched_count?: number
          new_count?: number
        }
        Relationships: [
          {
            foreignKeyName: "bank_statement_imports_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bank_statement_imports_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bank_statement_imports_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "bank_statement_imports_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      batch_live_settings: {
        Row: {
          batch_id: string
          meeting_url: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          meeting_url: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          batch_id?: string
          meeting_url?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "batch_live_settings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "batch_live_settings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_live_settings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_live_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_live_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_live_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_live_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      batch_materials: {
        Row: {
          batch_id: string
          created_at: string
          description: string | null
          file_name: string | null
          file_url: string
          id: string
          live_class_id: string | null
          title: string
          uploaded_by: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          created_at?: string
          description?: string | null
          file_name?: string | null
          file_url: string
          id?: string
          live_class_id?: string | null
          title: string
          uploaded_by: string
        }
        Update: {
          batch_id?: string
          created_at?: string
          description?: string | null
          file_name?: string | null
          file_url?: string
          id?: string
          live_class_id?: string | null
          title?: string
          uploaded_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "batch_materials_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "batch_materials_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_live_class_id_fkey"
            columns: ["live_class_id"]
            isOneToOne: false
            referencedRelation: "live_classes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_materials_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      batch_tutors: {
        Row: {
          assigned_at: string
          batch_id: string
          id: string
          is_primary: boolean | null
          tutor_id: string
        }
        ComputedFields: never
        Insert: {
          assigned_at?: string
          batch_id: string
          id?: string
          is_primary?: boolean | null
          tutor_id: string
        }
        Update: {
          assigned_at?: string
          batch_id?: string
          id?: string
          is_primary?: boolean | null
          tutor_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "batch_tutors_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "batch_tutors_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_tutors_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_tutors_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_tutors_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_tutors_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "batch_tutors_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      batches: {
        Row: {
          capacity: number | null
          created_at: string
          description: string | null
          id: string
          is_active: boolean
          name: string
          room_id: string | null
          schedule: Json | null
          subject: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          capacity?: number | null
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          name: string
          room_id?: string | null
          schedule?: Json | null
          subject: string
          updated_at?: string
        }
        Update: {
          capacity?: number | null
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          name?: string
          room_id?: string | null
          schedule?: Json | null
          subject?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "batches_room_id_fkey"
            columns: ["room_id"]
            isOneToOne: false
            referencedRelation: "rooms"
            referencedColumns: ["id"]
          },
        ]
      }
      certificates: {
        Row: {
          created_at: string
          description: string | null
          id: string
          issued_by: string | null
          issued_on: string
          number: string
          revoked: boolean
          student_id: string
          student_name: string
          title: string
          type: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description?: string | null
          id?: string
          issued_by?: string | null
          issued_on?: string
          number?: string
          revoked?: boolean
          student_id: string
          student_name: string
          title: string
          type: string
        }
        Update: {
          created_at?: string
          description?: string | null
          id?: string
          issued_by?: string | null
          issued_on?: string
          number?: string
          revoked?: boolean
          student_id?: string
          student_name?: string
          title?: string
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "certificates_issued_by_fkey"
            columns: ["issued_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_issued_by_fkey"
            columns: ["issued_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_issued_by_fkey"
            columns: ["issued_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_issued_by_fkey"
            columns: ["issued_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "certificates_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "certificates_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      chat_settings: {
        Row: {
          id: string
          setting_key: string
          setting_value: NonNullable<Json>
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          id?: string
          setting_key: string
          setting_value: NonNullable<Json>
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          id?: string
          setting_key?: string
          setting_value?: NonNullable<Json>
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "chat_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      chat_timers: {
        Row: {
          student_id: string
          ttl_seconds: number
          tutor_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          student_id: string
          ttl_seconds: number
          tutor_id: string
          updated_at?: string
        }
        Update: {
          student_id?: string
          ttl_seconds?: number
          tutor_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "chat_timers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "chat_timers_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_timers_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      chat_windows: {
        Row: {
          batch_id: string | null
          created_at: string
          day_of_week: number | null
          end_time: string
          id: string
          is_active: boolean | null
          start_time: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          created_at?: string
          day_of_week?: number | null
          end_time?: string
          id?: string
          is_active?: boolean | null
          start_time?: string
        }
        Update: {
          batch_id?: string | null
          created_at?: string
          day_of_week?: number | null
          end_time?: string
          id?: string
          is_active?: boolean | null
          start_time?: string
        }
        Relationships: [
          {
            foreignKeyName: "chat_windows_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "chat_windows_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "chat_windows_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
        ]
      }
      class_qr_codes: {
        Row: {
          batch_id: string | null
          created_at: string
          created_by: string | null
          id: string
          is_active: boolean
          label: string | null
          rotated_at: string | null
          secret: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          label?: string | null
          rotated_at?: string | null
          secret?: string
        }
        Update: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          is_active?: boolean
          label?: string | null
          rotated_at?: string | null
          secret?: string
        }
        Relationships: [
          {
            foreignKeyName: "class_qr_codes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "class_qr_codes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_qr_codes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_qr_codes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_qr_codes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_qr_codes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "class_qr_codes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      cron_runs: {
        Row: {
          finished_at: string | null
          job: string
          locked_until: string | null
          period: string
          runs: number
          started_at: string | null
          summary: Json | null
        }
        ComputedFields: never
        Insert: {
          finished_at?: string | null
          job: string
          locked_until?: string | null
          period: string
          runs?: number
          started_at?: string | null
          summary?: Json | null
        }
        Update: {
          finished_at?: string | null
          job?: string
          locked_until?: string | null
          period?: string
          runs?: number
          started_at?: string | null
          summary?: Json | null
        }
        Relationships: []
      }
      cron_sent_items: {
        Row: {
          item_key: string
          job: string
          period: string
          sent_at: string
        }
        ComputedFields: never
        Insert: {
          item_key: string
          job: string
          period: string
          sent_at?: string
        }
        Update: {
          item_key?: string
          job?: string
          period?: string
          sent_at?: string
        }
        Relationships: []
      }
      database_maintenance_log: {
        Row: {
          completed_at: string | null
          error_message: string | null
          execution_time_ms: number | null
          id: string
          notes: string | null
          records_affected: number | null
          started_at: string
          status: string
          task_name: string
        }
        ComputedFields: never
        Insert: {
          completed_at?: string | null
          error_message?: string | null
          execution_time_ms?: number | null
          id?: string
          notes?: string | null
          records_affected?: number | null
          started_at?: string
          status?: string
          task_name: string
        }
        Update: {
          completed_at?: string | null
          error_message?: string | null
          execution_time_ms?: number | null
          id?: string
          notes?: string | null
          records_affected?: number | null
          started_at?: string
          status?: string
          task_name?: string
        }
        Relationships: []
      }
      doubt_ai_claims: {
        Row: {
          created_at: string
          doubt_id: string
          id: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          doubt_id: string
          id?: string
          student_id: string
        }
        Update: {
          created_at?: string
          doubt_id?: string
          id?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "doubt_ai_claims_doubt_id_fkey"
            columns: ["doubt_id"]
            isOneToOne: false
            referencedRelation: "doubts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_ai_claims_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_ai_claims_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_ai_claims_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_ai_claims_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      doubt_faqs: {
        Row: {
          answer: string
          batch_id: string
          chapter: string | null
          created_at: string
          created_by: string
          doubt_id: string | null
          id: string
          question: string
          subject: string | null
        }
        ComputedFields: never
        Insert: {
          answer: string
          batch_id: string
          chapter?: string | null
          created_at?: string
          created_by?: string
          doubt_id?: string | null
          id?: string
          question: string
          subject?: string | null
        }
        Update: {
          answer?: string
          batch_id?: string
          chapter?: string | null
          created_at?: string
          created_by?: string
          doubt_id?: string | null
          id?: string
          question?: string
          subject?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "doubt_faqs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "doubt_faqs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_faqs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_faqs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_faqs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_faqs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_faqs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "doubt_faqs_doubt_id_fkey"
            columns: ["doubt_id"]
            isOneToOne: false
            referencedRelation: "doubts"
            referencedColumns: ["id"]
          },
        ]
      }
      doubt_replies: {
        Row: {
          attachment_name: string | null
          attachment_url: string | null
          created_at: string
          doubt_id: string
          id: string
          is_ai: boolean
          sender_id: string | null
          text: string | null
        }
        ComputedFields: never
        Insert: {
          attachment_name?: string | null
          attachment_url?: string | null
          created_at?: string
          doubt_id: string
          id?: string
          is_ai?: boolean
          sender_id?: string | null
          text?: string | null
        }
        Update: {
          attachment_name?: string | null
          attachment_url?: string | null
          created_at?: string
          doubt_id?: string
          id?: string
          is_ai?: boolean
          sender_id?: string | null
          text?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "doubt_replies_doubt_id_fkey"
            columns: ["doubt_id"]
            isOneToOne: false
            referencedRelation: "doubts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_replies_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_replies_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_replies_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubt_replies_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      doubts: {
        Row: {
          attachment_name: string | null
          attachment_url: string | null
          batch_id: string
          chapter: string | null
          created_at: string
          first_response_at: string | null
          id: string
          question: string
          resolved_at: string | null
          resolved_by: string | null
          status: string
          student_id: string
          subject: string | null
        }
        ComputedFields: never
        Insert: {
          attachment_name?: string | null
          attachment_url?: string | null
          batch_id: string
          chapter?: string | null
          created_at?: string
          first_response_at?: string | null
          id?: string
          question: string
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          student_id?: string
          subject?: string | null
        }
        Update: {
          attachment_name?: string | null
          attachment_url?: string | null
          batch_id?: string
          chapter?: string | null
          created_at?: string
          first_response_at?: string | null
          id?: string
          question?: string
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          student_id?: string
          subject?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "doubts_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "doubts_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "doubts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "doubts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      enrollments: {
        Row: {
          batch_id: string
          enrolled_at: string
          id: string
          is_active: boolean
          student_id: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          enrolled_at?: string
          id?: string
          is_active?: boolean
          student_id: string
        }
        Update: {
          batch_id?: string
          enrolled_at?: string
          id?: string
          is_active?: boolean
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "enrollments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "enrollments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "enrollments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "enrollments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "enrollments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "enrollments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "enrollments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      exams: {
        Row: {
          batch_id: string
          category: string | null
          chapter_id: string | null
          created_at: string
          created_by: string | null
          description: string | null
          end_time: string | null
          exam_date: string
          id: string
          name: string
          start_time: string | null
          total_marks: number | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          category?: string | null
          chapter_id?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          end_time?: string | null
          exam_date: string
          id?: string
          name: string
          start_time?: string | null
          total_marks?: number | null
          updated_at?: string
        }
        Update: {
          batch_id?: string
          category?: string | null
          chapter_id?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          end_time?: string | null
          exam_date?: string
          id?: string
          name?: string
          start_time?: string | null
          total_marks?: number | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "exams_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "exams_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "syllabus_chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "exams_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      expense_budgets: {
        Row: {
          category: string
          monthly_limit: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          category: string
          monthly_limit: number
          updated_at?: string
        }
        Update: {
          category?: string
          monthly_limit?: number
          updated_at?: string
        }
        Relationships: []
      }
      expenses: {
        Row: {
          amount: number
          batch_id: string | null
          category: string
          created_at: string
          created_by: string | null
          expense_date: string
          id: string
          is_recurring: boolean
          notes: string | null
          paid_to: string | null
          payment_method: string
          receipt_url: string | null
          reference_no: string | null
          title: string
          tutor_id: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          amount: number
          batch_id?: string | null
          category: string
          created_at?: string
          created_by?: string | null
          expense_date?: string
          id?: string
          is_recurring?: boolean
          notes?: string | null
          paid_to?: string | null
          payment_method?: string
          receipt_url?: string | null
          reference_no?: string | null
          title: string
          tutor_id?: string | null
          updated_at?: string
        }
        Update: {
          amount?: number
          batch_id?: string | null
          category?: string
          created_at?: string
          created_by?: string | null
          expense_date?: string
          id?: string
          is_recurring?: boolean
          notes?: string | null
          paid_to?: string | null
          payment_method?: string
          receipt_url?: string | null
          reference_no?: string | null
          title?: string
          tutor_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "expenses_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "expenses_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "expenses_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "expenses_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      export_jobs: {
        Row: {
          completed_at: string | null
          created_at: string
          error_message: string | null
          export_type: string
          file_name: string | null
          file_url: string | null
          filters: Json | null
          id: string
          record_count: number | null
          requested_by: string
          started_at: string | null
          status: string | null
        }
        ComputedFields: never
        Insert: {
          completed_at?: string | null
          created_at?: string
          error_message?: string | null
          export_type: string
          file_name?: string | null
          file_url?: string | null
          filters?: Json | null
          id?: string
          record_count?: number | null
          requested_by: string
          started_at?: string | null
          status?: string | null
        }
        Update: {
          completed_at?: string | null
          created_at?: string
          error_message?: string | null
          export_type?: string
          file_name?: string | null
          file_url?: string | null
          filters?: Json | null
          id?: string
          record_count?: number | null
          requested_by?: string
          started_at?: string | null
          status?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "export_jobs_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "export_jobs_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "export_jobs_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "export_jobs_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      fee_plans: {
        Row: {
          batch_id: string
          created_at: string
          created_by: string | null
          effective_from: string
          id: string
          monthly_fee: number
          notes: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          created_at?: string
          created_by?: string | null
          effective_from: string
          id?: string
          monthly_fee: number
          notes?: string | null
          updated_at?: string
        }
        Update: {
          batch_id?: string
          created_at?: string
          created_by?: string | null
          effective_from?: string
          id?: string
          monthly_fee?: number
          notes?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "fee_plans_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "fee_plans_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_plans_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_plans_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_plans_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_plans_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_plans_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      fee_rules: {
        Row: {
          due_day: number
          grace_days: number
          id: boolean
          installments_allowed: boolean
          join_cutoff_day: number
          late_fee_cap: number | null
          late_fee_recurring: boolean
          late_fee_type: string
          late_fee_value: number
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          due_day?: number
          grace_days?: number
          id?: boolean
          installments_allowed?: boolean
          join_cutoff_day?: number
          late_fee_cap?: number | null
          late_fee_recurring?: boolean
          late_fee_type?: string
          late_fee_value?: number
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          due_day?: number
          grace_days?: number
          id?: boolean
          installments_allowed?: boolean
          join_cutoff_day?: number
          late_fee_cap?: number | null
          late_fee_recurring?: boolean
          late_fee_type?: string
          late_fee_value?: number
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "fee_rules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_rules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_rules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fee_rules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      file_limits: {
        Row: {
          allowed_extensions: string[] | null
          entity_type: string
          id: string
          max_file_size_mb: number
          max_files_per_entity: number
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          allowed_extensions?: string[] | null
          entity_type: string
          id?: string
          max_file_size_mb?: number
          max_files_per_entity?: number
          updated_at?: string
        }
        Update: {
          allowed_extensions?: string[] | null
          entity_type?: string
          id?: string
          max_file_size_mb?: number
          max_files_per_entity?: number
          updated_at?: string
        }
        Relationships: []
      }
      file_uploads: {
        Row: {
          bucket_name: string
          created_at: string
          deleted_at: string | null
          deleted_by: string | null
          entity_id: string | null
          entity_type: string | null
          file_name: string
          file_path: string
          file_size: number
          id: string
          is_deleted: boolean | null
          mime_type: string | null
          uploaded_by: string
        }
        ComputedFields: never
        Insert: {
          bucket_name: string
          created_at?: string
          deleted_at?: string | null
          deleted_by?: string | null
          entity_id?: string | null
          entity_type?: string | null
          file_name: string
          file_path: string
          file_size: number
          id?: string
          is_deleted?: boolean | null
          mime_type?: string | null
          uploaded_by: string
        }
        Update: {
          bucket_name?: string
          created_at?: string
          deleted_at?: string | null
          deleted_by?: string | null
          entity_id?: string | null
          entity_type?: string | null
          file_name?: string
          file_path?: string
          file_size?: number
          id?: string
          is_deleted?: boolean | null
          mime_type?: string | null
          uploaded_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "file_uploads_deleted_by_fkey"
            columns: ["deleted_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_deleted_by_fkey"
            columns: ["deleted_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_deleted_by_fkey"
            columns: ["deleted_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_deleted_by_fkey"
            columns: ["deleted_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "file_uploads_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "file_uploads_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      holidays: {
        Row: {
          applies_to: string
          batch_ids: string[]
          created_at: string
          created_by: string | null
          date: string
          id: string
          name: string
          notified_at: string | null
        }
        ComputedFields: never
        Insert: {
          applies_to?: string
          batch_ids?: string[]
          created_at?: string
          created_by?: string | null
          date: string
          id?: string
          name: string
          notified_at?: string | null
        }
        Update: {
          applies_to?: string
          batch_ids?: string[]
          created_at?: string
          created_by?: string | null
          date?: string
          id?: string
          name?: string
          notified_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "holidays_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "holidays_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "holidays_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "holidays_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      homework: {
        Row: {
          auto_lock_after_due: boolean | null
          batch_id: string
          created_at: string
          created_by: string | null
          description: string | null
          due_date: string | null
          file_url: string | null
          homework_type: string | null
          id: string
          is_locked: boolean | null
          student_id: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          auto_lock_after_due?: boolean | null
          batch_id: string
          created_at?: string
          created_by?: string | null
          description?: string | null
          due_date?: string | null
          file_url?: string | null
          homework_type?: string | null
          id?: string
          is_locked?: boolean | null
          student_id?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          auto_lock_after_due?: boolean | null
          batch_id?: string
          created_at?: string
          created_by?: string | null
          description?: string | null
          due_date?: string | null
          file_url?: string | null
          homework_type?: string | null
          id?: string
          is_locked?: boolean | null
          student_id?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "homework_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "homework_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "homework_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      homework_submissions: {
        Row: {
          corrected_file_name: string | null
          corrected_file_url: string | null
          feedback: string | null
          file_url: string | null
          grade: string | null
          graded_at: string | null
          graded_by: string | null
          homework_id: string
          id: string
          is_locked: boolean | null
          student_id: string
          submitted_at: string
        }
        ComputedFields: never
        Insert: {
          corrected_file_name?: string | null
          corrected_file_url?: string | null
          feedback?: string | null
          file_url?: string | null
          grade?: string | null
          graded_at?: string | null
          graded_by?: string | null
          homework_id: string
          id?: string
          is_locked?: boolean | null
          student_id: string
          submitted_at?: string
        }
        Update: {
          corrected_file_name?: string | null
          corrected_file_url?: string | null
          feedback?: string | null
          file_url?: string | null
          grade?: string | null
          graded_at?: string | null
          graded_by?: string | null
          homework_id?: string
          id?: string
          is_locked?: boolean | null
          student_id?: string
          submitted_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "homework_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "homework_submissions_homework_id_fkey"
            columns: ["homework_id"]
            isOneToOne: false
            referencedRelation: "homework"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "homework_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      lead_activities: {
        Row: {
          created_at: string
          created_by: string | null
          from_status: string | null
          id: string
          kind: string
          lead_id: string
          note: string | null
          to_status: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          from_status?: string | null
          id?: string
          kind: string
          lead_id: string
          note?: string | null
          to_status?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          from_status?: string | null
          id?: string
          kind?: string
          lead_id?: string
          note?: string | null
          to_status?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "lead_activities_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lead_activities_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lead_activities_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "lead_activities_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "lead_activities_lead_id_fkey"
            columns: ["lead_id"]
            isOneToOne: false
            referencedRelation: "leads"
            referencedColumns: ["id"]
          },
        ]
      }
      leads: {
        Row: {
          area: string | null
          assigned_to: string | null
          board: string | null
          converted_at: string | null
          converted_student_id: string | null
          created_at: string
          created_by: string | null
          demo_at: string | null
          demo_batch_id: string | null
          email: string | null
          follow_up_notified_at: string | null
          id: string
          lost_reason: string | null
          name: string
          next_follow_up_at: string | null
          notes: string | null
          parent_name: string | null
          parent_phone: string | null
          phone: string | null
          referral_code: string | null
          source: string
          standard: string | null
          status: string
          status_changed_at: string
          subjects: string[]
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          area?: string | null
          assigned_to?: string | null
          board?: string | null
          converted_at?: string | null
          converted_student_id?: string | null
          created_at?: string
          created_by?: string | null
          demo_at?: string | null
          demo_batch_id?: string | null
          email?: string | null
          follow_up_notified_at?: string | null
          id?: string
          lost_reason?: string | null
          name: string
          next_follow_up_at?: string | null
          notes?: string | null
          parent_name?: string | null
          parent_phone?: string | null
          phone?: string | null
          referral_code?: string | null
          source?: string
          standard?: string | null
          status?: string
          status_changed_at?: string
          subjects?: string[]
          updated_at?: string
        }
        Update: {
          area?: string | null
          assigned_to?: string | null
          board?: string | null
          converted_at?: string | null
          converted_student_id?: string | null
          created_at?: string
          created_by?: string | null
          demo_at?: string | null
          demo_batch_id?: string | null
          email?: string | null
          follow_up_notified_at?: string | null
          id?: string
          lost_reason?: string | null
          name?: string
          next_follow_up_at?: string | null
          notes?: string | null
          parent_name?: string | null
          parent_phone?: string | null
          phone?: string | null
          referral_code?: string | null
          source?: string
          standard?: string | null
          status?: string
          status_changed_at?: string
          subjects?: string[]
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "leads_assigned_to_fkey"
            columns: ["assigned_to"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_assigned_to_fkey"
            columns: ["assigned_to"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_assigned_to_fkey"
            columns: ["assigned_to"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_assigned_to_fkey"
            columns: ["assigned_to"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "leads_converted_student_id_fkey"
            columns: ["converted_student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_converted_student_id_fkey"
            columns: ["converted_student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_converted_student_id_fkey"
            columns: ["converted_student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_converted_student_id_fkey"
            columns: ["converted_student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "leads_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "leads_demo_batch_id_fkey"
            columns: ["demo_batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "leads_demo_batch_id_fkey"
            columns: ["demo_batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leads_demo_batch_id_fkey"
            columns: ["demo_batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
        ]
      }
      leave_requests: {
        Row: {
          created_at: string
          end_date: string
          id: string
          reason: string
          requested_by: string
          review_note: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          start_date: string
          status: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          end_date: string
          id?: string
          reason: string
          requested_by?: string
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          start_date: string
          status?: string
          student_id: string
        }
        Update: {
          created_at?: string
          end_date?: string
          id?: string
          reason?: string
          requested_by?: string
          review_note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          start_date?: string
          status?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "leave_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_requested_by_fkey"
            columns: ["requested_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "leave_requests_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_reviewed_by_fkey"
            columns: ["reviewed_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "leave_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "leave_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      live_class_attendance: {
        Row: {
          id: string
          joined_at: string
          left_at: string | null
          live_class_id: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          id?: string
          joined_at?: string
          left_at?: string | null
          live_class_id: string
          student_id: string
        }
        Update: {
          id?: string
          joined_at?: string
          left_at?: string | null
          live_class_id?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "live_class_attendance_live_class_id_fkey"
            columns: ["live_class_id"]
            isOneToOne: false
            referencedRelation: "live_classes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_class_attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_class_attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_class_attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_class_attendance_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      live_classes: {
        Row: {
          attendance_marked_at: string | null
          batch_id: string
          created_at: string | null
          ended_at: string | null
          id: string
          meeting_url: string | null
          reminder_sent_at: string | null
          room_name: string
          scheduled_at: string | null
          started_at: string | null
          status: string | null
          topic: string | null
          tutor_id: string
        }
        ComputedFields: never
        Insert: {
          attendance_marked_at?: string | null
          batch_id: string
          created_at?: string | null
          ended_at?: string | null
          id?: string
          meeting_url?: string | null
          reminder_sent_at?: string | null
          room_name?: string
          scheduled_at?: string | null
          started_at?: string | null
          status?: string | null
          topic?: string | null
          tutor_id: string
        }
        Update: {
          attendance_marked_at?: string | null
          batch_id?: string
          created_at?: string | null
          ended_at?: string | null
          id?: string
          meeting_url?: string | null
          reminder_sent_at?: string | null
          room_name?: string
          scheduled_at?: string | null
          started_at?: string | null
          status?: string | null
          topic?: string | null
          tutor_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "live_classes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "live_classes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_classes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_classes_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_classes_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_classes_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_classes_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      marketing_consents: {
        Row: {
          show_on_toppers: boolean
          show_photo: boolean
          student_id: string
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          show_on_toppers?: boolean
          show_photo?: boolean
          student_id: string
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          show_on_toppers?: boolean
          show_photo?: boolean
          student_id?: string
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "marketing_consents_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "marketing_consents_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marketing_consents_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      marks: {
        Row: {
          created_at: string
          exam_id: string
          graded_by: string | null
          id: string
          marksheet_file_name: string | null
          marksheet_photos: Json | null
          marksheet_url: string | null
          remarks: string | null
          score: number
          student_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          exam_id: string
          graded_by?: string | null
          id?: string
          marksheet_file_name?: string | null
          marksheet_photos?: Json | null
          marksheet_url?: string | null
          remarks?: string | null
          score: number
          student_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          exam_id?: string
          graded_by?: string | null
          id?: string
          marksheet_file_name?: string | null
          marksheet_photos?: Json | null
          marksheet_url?: string | null
          remarks?: string | null
          score?: number
          student_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "marks_exam_id_fkey"
            columns: ["exam_id"]
            isOneToOne: false
            referencedRelation: "exams"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "marks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      marks_history: {
        Row: {
          change_reason: string | null
          changed_at: string
          changed_by: string
          exam_id: string
          id: string
          marks_id: string
          new_remarks: string | null
          new_score: number
          old_remarks: string | null
          old_score: number | null
          student_id: string
        }
        ComputedFields: never
        Insert: {
          change_reason?: string | null
          changed_at?: string
          changed_by: string
          exam_id: string
          id?: string
          marks_id: string
          new_remarks?: string | null
          new_score: number
          old_remarks?: string | null
          old_score?: number | null
          student_id: string
        }
        Update: {
          change_reason?: string | null
          changed_at?: string
          changed_by?: string
          exam_id?: string
          id?: string
          marks_id?: string
          new_remarks?: string | null
          new_score?: number
          old_remarks?: string | null
          old_score?: number | null
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "marks_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "marks_history_changed_by_fkey"
            columns: ["changed_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      message_deliveries: {
        Row: {
          body: string
          created_at: string
          email: string | null
          email_status: string | null
          id: string
          message_id: string
          notification_id: string | null
          phone: string | null
          push_status: string | null
          recipient_name: string | null
          recipient_role: string | null
          run_no: number
          student_id: string | null
          title: string
          user_id: string | null
          wa_sent_at: string | null
          wa_sent_by: string | null
          wa_status: string | null
        }
        ComputedFields: never
        Insert: {
          body: string
          created_at?: string
          email?: string | null
          email_status?: string | null
          id?: string
          message_id: string
          notification_id?: string | null
          phone?: string | null
          push_status?: string | null
          recipient_name?: string | null
          recipient_role?: string | null
          run_no?: number
          student_id?: string | null
          title: string
          user_id?: string | null
          wa_sent_at?: string | null
          wa_sent_by?: string | null
          wa_status?: string | null
        }
        Update: {
          body?: string
          created_at?: string
          email?: string | null
          email_status?: string | null
          id?: string
          message_id?: string
          notification_id?: string | null
          phone?: string | null
          push_status?: string | null
          recipient_name?: string | null
          recipient_role?: string | null
          run_no?: number
          student_id?: string | null
          title?: string
          user_id?: string | null
          wa_sent_at?: string | null
          wa_sent_by?: string | null
          wa_status?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "message_deliveries_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: false
            referencedRelation: "scheduled_messages"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "message_deliveries_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "message_deliveries_wa_sent_by_fkey"
            columns: ["wa_sent_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_wa_sent_by_fkey"
            columns: ["wa_sent_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_wa_sent_by_fkey"
            columns: ["wa_sent_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_deliveries_wa_sent_by_fkey"
            columns: ["wa_sent_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      message_templates: {
        Row: {
          body: string
          category: string
          channels: string[]
          created_at: string
          created_by: string | null
          id: string
          is_system: boolean
          name: string
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          body: string
          category?: string
          channels?: string[]
          created_at?: string
          created_by?: string | null
          id?: string
          is_system?: boolean
          name: string
          title?: string
          updated_at?: string
        }
        Update: {
          body?: string
          category?: string
          channels?: string[]
          created_at?: string
          created_by?: string | null
          id?: string
          is_system?: boolean
          name?: string
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "message_templates_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_templates_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_templates_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_templates_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      message_triggers: {
        Row: {
          channels: string[]
          config: NonNullable<Json>
          enabled: boolean
          event: string
          send_to: string
          template_id: string | null
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          channels?: string[]
          config?: NonNullable<Json>
          enabled?: boolean
          event: string
          send_to?: string
          template_id?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          channels?: string[]
          config?: NonNullable<Json>
          enabled?: boolean
          event?: string
          send_to?: string
          template_id?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "message_triggers_template_id_fkey"
            columns: ["template_id"]
            isOneToOne: false
            referencedRelation: "message_templates"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_triggers_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_triggers_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_triggers_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "message_triggers_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      messages: {
        Row: {
          attachment_name: string | null
          attachment_url: string | null
          batch_id: string | null
          created_at: string
          deleted_at: string | null
          delivered_at: string | null
          edited_at: string | null
          expires_at: string | null
          flagged_reason: string | null
          forwarded: boolean
          id: string
          is_flagged: boolean | null
          is_muted: boolean | null
          is_read: boolean | null
          muted_at: string | null
          muted_by: string | null
          receiver_id: string | null
          reply_to_id: string | null
          sender_id: string
          text: string | null
        }
        ComputedFields: never
        Insert: {
          attachment_name?: string | null
          attachment_url?: string | null
          batch_id?: string | null
          created_at?: string
          deleted_at?: string | null
          delivered_at?: string | null
          edited_at?: string | null
          expires_at?: string | null
          flagged_reason?: string | null
          forwarded?: boolean
          id?: string
          is_flagged?: boolean | null
          is_muted?: boolean | null
          is_read?: boolean | null
          muted_at?: string | null
          muted_by?: string | null
          receiver_id?: string | null
          reply_to_id?: string | null
          sender_id: string
          text?: string | null
        }
        Update: {
          attachment_name?: string | null
          attachment_url?: string | null
          batch_id?: string | null
          created_at?: string
          deleted_at?: string | null
          delivered_at?: string | null
          edited_at?: string | null
          expires_at?: string | null
          flagged_reason?: string | null
          forwarded?: boolean
          id?: string
          is_flagged?: boolean | null
          is_muted?: boolean | null
          is_read?: boolean | null
          muted_at?: string | null
          muted_by?: string | null
          receiver_id?: string | null
          reply_to_id?: string | null
          sender_id?: string
          text?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "messages_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "messages_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_muted_by_fkey"
            columns: ["muted_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_muted_by_fkey"
            columns: ["muted_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_muted_by_fkey"
            columns: ["muted_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_muted_by_fkey"
            columns: ["muted_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "messages_receiver_id_fkey"
            columns: ["receiver_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_receiver_id_fkey"
            columns: ["receiver_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_receiver_id_fkey"
            columns: ["receiver_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_receiver_id_fkey"
            columns: ["receiver_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "messages_reply_to_id_fkey"
            columns: ["reply_to_id"]
            isOneToOne: false
            referencedRelation: "messages"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "messages_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      mock_attempts: {
        Row: {
          answers: NonNullable<Json>
          auto_submitted: boolean
          correct: number | null
          deadline_at: string
          id: string
          max_score: number | null
          question_order: number[]
          quiz_id: string
          score: number | null
          started_at: string
          student_id: string
          submitted_at: string | null
          unattempted: number | null
          wrong: number | null
        }
        ComputedFields: never
        Insert: {
          answers?: NonNullable<Json>
          auto_submitted?: boolean
          correct?: number | null
          deadline_at: string
          id?: string
          max_score?: number | null
          question_order?: number[]
          quiz_id: string
          score?: number | null
          started_at?: string
          student_id: string
          submitted_at?: string | null
          unattempted?: number | null
          wrong?: number | null
        }
        Update: {
          answers?: NonNullable<Json>
          auto_submitted?: boolean
          correct?: number | null
          deadline_at?: string
          id?: string
          max_score?: number | null
          question_order?: number[]
          quiz_id?: string
          score?: number | null
          started_at?: string
          student_id?: string
          submitted_at?: string | null
          unattempted?: number | null
          wrong?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "mock_attempts_quiz_id_fkey"
            columns: ["quiz_id"]
            isOneToOne: false
            referencedRelation: "quizzes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "mock_attempts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "mock_attempts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "mock_attempts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "mock_attempts_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      notification_dispatch_log: {
        Row: {
          created_at: string
          dispatch_key: string
          id: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          dispatch_key: string
          id?: string
          user_id: string
        }
        Update: {
          created_at?: string
          dispatch_key?: string
          id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "notification_dispatch_log_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_dispatch_log_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_dispatch_log_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notification_dispatch_log_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      notifications: {
        Row: {
          created_at: string
          id: string
          is_read: boolean | null
          link: string | null
          message: string
          priority: string | null
          read: boolean | null
          related_id: string | null
          sender_id: string | null
          sender_name: string | null
          title: string
          type: string | null
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          is_read?: boolean | null
          link?: string | null
          message: string
          priority?: string | null
          read?: boolean | null
          related_id?: string | null
          sender_id?: string | null
          sender_name?: string | null
          title: string
          type?: string | null
          user_id?: string | null
        }
        Update: {
          created_at?: string
          id?: string
          is_read?: boolean | null
          link?: string | null
          message?: string
          priority?: string | null
          read?: boolean | null
          related_id?: string | null
          sender_id?: string | null
          sender_name?: string | null
          title?: string
          type?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "notifications_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_sender_id_fkey"
            columns: ["sender_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      offline_queue_sync_logs: {
        Row: {
          created_at: string
          dead_lettered: boolean | null
          error_message: string | null
          id: string
          notes: string | null
          request_body: string | null
          request_method: string
          request_url: string
          response_status: number | null
          retry_count: number | null
          sync_tag: string
          synced: boolean | null
          synced_at: string | null
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          dead_lettered?: boolean | null
          error_message?: string | null
          id?: string
          notes?: string | null
          request_body?: string | null
          request_method?: string
          request_url: string
          response_status?: number | null
          retry_count?: number | null
          sync_tag: string
          synced?: boolean | null
          synced_at?: string | null
          user_id?: string | null
        }
        Update: {
          created_at?: string
          dead_lettered?: boolean | null
          error_message?: string | null
          id?: string
          notes?: string | null
          request_body?: string | null
          request_method?: string
          request_url?: string
          response_status?: number | null
          retry_count?: number | null
          sync_tag?: string
          synced?: boolean | null
          synced_at?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "offline_queue_sync_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "offline_queue_sync_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "offline_queue_sync_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "offline_queue_sync_logs_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      other_income: {
        Row: {
          amount: number
          category: string
          created_at: string
          created_by: string | null
          id: string
          income_date: string
          notes: string | null
          payment_method: string
          title: string
        }
        ComputedFields: never
        Insert: {
          amount: number
          category: string
          created_at?: string
          created_by?: string | null
          id?: string
          income_date?: string
          notes?: string | null
          payment_method?: string
          title: string
        }
        Update: {
          amount?: number
          category?: string
          created_at?: string
          created_by?: string | null
          id?: string
          income_date?: string
          notes?: string | null
          payment_method?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "other_income_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "other_income_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "other_income_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "other_income_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      owner_settings: {
        Row: {
          approval_rules: NonNullable<Json>
          id: number
          require_admin_mfa: boolean
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          approval_rules?: NonNullable<Json>
          id?: number
          require_admin_mfa?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          approval_rules?: NonNullable<Json>
          id?: number
          require_admin_mfa?: boolean
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "owner_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "owner_settings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      parent_student: {
        Row: {
          can_receive_notifications: boolean | null
          created_at: string
          id: string
          is_primary: boolean | null
          parent_id: string
          relationship: string | null
          student_id: string
        }
        ComputedFields: never
        Insert: {
          can_receive_notifications?: boolean | null
          created_at?: string
          id?: string
          is_primary?: boolean | null
          parent_id: string
          relationship?: string | null
          student_id: string
        }
        Update: {
          can_receive_notifications?: boolean | null
          created_at?: string
          id?: string
          is_primary?: boolean | null
          parent_id?: string
          relationship?: string | null
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "parent_student_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_parent_id_fkey"
            columns: ["parent_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "parent_student_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "parent_student_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      payment_audit: {
        Row: {
          action: string
          actor_id: string | null
          actor_role: string | null
          amount: number | null
          created_at: string
          id: string
          month: number | null
          new_status: string | null
          old_amount: number | null
          old_status: string | null
          payment_id: string | null
          payment_method: string | null
          student_id: string | null
          year: number | null
        }
        ComputedFields: never
        Insert: {
          action: string
          actor_id?: string | null
          actor_role?: string | null
          amount?: number | null
          created_at?: string
          id?: string
          month?: number | null
          new_status?: string | null
          old_amount?: number | null
          old_status?: string | null
          payment_id?: string | null
          payment_method?: string | null
          student_id?: string | null
          year?: number | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          actor_role?: string | null
          amount?: number | null
          created_at?: string
          id?: string
          month?: number | null
          new_status?: string | null
          old_amount?: number | null
          old_status?: string | null
          payment_id?: string | null
          payment_method?: string | null
          student_id?: string | null
          year?: number | null
        }
        Relationships: []
      }
      payment_events: {
        Row: {
          amount_change: number | null
          created_at: string
          created_by: string | null
          event_type: string
          id: string
          metadata: Json | null
          new_status: Database["public"]["Enums"]["payment_status"] | null
          old_status: Database["public"]["Enums"]["payment_status"] | null
          payment_id: string
        }
        ComputedFields: never
        Insert: {
          amount_change?: number | null
          created_at?: string
          created_by?: string | null
          event_type: string
          id?: string
          metadata?: Json | null
          new_status?: Database["public"]["Enums"]["payment_status"] | null
          old_status?: Database["public"]["Enums"]["payment_status"] | null
          payment_id: string
        }
        Update: {
          amount_change?: number | null
          created_at?: string
          created_by?: string | null
          event_type?: string
          id?: string
          metadata?: Json | null
          new_status?: Database["public"]["Enums"]["payment_status"] | null
          old_status?: Database["public"]["Enums"]["payment_status"] | null
          payment_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "payment_events_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_events_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_events_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_events_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      payments: {
        Row: {
          amount: number
          bundle_ref: string | null
          created_at: string
          currency: string | null
          description: string | null
          due_date: string | null
          grace_period_days: number | null
          id: string
          is_overdue: boolean | null
          month: number | null
          notes: string | null
          overdue_at: string | null
          paid_at: string | null
          paid_by: string | null
          payment_method: string | null
          proof_url: string | null
          reference_id: string | null
          reminder_sent_at: string | null
          status: Database["public"]["Enums"]["payment_status"] | null
          stripe_payment_id: string | null
          stripe_session_id: string | null
          student_id: string
          transaction_id: string | null
          updated_at: string
          verified_at: string | null
          verified_by: string | null
          waived_at: string | null
          waived_by: string | null
          waived_reason: string | null
          year: number | null
        }
        ComputedFields: never
        Insert: {
          amount: number
          bundle_ref?: string | null
          created_at?: string
          currency?: string | null
          description?: string | null
          due_date?: string | null
          grace_period_days?: number | null
          id?: string
          is_overdue?: boolean | null
          month?: number | null
          notes?: string | null
          overdue_at?: string | null
          paid_at?: string | null
          paid_by?: string | null
          payment_method?: string | null
          proof_url?: string | null
          reference_id?: string | null
          reminder_sent_at?: string | null
          status?: Database["public"]["Enums"]["payment_status"] | null
          stripe_payment_id?: string | null
          stripe_session_id?: string | null
          student_id: string
          transaction_id?: string | null
          updated_at?: string
          verified_at?: string | null
          verified_by?: string | null
          waived_at?: string | null
          waived_by?: string | null
          waived_reason?: string | null
          year?: number | null
        }
        Update: {
          amount?: number
          bundle_ref?: string | null
          created_at?: string
          currency?: string | null
          description?: string | null
          due_date?: string | null
          grace_period_days?: number | null
          id?: string
          is_overdue?: boolean | null
          month?: number | null
          notes?: string | null
          overdue_at?: string | null
          paid_at?: string | null
          paid_by?: string | null
          payment_method?: string | null
          proof_url?: string | null
          reference_id?: string | null
          reminder_sent_at?: string | null
          status?: Database["public"]["Enums"]["payment_status"] | null
          stripe_payment_id?: string | null
          stripe_session_id?: string | null
          student_id?: string
          transaction_id?: string | null
          updated_at?: string
          verified_at?: string | null
          verified_by?: string | null
          waived_at?: string | null
          waived_by?: string | null
          waived_reason?: string | null
          year?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "payments_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payments_verified_by_fkey"
            columns: ["verified_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_verified_by_fkey"
            columns: ["verified_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_verified_by_fkey"
            columns: ["verified_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_verified_by_fkey"
            columns: ["verified_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      payroll_lines: {
        Row: {
          adjustments: NonNullable<Json>
          adjustments_total: number
          base_amount: number
          batch_share: NonNullable<Json>
          breakdown: NonNullable<Json>
          classes: number
          created_at: string
          expense_id: string | null
          id: string
          minutes: number
          net_amount: number
          paid_by: string | null
          paid_on: string | null
          payment_method: string | null
          reference_no: string | null
          run_id: string
          status: string
          students: number
          tutor_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          adjustments?: NonNullable<Json>
          adjustments_total?: number
          base_amount?: number
          batch_share?: NonNullable<Json>
          breakdown?: NonNullable<Json>
          classes?: number
          created_at?: string
          expense_id?: string | null
          id?: string
          minutes?: number
          net_amount?: number
          paid_by?: string | null
          paid_on?: string | null
          payment_method?: string | null
          reference_no?: string | null
          run_id: string
          status?: string
          students?: number
          tutor_id: string
          updated_at?: string
        }
        Update: {
          adjustments?: NonNullable<Json>
          adjustments_total?: number
          base_amount?: number
          batch_share?: NonNullable<Json>
          breakdown?: NonNullable<Json>
          classes?: number
          created_at?: string
          expense_id?: string | null
          id?: string
          minutes?: number
          net_amount?: number
          paid_by?: string | null
          paid_on?: string | null
          payment_method?: string | null
          reference_no?: string | null
          run_id?: string
          status?: string
          students?: number
          tutor_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "payroll_lines_expense_id_fkey"
            columns: ["expense_id"]
            isOneToOne: false
            referencedRelation: "expenses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_paid_by_fkey"
            columns: ["paid_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payroll_lines_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "payroll_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_lines_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      payroll_runs: {
        Row: {
          approved_at: string | null
          approved_by: string | null
          created_at: string
          created_by: string | null
          id: string
          month: number
          notes: string | null
          status: string
          updated_at: string
          year: number
        }
        ComputedFields: never
        Insert: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          month: number
          notes?: string | null
          status?: string
          updated_at?: string
          year: number
        }
        Update: {
          approved_at?: string | null
          approved_by?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          month?: number
          notes?: string | null
          status?: string
          updated_at?: string
          year?: number
        }
        Relationships: [
          {
            foreignKeyName: "payroll_runs_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_approved_by_fkey"
            columns: ["approved_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payroll_runs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payroll_runs_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      points_ledger: {
        Row: {
          created_at: string
          created_by: string | null
          id: string
          note: string | null
          points: number
          reason: string
          ref_id: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: string
          note?: string | null
          points: number
          reason: string
          ref_id?: string
          student_id: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: string
          note?: string | null
          points?: number
          reason?: string
          ref_id?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "points_ledger_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "points_ledger_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "points_ledger_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      profiles: {
        Row: {
          address: string | null
          avatar_url: string | null
          created_at: string
          date_of_birth: string | null
          email: string
          father_name: string | null
          father_phone: string | null
          full_name: string | null
          id: string
          is_active: boolean
          is_payment_locked: boolean | null
          is_suspended: boolean | null
          mother_name: string | null
          mother_phone: string | null
          notification_prefs: NonNullable<Json>
          payment_lock_reason: string | null
          payment_locked_at: string | null
          phone: string | null
          role: Database["public"]["Enums"]["user_role"]
          show_online_status: boolean
          show_read_receipts: boolean
          suspended_at: string | null
          suspended_by: string | null
          suspension_ends_at: string | null
          suspension_reason: string | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string
          date_of_birth?: string | null
          email: string
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id: string
          is_active?: boolean
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          notification_prefs?: NonNullable<Json>
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"]
          show_online_status?: boolean
          show_read_receipts?: boolean
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string
        }
        Update: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string
          date_of_birth?: string | null
          email?: string
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id?: string
          is_active?: boolean
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          notification_prefs?: NonNullable<Json>
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"]
          show_online_status?: boolean
          show_read_receipts?: boolean
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      push_subscriptions: {
        Row: {
          auth: string
          created_at: string | null
          endpoint: string
          expires_at: string | null
          id: string
          p256dh: string
          updated_at: string | null
          user_id: string
        }
        ComputedFields: never
        Insert: {
          auth: string
          created_at?: string | null
          endpoint: string
          expires_at?: string | null
          id?: string
          p256dh: string
          updated_at?: string | null
          user_id: string
        }
        Update: {
          auth?: string
          created_at?: string | null
          endpoint?: string
          expires_at?: string | null
          id?: string
          p256dh?: string
          updated_at?: string | null
          user_id?: string
        }
        Relationships: []
      }
      question_paper_assignments: {
        Row: {
          assigned_at: string
          batch_id: string | null
          folder_id: string | null
          id: string
          student_id: string | null
        }
        ComputedFields: never
        Insert: {
          assigned_at?: string
          batch_id?: string | null
          folder_id?: string | null
          id?: string
          student_id?: string | null
        }
        Update: {
          assigned_at?: string
          batch_id?: string | null
          folder_id?: string | null
          id?: string
          student_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "question_paper_assignments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "question_paper_assignments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_folder_id_fkey"
            columns: ["folder_id"]
            isOneToOne: false
            referencedRelation: "question_paper_folders"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "question_paper_assignments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      question_paper_folders: {
        Row: {
          created_at: string
          description: string | null
          drive_folder_id: string
          id: string
          name: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          description?: string | null
          drive_folder_id: string
          id?: string
          name: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          description?: string | null
          drive_folder_id?: string
          id?: string
          name?: string
          updated_at?: string
        }
        Relationships: []
      }
      quiz_staff_remarks: {
        Row: {
          remark: string
          submission_id: string
          updated_at: string
          updated_by: string
        }
        ComputedFields: never
        Insert: {
          remark: string
          submission_id: string
          updated_at?: string
          updated_by: string
        }
        Update: {
          remark?: string
          submission_id?: string
          updated_at?: string
          updated_by?: string
        }
        Relationships: [
          {
            foreignKeyName: "quiz_staff_remarks_submission_id_fkey"
            columns: ["submission_id"]
            isOneToOne: true
            referencedRelation: "quiz_submissions"
            referencedColumns: ["id"]
          },
        ]
      }
      quiz_submissions: {
        Row: {
          answers: NonNullable<Json>
          id: string
          max_score: number | null
          quiz_id: string
          score: number | null
          started_at: string
          student_id: string
          submitted_at: string | null
          timed_out: boolean
        }
        ComputedFields: never
        Insert: {
          answers?: NonNullable<Json>
          id?: string
          max_score?: number | null
          quiz_id: string
          score?: number | null
          started_at?: string
          student_id: string
          submitted_at?: string | null
          timed_out?: boolean
        }
        Update: {
          answers?: NonNullable<Json>
          id?: string
          max_score?: number | null
          quiz_id?: string
          score?: number | null
          started_at?: string
          student_id?: string
          submitted_at?: string | null
          timed_out?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "quiz_submissions_quiz_id_fkey"
            columns: ["quiz_id"]
            isOneToOne: false
            referencedRelation: "quizzes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quiz_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quiz_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quiz_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quiz_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      quizzes: {
        Row: {
          batch_id: string
          closes_at: string | null
          created_at: string
          created_by: string
          description: string | null
          duration_minutes: number
          exam_id: string | null
          id: string
          is_mock: boolean
          is_published: boolean
          max_score: number
          negative_marking: number
          opens_at: string | null
          questions: NonNullable<Json>
          sections: Json | null
          shuffle: boolean
          student_ids: string[] | null
          title: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          closes_at?: string | null
          created_at?: string
          created_by: string
          description?: string | null
          duration_minutes?: number
          exam_id?: string | null
          id?: string
          is_mock?: boolean
          is_published?: boolean
          max_score?: number
          negative_marking?: number
          opens_at?: string | null
          questions?: NonNullable<Json>
          sections?: Json | null
          shuffle?: boolean
          student_ids?: string[] | null
          title: string
        }
        Update: {
          batch_id?: string
          closes_at?: string | null
          created_at?: string
          created_by?: string
          description?: string | null
          duration_minutes?: number
          exam_id?: string | null
          id?: string
          is_mock?: boolean
          is_published?: boolean
          max_score?: number
          negative_marking?: number
          opens_at?: string | null
          questions?: NonNullable<Json>
          sections?: Json | null
          shuffle?: boolean
          student_ids?: string[] | null
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "quizzes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "quizzes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quizzes_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quizzes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quizzes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quizzes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "quizzes_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "quizzes_exam_id_fkey"
            columns: ["exam_id"]
            isOneToOne: false
            referencedRelation: "exams"
            referencedColumns: ["id"]
          },
        ]
      }
      referral_codes: {
        Row: {
          code: string
          created_at: string
          owner_id: string
          uses: number
        }
        ComputedFields: never
        Insert: {
          code: string
          created_at?: string
          owner_id: string
          uses?: number
        }
        Update: {
          code?: string
          created_at?: string
          owner_id?: string
          uses?: number
        }
        Relationships: [
          {
            foreignKeyName: "referral_codes_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_codes_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_codes_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_codes_owner_id_fkey"
            columns: ["owner_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      referral_uses: {
        Row: {
          code: string
          created_at: string
          created_by: string | null
          id: string
          new_student_id: string
          points: number
          referrer_id: string
          rewarded_student_id: string | null
        }
        ComputedFields: never
        Insert: {
          code: string
          created_at?: string
          created_by?: string | null
          id?: string
          new_student_id: string
          points?: number
          referrer_id: string
          rewarded_student_id?: string | null
        }
        Update: {
          code?: string
          created_at?: string
          created_by?: string | null
          id?: string
          new_student_id?: string
          points?: number
          referrer_id?: string
          rewarded_student_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "referral_uses_code_fkey"
            columns: ["code"]
            isOneToOne: false
            referencedRelation: "referral_codes"
            referencedColumns: ["code"]
          },
          {
            foreignKeyName: "referral_uses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "referral_uses_new_student_id_fkey"
            columns: ["new_student_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_new_student_id_fkey"
            columns: ["new_student_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_new_student_id_fkey"
            columns: ["new_student_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_new_student_id_fkey"
            columns: ["new_student_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "referral_uses_referrer_id_fkey"
            columns: ["referrer_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_referrer_id_fkey"
            columns: ["referrer_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_referrer_id_fkey"
            columns: ["referrer_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_referrer_id_fkey"
            columns: ["referrer_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "referral_uses_rewarded_student_id_fkey"
            columns: ["rewarded_student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_rewarded_student_id_fkey"
            columns: ["rewarded_student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_rewarded_student_id_fkey"
            columns: ["rewarded_student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "referral_uses_rewarded_student_id_fkey"
            columns: ["rewarded_student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      report_card_remarks: {
        Row: {
          ai_drafted: boolean
          approved: boolean
          author_id: string | null
          created_at: string
          id: string
          month: number
          remark: string
          student_id: string
          updated_at: string
          year: number
        }
        ComputedFields: never
        Insert: {
          ai_drafted?: boolean
          approved?: boolean
          author_id?: string | null
          created_at?: string
          id?: string
          month: number
          remark: string
          student_id: string
          updated_at?: string
          year: number
        }
        Update: {
          ai_drafted?: boolean
          approved?: boolean
          author_id?: string | null
          created_at?: string
          id?: string
          month?: number
          remark?: string
          student_id?: string
          updated_at?: string
          year?: number
        }
        Relationships: [
          {
            foreignKeyName: "report_card_remarks_author_id_fkey"
            columns: ["author_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_author_id_fkey"
            columns: ["author_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_author_id_fkey"
            columns: ["author_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_author_id_fkey"
            columns: ["author_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "report_card_remarks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_remarks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      report_card_sends: {
        Row: {
          channel: string
          error: string | null
          id: string
          month: number
          recipient: string | null
          sent_at: string
          sent_by: string | null
          status: string
          student_id: string
          year: number
        }
        ComputedFields: never
        Insert: {
          channel: string
          error?: string | null
          id?: string
          month: number
          recipient?: string | null
          sent_at?: string
          sent_by?: string | null
          status?: string
          student_id: string
          year: number
        }
        Update: {
          channel?: string
          error?: string | null
          id?: string
          month?: number
          recipient?: string | null
          sent_at?: string
          sent_by?: string | null
          status?: string
          student_id?: string
          year?: number
        }
        Relationships: [
          {
            foreignKeyName: "report_card_sends_sent_by_fkey"
            columns: ["sent_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_sent_by_fkey"
            columns: ["sent_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_sent_by_fkey"
            columns: ["sent_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_sent_by_fkey"
            columns: ["sent_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "report_card_sends_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "report_card_sends_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      review_requests: {
        Row: {
          channel: string
          created_at: string
          created_by: string | null
          id: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          channel: string
          created_at?: string
          created_by?: string | null
          id?: string
          student_id: string
        }
        Update: {
          channel?: string
          created_at?: string
          created_by?: string | null
          id?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "review_requests_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "review_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "review_requests_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      revision_quiz_runs: {
        Row: {
          batch_id: string
          created_at: string
          id: string
          quiz_id: string | null
          student_id: string
          week_start: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          created_at?: string
          id?: string
          quiz_id?: string | null
          student_id: string
          week_start: string
        }
        Update: {
          batch_id?: string
          created_at?: string
          id?: string
          quiz_id?: string | null
          student_id?: string
          week_start?: string
        }
        Relationships: [
          {
            foreignKeyName: "revision_quiz_runs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_quiz_id_fkey"
            columns: ["quiz_id"]
            isOneToOne: false
            referencedRelation: "quizzes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_runs_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      revision_quiz_schedules: {
        Row: {
          batch_id: string
          duration_minutes: number
          enabled: boolean
          question_count: number
          time_ist: string
          updated_at: string
          updated_by: string | null
          weekday: number
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          duration_minutes?: number
          enabled?: boolean
          question_count?: number
          time_ist?: string
          updated_at?: string
          updated_by?: string | null
          weekday?: number
        }
        Update: {
          batch_id?: string
          duration_minutes?: number
          enabled?: boolean
          question_count?: number
          time_ist?: string
          updated_at?: string
          updated_by?: string | null
          weekday?: number
        }
        Relationships: [
          {
            foreignKeyName: "revision_quiz_schedules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: true
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "revision_quiz_schedules_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      reward_items: {
        Row: {
          cost_points: number
          created_at: string
          description: string | null
          id: string
          image_url: string | null
          is_active: boolean
          name: string
          stock: number | null
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          cost_points: number
          created_at?: string
          description?: string | null
          id?: string
          image_url?: string | null
          is_active?: boolean
          name: string
          stock?: number | null
          updated_at?: string
        }
        Update: {
          cost_points?: number
          created_at?: string
          description?: string | null
          id?: string
          image_url?: string | null
          is_active?: boolean
          name?: string
          stock?: number | null
          updated_at?: string
        }
        Relationships: []
      }
      reward_redemptions: {
        Row: {
          cost_points: number
          created_at: string
          decided_at: string | null
          decided_by: string | null
          fulfilled_at: string | null
          id: string
          item_id: string | null
          item_name: string
          note: string | null
          status: string
          student_id: string
        }
        ComputedFields: never
        Insert: {
          cost_points: number
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          fulfilled_at?: string | null
          id?: string
          item_id?: string | null
          item_name: string
          note?: string | null
          status?: string
          student_id: string
        }
        Update: {
          cost_points?: number
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          fulfilled_at?: string | null
          id?: string
          item_id?: string | null
          item_name?: string
          note?: string | null
          status?: string
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "reward_redemptions_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_decided_by_fkey"
            columns: ["decided_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "reward_redemptions_item_id_fkey"
            columns: ["item_id"]
            isOneToOne: false
            referencedRelation: "reward_items"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reward_redemptions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      rooms: {
        Row: {
          capacity: number | null
          created_at: string
          id: string
          is_active: boolean
          name: string
        }
        ComputedFields: never
        Insert: {
          capacity?: number | null
          created_at?: string
          id?: string
          is_active?: boolean
          name: string
        }
        Update: {
          capacity?: number | null
          created_at?: string
          id?: string
          is_active?: boolean
          name?: string
        }
        Relationships: []
      }
      scheduled_messages: {
        Row: {
          audience: NonNullable<Json>
          audience_label: string | null
          body: string
          category: string
          channels: string[]
          created_at: string
          created_by: string | null
          error: string | null
          id: string
          last_run_at: string | null
          locked_at: string | null
          repeat: string
          run_count: number
          send_at: string
          send_to: string
          sender_name: string | null
          sender_role: string | null
          source: string
          stats: NonNullable<Json>
          status: string
          template_id: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          audience?: NonNullable<Json>
          audience_label?: string | null
          body: string
          category?: string
          channels?: string[]
          created_at?: string
          created_by?: string | null
          error?: string | null
          id?: string
          last_run_at?: string | null
          locked_at?: string | null
          repeat?: string
          run_count?: number
          send_at?: string
          send_to?: string
          sender_name?: string | null
          sender_role?: string | null
          source?: string
          stats?: NonNullable<Json>
          status?: string
          template_id?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          audience?: NonNullable<Json>
          audience_label?: string | null
          body?: string
          category?: string
          channels?: string[]
          created_at?: string
          created_by?: string | null
          error?: string | null
          id?: string
          last_run_at?: string | null
          locked_at?: string | null
          repeat?: string
          run_count?: number
          send_at?: string
          send_to?: string
          sender_name?: string | null
          sender_role?: string | null
          source?: string
          stats?: NonNullable<Json>
          status?: string
          template_id?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "scheduled_messages_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "scheduled_messages_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "scheduled_messages_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "scheduled_messages_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "scheduled_messages_template_id_fkey"
            columns: ["template_id"]
            isOneToOne: false
            referencedRelation: "message_templates"
            referencedColumns: ["id"]
          },
        ]
      }
      statement_lines: {
        Row: {
          allocated: number
          amount: number
          bank_ref: string | null
          created_at: string
          fee_ref: string | null
          id: string
          import_id: string | null
          line_hash: string
          narration: string
          note: string | null
          payment_ids: string[]
          resolved_at: string | null
          resolved_by: string | null
          status: string
          txn_date: string
          utr: string | null
        }
        ComputedFields: never
        Insert: {
          allocated?: number
          amount: number
          bank_ref?: string | null
          created_at?: string
          fee_ref?: string | null
          id?: string
          import_id?: string | null
          line_hash: string
          narration: string
          note?: string | null
          payment_ids?: string[]
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          txn_date: string
          utr?: string | null
        }
        Update: {
          allocated?: number
          amount?: number
          bank_ref?: string | null
          created_at?: string
          fee_ref?: string | null
          id?: string
          import_id?: string | null
          line_hash?: string
          narration?: string
          note?: string | null
          payment_ids?: string[]
          resolved_at?: string | null
          resolved_by?: string | null
          status?: string
          txn_date?: string
          utr?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "statement_lines_import_id_fkey"
            columns: ["import_id"]
            isOneToOne: false
            referencedRelation: "bank_statement_imports"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "statement_lines_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "statement_lines_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "statement_lines_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "statement_lines_resolved_by_fkey"
            columns: ["resolved_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      student_achievements: {
        Row: {
          created_at: string
          id: string
          key: string
          student_id: string
          title: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          id?: string
          key: string
          student_id: string
          title: string
        }
        Update: {
          created_at?: string
          id?: string
          key?: string
          student_id?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "student_achievements_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_achievements_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_achievements_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_achievements_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      student_activity_days: {
        Row: {
          day: string
          frozen: boolean
          student_id: string
        }
        ComputedFields: never
        Insert: {
          day: string
          frozen?: boolean
          student_id: string
        }
        Update: {
          day?: string
          frozen?: boolean
          student_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "student_activity_days_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_activity_days_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_activity_days_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_activity_days_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      student_fee_overrides: {
        Row: {
          created_at: string
          created_by: string | null
          custom_fee: number | null
          discount_type: string
          discount_value: number
          id: string
          label: string | null
          reason: string | null
          student_id: string
          updated_at: string
          valid_from: string
          valid_to: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          custom_fee?: number | null
          discount_type?: string
          discount_value?: number
          id?: string
          label?: string | null
          reason?: string | null
          student_id: string
          updated_at?: string
          valid_from: string
          valid_to?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          custom_fee?: number | null
          discount_type?: string
          discount_value?: number
          id?: string
          label?: string | null
          reason?: string | null
          student_id?: string
          updated_at?: string
          valid_from?: string
          valid_to?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "student_fee_overrides_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "student_fee_overrides_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_fee_overrides_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      student_streaks: {
        Row: {
          current_streak: number
          freeze_tokens: number
          freeze_week: string | null
          last_active_date: string | null
          longest_streak: number
          student_id: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          current_streak?: number
          freeze_tokens?: number
          freeze_week?: string | null
          last_active_date?: string | null
          longest_streak?: number
          student_id: string
          updated_at?: string
        }
        Update: {
          current_streak?: number
          freeze_tokens?: number
          freeze_week?: string | null
          last_active_date?: string | null
          longest_streak?: number
          student_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "student_streaks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_streaks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_streaks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "student_streaks_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      syllabus_chapters: {
        Row: {
          batch_id: string
          chapter_no: number | null
          covered_at: string | null
          covered_by: string | null
          created_at: string
          created_by: string | null
          id: string
          notes: string | null
          planned_end: string | null
          planned_start: string | null
          sort: number
          subject: string | null
          title: string
          updated_at: string
        }
        ComputedFields: never
        Insert: {
          batch_id: string
          chapter_no?: number | null
          covered_at?: string | null
          covered_by?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          notes?: string | null
          planned_end?: string | null
          planned_start?: string | null
          sort?: number
          subject?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          batch_id?: string
          chapter_no?: number | null
          covered_at?: string | null
          covered_by?: string | null
          created_at?: string
          created_by?: string | null
          id?: string
          notes?: string | null
          planned_end?: string | null
          planned_start?: string | null
          sort?: number
          subject?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "syllabus_chapters_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "syllabus_chapters_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_covered_by_fkey"
            columns: ["covered_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_covered_by_fkey"
            columns: ["covered_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_covered_by_fkey"
            columns: ["covered_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_covered_by_fkey"
            columns: ["covered_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "syllabus_chapters_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "syllabus_chapters_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      test_papers: {
        Row: {
          batch_id: string | null
          created_at: string
          description: string | null
          file_name: string | null
          file_url: string | null
          id: string
          is_locked: boolean | null
          locked_at: string | null
          locked_by: string | null
          student_id: string | null
          test_date: string | null
          test_type: string
          title: string
          total_marks: number | null
          uploaded_by: string | null
          version: number | null
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          created_at?: string
          description?: string | null
          file_name?: string | null
          file_url?: string | null
          id?: string
          is_locked?: boolean | null
          locked_at?: string | null
          locked_by?: string | null
          student_id?: string | null
          test_date?: string | null
          test_type?: string
          title: string
          total_marks?: number | null
          uploaded_by?: string | null
          version?: number | null
        }
        Update: {
          batch_id?: string | null
          created_at?: string
          description?: string | null
          file_name?: string | null
          file_url?: string | null
          id?: string
          is_locked?: boolean | null
          locked_at?: string | null
          locked_by?: string | null
          student_id?: string | null
          test_date?: string | null
          test_type?: string
          title?: string
          total_marks?: number | null
          uploaded_by?: string | null
          version?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "test_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "test_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_locked_by_fkey"
            columns: ["locked_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_locked_by_fkey"
            columns: ["locked_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_locked_by_fkey"
            columns: ["locked_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_locked_by_fkey"
            columns: ["locked_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "test_papers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "test_papers_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_papers_uploaded_by_fkey"
            columns: ["uploaded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      test_submissions: {
        Row: {
          corrected_file_name: string | null
          corrected_file_url: string | null
          feedback: string | null
          file_name: string | null
          file_url: string
          grade: string | null
          graded_at: string | null
          graded_by: string | null
          id: string
          is_locked: boolean | null
          student_id: string
          submitted_at: string
          test_paper_id: string
        }
        ComputedFields: never
        Insert: {
          corrected_file_name?: string | null
          corrected_file_url?: string | null
          feedback?: string | null
          file_name?: string | null
          file_url: string
          grade?: string | null
          graded_at?: string | null
          graded_by?: string | null
          id?: string
          is_locked?: boolean | null
          student_id: string
          submitted_at?: string
          test_paper_id: string
        }
        Update: {
          corrected_file_name?: string | null
          corrected_file_url?: string | null
          feedback?: string | null
          file_name?: string | null
          file_url?: string
          grade?: string | null
          graded_at?: string | null
          graded_by?: string | null
          id?: string
          is_locked?: boolean | null
          student_id?: string
          submitted_at?: string
          test_paper_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "test_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_graded_by_fkey"
            columns: ["graded_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "test_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "test_submissions_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "test_submissions_test_paper_id_fkey"
            columns: ["test_paper_id"]
            isOneToOne: false
            referencedRelation: "test_papers"
            referencedColumns: ["id"]
          },
        ]
      }
      tuition_timings: {
        Row: {
          batch_id: string | null
          created_at: string
          created_by: string | null
          date: string
          evening_active: boolean
          evening_end_time: string | null
          evening_notes: string | null
          evening_start_time: string | null
          evening_subject: string | null
          holiday_reason: string | null
          id: string
          is_holiday: boolean
          morning_active: boolean
          morning_end_time: string | null
          morning_notes: string | null
          morning_start_time: string | null
          morning_subject: string | null
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          date: string
          evening_active?: boolean
          evening_end_time?: string | null
          evening_notes?: string | null
          evening_start_time?: string | null
          evening_subject?: string | null
          holiday_reason?: string | null
          id?: string
          is_holiday?: boolean
          morning_active?: boolean
          morning_end_time?: string | null
          morning_notes?: string | null
          morning_start_time?: string | null
          morning_subject?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          date?: string
          evening_active?: boolean
          evening_end_time?: string | null
          evening_notes?: string | null
          evening_start_time?: string | null
          evening_subject?: string | null
          holiday_reason?: string | null
          id?: string
          is_holiday?: boolean
          morning_active?: boolean
          morning_end_time?: string | null
          morning_notes?: string | null
          morning_start_time?: string | null
          morning_subject?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "tuition_timings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "tuition_timings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "tuition_timings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tuition_timings_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      tutor_pay_rules: {
        Row: {
          batch_id: string | null
          created_at: string
          created_by: string | null
          effective_from: string
          id: string
          notes: string | null
          rate: number
          tutor_id: string
          type: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          effective_from?: string
          id?: string
          notes?: string | null
          rate: number
          tutor_id: string
          type: string
        }
        Update: {
          batch_id?: string | null
          created_at?: string
          created_by?: string | null
          effective_from?: string
          id?: string
          notes?: string | null
          rate?: number
          tutor_id?: string
          type?: string
        }
        Relationships: [
          {
            foreignKeyName: "tutor_pay_rules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "tutor_pay_rules_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      user_activity: {
        Row: {
          last_seen_at: string
          user_id: string
        }
        ComputedFields: never
        Insert: {
          last_seen_at?: string
          user_id: string
        }
        Update: {
          last_seen_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "user_activity_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_activity_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_activity_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "user_activity_user_id_fkey"
            columns: ["user_id"]
            isOneToOne: true
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      weekly_challenges: {
        Row: {
          batch_id: string | null
          bonus_points: number
          created_at: string
          created_by: string | null
          description: string | null
          id: string
          is_active: boolean
          kind: string
          target: number
          title: string
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          bonus_points: number
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          kind: string
          target?: number
          title: string
        }
        Update: {
          batch_id?: string | null
          bonus_points?: number
          created_at?: string
          created_by?: string | null
          description?: string | null
          id?: string
          is_active?: boolean
          kind?: string
          target?: number
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "weekly_challenges_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "weekly_challenges_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "weekly_challenges_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "weekly_challenges_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "weekly_challenges_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "weekly_challenges_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "weekly_challenges_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      work_done_entries: {
        Row: {
          batch_id: string | null
          chapter_id: string | null
          created_at: string
          created_by: string | null
          end_time: string | null
          entry_date: string
          id: string
          notes: string | null
          pages_completed: string | null
          portions_completed: string | null
          scope_type: string
          show_notes: boolean
          show_pages: boolean
          show_portions: boolean
          show_subject: boolean
          show_timing: boolean
          show_to_student: boolean
          show_topic: boolean
          show_tutor: boolean
          start_time: string | null
          student_id: string | null
          subject: string
          topic: string | null
          tutor_id: string | null
          tutor_name_snapshot: string | null
          updated_at: string
          updated_by: string | null
        }
        ComputedFields: never
        Insert: {
          batch_id?: string | null
          chapter_id?: string | null
          created_at?: string
          created_by?: string | null
          end_time?: string | null
          entry_date: string
          id?: string
          notes?: string | null
          pages_completed?: string | null
          portions_completed?: string | null
          scope_type: string
          show_notes?: boolean
          show_pages?: boolean
          show_portions?: boolean
          show_subject?: boolean
          show_timing?: boolean
          show_to_student?: boolean
          show_topic?: boolean
          show_tutor?: boolean
          start_time?: string | null
          student_id?: string | null
          subject: string
          topic?: string | null
          tutor_id?: string | null
          tutor_name_snapshot?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Update: {
          batch_id?: string | null
          chapter_id?: string | null
          created_at?: string
          created_by?: string | null
          end_time?: string | null
          entry_date?: string
          id?: string
          notes?: string | null
          pages_completed?: string | null
          portions_completed?: string | null
          scope_type?: string
          show_notes?: boolean
          show_pages?: boolean
          show_portions?: boolean
          show_subject?: boolean
          show_timing?: boolean
          show_to_student?: boolean
          show_topic?: boolean
          show_tutor?: boolean
          start_time?: string | null
          student_id?: string | null
          subject?: string
          topic?: string | null
          tutor_id?: string | null
          tutor_name_snapshot?: string | null
          updated_at?: string
          updated_by?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "work_done_entries_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batch_attendance_summary"
            referencedColumns: ["batch_id"]
          },
          {
            foreignKeyName: "work_done_entries_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_batch_id_fkey"
            columns: ["batch_id"]
            isOneToOne: false
            referencedRelation: "batches_with_counts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_chapter_id_fkey"
            columns: ["chapter_id"]
            isOneToOne: false
            referencedRelation: "syllabus_chapters"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_created_by_fkey"
            columns: ["created_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "work_done_entries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "work_done_entries_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_tutor_id_fkey"
            columns: ["tutor_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "work_done_entries_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "work_done_entries_updated_by_fkey"
            columns: ["updated_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
    }
    Views: {
      active_students: {
        Row: {
          address: string | null
          avatar_url: string | null
          created_at: string | null
          date_of_birth: string | null
          email: string | null
          father_name: string | null
          father_phone: string | null
          full_name: string | null
          id: string | null
          is_active: boolean | null
          is_payment_locked: boolean | null
          is_suspended: boolean | null
          mother_name: string | null
          mother_phone: string | null
          payment_lock_reason: string | null
          payment_locked_at: string | null
          phone: string | null
          role: Database["public"]["Enums"]["user_role"] | null
          suspended_at: string | null
          suspended_by: string | null
          suspension_ends_at: string | null
          suspension_reason: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          email?: string | null
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id?: string | null
          is_active?: boolean | null
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"] | null
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string | null
        }
        Update: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          email?: string | null
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id?: string | null
          is_active?: boolean | null
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"] | null
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      active_tutors: {
        Row: {
          address: string | null
          avatar_url: string | null
          created_at: string | null
          date_of_birth: string | null
          email: string | null
          father_name: string | null
          father_phone: string | null
          full_name: string | null
          id: string | null
          is_active: boolean | null
          is_payment_locked: boolean | null
          is_suspended: boolean | null
          mother_name: string | null
          mother_phone: string | null
          payment_lock_reason: string | null
          payment_locked_at: string | null
          phone: string | null
          role: Database["public"]["Enums"]["user_role"] | null
          suspended_at: string | null
          suspended_by: string | null
          suspension_ends_at: string | null
          suspension_reason: string | null
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          email?: string | null
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id?: string | null
          is_active?: boolean | null
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"] | null
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string | null
        }
        Update: {
          address?: string | null
          avatar_url?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          email?: string | null
          father_name?: string | null
          father_phone?: string | null
          full_name?: string | null
          id?: string | null
          is_active?: boolean | null
          is_payment_locked?: boolean | null
          is_suspended?: boolean | null
          mother_name?: string | null
          mother_phone?: string | null
          payment_lock_reason?: string | null
          payment_locked_at?: string | null
          phone?: string | null
          role?: Database["public"]["Enums"]["user_role"] | null
          suspended_at?: string | null
          suspended_by?: string | null
          suspension_ends_at?: string | null
          suspension_reason?: string | null
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "profiles_suspended_by_fkey"
            columns: ["suspended_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      batch_attendance_summary: {
        Row: {
          absent_count: number | null
          attendance_rate: number | null
          batch_id: string | null
          batch_name: string | null
          date: string | null
          late_count: number | null
          present_count: number | null
          total_students: number | null
        }
        ComputedFields: never
        Relationships: []
      }
      batches_with_counts: {
        Row: {
          capacity: number | null
          created_at: string | null
          description: string | null
          id: string | null
          is_active: boolean | null
          name: string | null
          schedule: Json | null
          student_count: number | null
          subject: string | null
          tutor_count: number | null
          updated_at: string | null
        }
        ComputedFields: never
        Relationships: []
      }
      overdue_payments: {
        Row: {
          amount: number | null
          created_at: string | null
          currency: string | null
          days_overdue: number | null
          description: string | null
          due_date: string | null
          grace_period_days: number | null
          id: string | null
          is_overdue: boolean | null
          month: number | null
          overdue_at: string | null
          paid_at: string | null
          payment_method: string | null
          reminder_sent_at: string | null
          status: Database["public"]["Enums"]["payment_status"] | null
          stripe_payment_id: string | null
          stripe_session_id: string | null
          student_email: string | null
          student_id: string | null
          student_name: string | null
          student_phone: string | null
          transaction_id: string | null
          updated_at: string | null
          waived_at: string | null
          waived_by: string | null
          waived_reason: string | null
          year: number | null
        }
        ComputedFields: never
        Relationships: [
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_student_id_fkey"
            columns: ["student_id"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "active_students"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "active_tutors"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "profiles"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payments_waived_by_fkey"
            columns: ["waived_by"]
            isOneToOne: false
            referencedRelation: "student_payment_summary"
            referencedColumns: ["student_id"]
          },
        ]
      }
      student_payment_summary: {
        Row: {
          completed_count: number | null
          email: string | null
          full_name: string | null
          last_payment_date: string | null
          paid_amount: number | null
          pending_amount: number | null
          pending_count: number | null
          student_id: string | null
        }
        ComputedFields: never
        Relationships: []
      }
    }
    Functions: {
      admin_adjust_points: {
        Args: { p_note: string; p_points: number; p_student: string }
        Returns: number
      }
      admin_growth: {
        Args: { p_from?: string; p_months?: number; p_to?: string }
        Returns: Json
      }
      admin_growth_list: {
        Args: { p_from?: string; p_key?: string; p_kind: string; p_to?: string }
        Returns: {
          detail: string
          id: string
          name: string
          value: number
        }[]
      }
      admin_overview: { Args: Record<PropertyKey, never>; Returns: Json }
      api_rate_limit_hit: {
        Args: { p_key: string; p_window_seconds: number }
        Returns: number
      }
      apply_referral: {
        Args: { code: string; new_student_id: string }
        Returns: Json
      }
      approval_required: {
        Args: { p_amount?: number; p_type: string }
        Returns: boolean
      }
      audit_search: {
        Args: {
          p_actor?: string
          p_before?: number
          p_from?: string
          p_limit?: number
          p_q?: string
          p_table?: string
          p_to?: string
        }
        Returns: {
          action: string
          actor: string | null
          created_at: string
          diff: NonNullable<Json>
          id: number
          row_id: string | null
          table_name: string
        }[]
        SetofOptions: {
          from: "*"
          to: "audit_log"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      audit_trim: { Args: { v: Json }; Returns: Json }
      award_points: {
        Args: {
          p_by?: string
          p_note?: string
          p_points: number
          p_reason: string
          p_ref: string
          p_student: string
        }
        Returns: boolean
      }
      batch_leaderboard: {
        Args: {
          p_batch: string
          p_from?: string
          p_kind: string
          p_to?: string
        }
        Returns: {
          attempts: number
          avg_percent: number
          best_percent: number
          display_name: string
          is_me: boolean
          prev_attempts: number
          prev_avg: number
          rank: number
          student_id: string
        }[]
      }
      can_access_student_files: {
        Args: { p_student: string }
        Returns: boolean
      }
      can_manage_student: { Args: { p_student: string }; Returns: boolean }
      chat_forward_tutors: {
        Args: Record<PropertyKey, never>
        Returns: {
          full_name: string
          id: string
        }[]
      }
      check_referral_code: { Args: { p_code: string }; Returns: boolean }
      claim_assignment_push: {
        Args: Record<PropertyKey, never>
        Returns: {
          attempts: number
          available_at: string
          created_at: string
          delivered_at: string | null
          id: string
          kind: string
          last_error: string | null
          link: string
          message: string
          title: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "assignment_push_queue"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      class_qr_verify: {
        Args: { p_qr_id: string; p_secret: string }
        Returns: Json
      }
      copy_work_done_month: {
        Args: {
          p_batch_id: string
          p_from_month: string
          p_scope_type: string
          p_student_id: string
          p_to_month: string
        }
        Returns: number
      }
      copy_work_done_week_to_month: {
        Args: {
          p_batch_id: string
          p_scope_type: string
          p_source_week_start: string
          p_student_id: string
          p_target_month: string
        }
        Returns: number
      }
      cron_prune_sent_items: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      cron_try_lock: {
        Args: { p_job: string; p_period: string; p_ttl_seconds: number }
        Returns: boolean
      }
      cron_unlock: {
        Args: { p_job: string; p_period: string; p_summary: Json }
        Returns: undefined
      }
      decide_redemption: {
        Args: { p_action: string; p_id: string; p_note?: string }
        Returns: string
      }
      doubt_ai_claim: {
        Args: {
          p_doubt_id: string
          p_per_day: number
          p_per_doubt: number
          p_since: string
        }
        Returns: Json
      }
      edit_chat_message: {
        Args: { p_id: string; p_text: string }
        Returns: {
          attachment_name: string | null
          attachment_url: string | null
          batch_id: string | null
          created_at: string
          deleted_at: string | null
          delivered_at: string | null
          edited_at: string | null
          expires_at: string | null
          flagged_reason: string | null
          forwarded: boolean
          id: string
          is_flagged: boolean | null
          is_muted: boolean | null
          is_read: boolean | null
          muted_at: string | null
          muted_by: string | null
          receiver_id: string | null
          reply_to_id: string | null
          sender_id: string
          text: string | null
        }
        SetofOptions: {
          from: "*"
          to: "messages"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      engagement_can_view: { Args: { p_student: string }; Returns: boolean }
      engagement_is_admin: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      evaluate_challenges: {
        Args: { p_student: string }
        Returns: {
          awarded: boolean
          bonus_points: number
          completed: boolean
          description: string
          id: string
          kind: string
          progress: number
          target: number
          title: string
          week_start: string
        }[]
      }
      get_auth_role: {
        Args: Record<PropertyKey, never>
        Returns: Database["public"]["Enums"]["user_role"]
      }
      get_overdue_amount: { Args: { user_id: string }; Returns: number }
      get_shared_work_done: {
        Args: {
          p_month_end: string
          p_month_start: string
          p_student_id?: string
        }
        Returns: {
          batch_id: string
          batch_name: string
          end_time: string
          entry_date: string
          id: string
          notes: string
          pages_completed: string
          portions_completed: string
          scope_type: string
          start_time: string
          student_id: string
          subject: string
          topic: string
          tutor_name: string
          updated_at: string
        }[]
      }
      happy_families: {
        Args: { p_days?: number; p_min_pct?: number }
        Returns: {
          attendance_pct: number
          classes: number
          full_name: string
          last_asked_at: string
          last_paid_at: string
          phone: string
          student_id: string
        }[]
      }
      has_message_with: { Args: { p_peer: string }; Returns: boolean }
      has_payment_dues: { Args: { user_id: string }; Returns: boolean }
      is_chat_allowed: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_full_admin: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_parent_of: { Args: { p_student: string }; Returns: boolean }
      is_parent_of_batch: { Args: { p_batch: string }; Returns: boolean }
      is_student_or_parent_of: { Args: { p_student: string }; Returns: boolean }
      is_tutor_of_batch: { Args: { p_batch: string }; Returns: boolean }
      is_tutor_of_student: { Args: { p_student_id: string }; Returns: boolean }
      learning_batch_mastery: { Args: { p_batch_id: string }; Returns: Json }
      learning_int: { Args: { p: string }; Returns: number }
      learning_mastery_rows: {
        Args: { p_batch_ids: string[]; p_student_ids: string[] }
        Returns: {
          chapter_id: string
          earned: number
          possible: number
          student_id: string
        }[]
      }
      learning_num: { Args: { p: string }; Returns: number }
      learning_practice_pool: {
        Args: { p_chapter_ids: string[]; p_limit?: number }
        Returns: Json
      }
      learning_student_insights: {
        Args: { p_student_id: string }
        Returns: Json
      }
      learning_tag_quiz: {
        Args: { p_quiz_id: string; p_tags: Json }
        Returns: undefined
      }
      learning_uuid: { Args: { p: string }; Returns: string }
      mock_build_order: {
        Args: { p_n: number; p_sections: Json; p_shuffle: boolean }
        Returns: number[]
      }
      mock_delete_test: { Args: { p_id: string }; Returns: undefined }
      mock_finalize: {
        Args: { p_answers: Json; p_attempt_id: string; p_auto: boolean }
        Returns: undefined
      }
      mock_open: { Args: { p_quiz_id: string }; Returns: Json }
      mock_result: {
        Args: { p_quiz_id: string; p_student_id?: string }
        Returns: Json
      }
      mock_save: { Args: { p_answers: Json; p_quiz_id: string }; Returns: Json }
      mock_save_test: {
        Args: {
          p_batch_id: string
          p_closes_at: string
          p_description: string
          p_duration: number
          p_id: string
          p_negative: number
          p_opens_at: string
          p_questions: Json
          p_sections: Json
          p_shuffle: boolean
          p_student_ids?: string[]
          p_title: string
        }
        Returns: string
      }
      mock_student_list: {
        Args: Record<PropertyKey, never>
        Returns: {
          batch_id: string
          batch_name: string
          closes_at: string
          created_at: string
          deadline_at: string
          description: string
          duration_minutes: number
          id: string
          max_score: number
          negative_marking: number
          opens_at: string
          question_count: number
          score: number
          sections: Json
          server_now: string
          started_at: string
          submitted_at: string
          title: string
        }[]
      }
      mock_submit: {
        Args: { p_answers: Json; p_auto?: boolean; p_quiz_id: string }
        Returns: Json
      }
      mock_tutor_get: { Args: { p_id: string }; Returns: Json }
      mock_tutor_list: {
        Args: Record<PropertyKey, never>
        Returns: {
          assigned: number
          avg_score: number
          batch_id: string
          batch_name: string
          closes_at: string
          created_at: string
          created_by: string
          description: string
          duration_minutes: number
          id: string
          max_score: number
          negative_marking: number
          opens_at: string
          question_count: number
          sections: Json
          shuffle: boolean
          started: number
          student_ids: string[]
          submitted: number
          title: string
          top_score: number
        }[]
      }
      mock_tutor_results: {
        Args: { p_quiz_id: string }
        Returns: {
          auto_submitted: boolean
          correct: number
          deadline_at: string
          max_score: number
          score: number
          started_at: string
          student_id: string
          student_name: string
          submitted_at: string
          unattempted: number
          wrong: number
        }[]
      }
      my_challenges: {
        Args: { p_student?: string }
        Returns: {
          awarded: boolean
          bonus_points: number
          completed: boolean
          description: string
          id: string
          kind: string
          progress: number
          target: number
          title: string
          week_start: string
        }[]
      }
      my_referral_code: { Args: Record<PropertyKey, never>; Returns: Json }
      payment_totals: {
        Args: { p_from?: string; p_to?: string }
        Returns: {
          amount: number
          count: number
          status: string
        }[]
      }
      payroll_class_days: {
        Args: { p_from: string; p_to: string }
        Returns: {
          batch_id: string
          date: string
          present: number
          tutor_id: string
        }[]
      }
      payroll_mark_paid: {
        Args: {
          p_line_id: string
          p_method: string
          p_paid_on: string
          p_reference?: string
        }
        Returns: Json
      }
      points_balance: { Args: { p_student: string }; Returns: number }
      points_leaderboard: {
        Args: { p_batch?: string; p_days?: number; p_limit?: number }
        Returns: {
          balance: number
          current_streak: number
          full_name: string
          points: number
          rank: number
          student_id: string
        }[]
      }
      public_toppers: {
        Args: { p_days?: number }
        Returns: {
          avg_percent: number
          batch_name: string
          best_percent: number
          display_name: string
          photo_url: string
          rank: number
          tests: number
        }[]
      }
      quiz_finalize_attempt: {
        Args: { p_answers: Json; p_sub_id: string; p_timed_out: boolean }
        Returns: undefined
      }
      quiz_points_for: { Args: { p_percent: number }; Returns: number }
      record_daily_activity: { Args: Record<PropertyKey, never>; Returns: Json }
      redeem_reward: { Args: { p_item: string }; Returns: Json }
      report_app_error: {
        Args: {
          p_app_version?: string
          p_context?: Json
          p_device?: string
          p_fingerprint: string
          p_kind: string
          p_message: string
          p_platform?: string
          p_route?: string
          p_stack?: string
        }
        Returns: undefined
      }
      rewards_overview: { Args: { p_student?: string }; Returns: Json }
      send_encouragement: {
        Args: { p_message: string; p_student: string }
        Returns: undefined
      }
      staff_forward_chat_text: {
        Args: { p_message_id: string; p_tutor_id: string }
        Returns: boolean
      }
      staff_quiz_remark: {
        Args: { p_quiz_id: string; p_remark?: string; p_student_id: string }
        Returns: string
      }
      staff_quiz_review: {
        Args: { p_quiz_id: string; p_student_id: string }
        Returns: Json
      }
      staff_remove_chat_message: {
        Args: { p_message_id: string }
        Returns: boolean
      }
      storage_path_student: { Args: { p_name: string }; Returns: string }
      streak_display: {
        Args: {
          p_current: number
          p_last: string
          p_today: string
          p_tokens: number
        }
        Returns: number
      }
      student_quiz_open: { Args: { p_quiz_id: string }; Returns: Json }
      student_quiz_save: {
        Args: { p_answers: Json; p_quiz_id: string }
        Returns: undefined
      }
      student_quiz_submit: {
        Args: { p_answers: Json; p_quiz_id: string }
        Returns: Json
      }
      student_quizzes: {
        Args: Record<PropertyKey, never>
        Returns: {
          batch_id: string
          batch_name: string
          created_at: string
          description: string
          duration_minutes: number
          id: string
          max_score: number
          question_count: number
          score: number
          started_at: string
          submitted_at: string
          timed_out: boolean
          title: string
        }[]
      }
      submit_fee_payment: {
        Args: {
          p_bundle_ref: string
          p_items: Json
          p_notes: string
          p_paid_at: string
          p_proof_url: string
          p_student_id: string
          p_transaction_id: string
        }
        Returns: string[]
      }
      submit_student_payment: {
        Args: {
          p_amount: number
          p_month: number
          p_notes: string
          p_paid_at: string
          p_proof_url: string
          p_student_id: string
          p_transaction_id: string
          p_year: number
        }
        Returns: string
      }
      syllabus_reorder: {
        Args: { p_batch_id: string; p_ids: string[] }
        Returns: undefined
      }
      teaches_my_batch: { Args: { p_tutor: string }; Returns: boolean }
      touch_activity: { Args: Record<PropertyKey, never>; Returns: undefined }
      tutor_quiz_overview: {
        Args: { p_quiz_ids: string[] }
        Returns: {
          quiz_id: string
          score: number
          started_at: string
          student_id: string
          student_name: string
          submitted_at: string
          timed_out: boolean
        }[]
      }
      update_daily_analytics: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      verify_certificate: { Args: { p_number: string }; Returns: Json }
      web_finish_statement_credit: {
        Args: { p_line_id: string }
        Returns: undefined
      }
      web_reserve_statement_payment: {
        Args: { p_line_id: string; p_payment_id: string }
        Returns: undefined
      }
    }
    Enums: {
      attendance_status: "present" | "absent" | "late"
      exam_category: "tuition" | "school"
      payment_status: "pending" | "paid" | "failed" | "refunded"
      submission_status: "pending" | "submitted" | "reviewed" | "late"
      user_role: "admin" | "tutor" | "student" | "parent"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  public: {
    Enums: {
      attendance_status: ["present", "absent", "late"],
      exam_category: ["tuition", "school"],
      payment_status: ["pending", "paid", "failed", "refunded"],
      submission_status: ["pending", "submitted", "reviewed", "late"],
      user_role: ["admin", "tutor", "student", "parent"],
    },
  },
} as const
