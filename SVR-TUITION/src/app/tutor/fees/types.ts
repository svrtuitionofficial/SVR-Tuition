/** Rows the tutor fee collection page reads (local types: the generated DB types lag the migrations). */

export interface StudentLite {
  id: string
  full_name: string | null
  email: string
  phone: string | null
  father_phone: string | null
  mother_phone: string | null
}

export interface FeePayment {
  id: string
  student_id: string
  /** Paise. */
  amount: number
  status: string
  payment_method: string | null
  transaction_id: string | null
  description: string | null
  month: number | null
  year: number | null
  paid_at: string | null
  proof_url: string | null
  verified_by: string | null
  created_at: string | null
}

export const studentDisplayName = (s: StudentLite) => (s.full_name?.trim() ? s.full_name : s.email)

export const contactPhone = (s: StudentLite) => [s.phone, s.father_phone, s.mother_phone].find((p) => !!p && p.length > 0) ?? null
