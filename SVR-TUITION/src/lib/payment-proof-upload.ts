import type { SupabaseClient } from '@supabase/supabase-js'

export const PAYMENT_PROOF_EXTENSIONS = ['jpg', 'jpeg', 'png', 'webp'] as const
export const PAYMENT_PROOF_MAX_BYTES = 5 * 1024 * 1024

/**
 * Upload a GPay/UPI screenshot straight to the private `payment-proofs` bucket under `<studentId>/`
 * (mirrors the Flutter app's `uploadFile(..., UploadEntityType.paymentProof)`): the Drive route makes files
 * "anyone with the link" readable and returns an uploader-bound token admins cannot open.
 *
 * Returns a token-free object reference, never a bearer link: every viewer re-signs it with their own
 * session through `resolveStoredFileUrl`, so Storage RLS decides who sees the screenshot.
 */
export async function uploadPaymentProof(
  supabase: Pick<SupabaseClient, 'storage'>,
  file: File,
  studentId: string
): Promise<{ url: string; fileName: string }> {
  const ext = file.name.split('.').pop()?.toLowerCase() ?? ''
  if (!(PAYMENT_PROOF_EXTENSIONS as readonly string[]).includes(ext)) {
    throw new Error('Attach a JPG, PNG or WEBP screenshot')
  }
  if (file.size > PAYMENT_PROOF_MAX_BYTES) {
    throw new Error('Screenshot must be under 5MB')
  }
  const cleanSubPath = (studentId || 'general').replace(/[^a-zA-Z0-9_-]/g, '_')
  const rawName = file.name || `photo-${Date.now()}.jpg`
  const cleanFileName = rawName.replace(/[^a-zA-Z0-9._-]/g, '_')
  const storagePath = `${cleanSubPath}/${Date.now()}-${cleanFileName}`
  const bucket = 'payment-proofs'

  const { error } = await supabase.storage.from(bucket).upload(storagePath, file, {
    contentType: file.type || 'image/jpeg',
    cacheControl: '3600',
    upsert: false,
  })
  if (error) throw new Error(error.message || 'Storage upload failed')

  const base = (process.env.NEXT_PUBLIC_SUPABASE_URL ?? '').replace(/\/$/, '')
  return { url: `${base}/storage/v1/object/authenticated/${bucket}/${storagePath}`, fileName: cleanFileName }
}
