import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { getClientIdentifier, getRetryAfterSeconds, ratelimit, rateLimitHeaders } from '@/lib/rate-limit';
import { sanitizeInput, sanitizeDescription, sanitizeUrl, sanitizeUUID } from '@/lib/sanitize';
import { logPaymentTransactionEvent } from '@/lib/google-events';
import { runSync } from '@/lib/sheets-sync';
import { isGoogleConfigured } from '@/lib/google-auth';
import { tutorManagesStudent } from '@/lib/tutor-scope';
import { isPaidLikePaymentStatus, normalizeAdminRecordStatus, normalizeVerificationStatus } from '@/lib/payment-status';
import { parsePaidAt } from '@/lib/date-utils';
import { runAfterResponse } from '@/lib/late-alerts';
import { notifyPaymentDecision } from '@/lib/payment-notify';

/** Sheets log + resync are slow Google calls: run them after the response so client timeouts never retry a write. */
function syncSheetsAfterResponse(log?: Parameters<typeof logPaymentTransactionEvent>[0]) {
  runAfterResponse(async () => {
    if (log) await logPaymentTransactionEvent(log);
    if (isGoogleConfigured()) await Promise.allSettled([runSync('payments'), runSync('dashboard')]);
  });
}

/** Client-supplied idempotency key (`clientRequestId` or `referenceId`), stored as payments.reference_id. */
function clientReference(body: Record<string, unknown>): string | null {
  const raw = body.clientRequestId ?? body.referenceId;
  if (typeof raw !== 'string') return null;
  const cleaned = raw.trim().replace(/[^A-Za-z0-9_-]/g, '').slice(0, 64);
  return cleaned.length >= 8 ? cleaned : null;
}

/**
 * Payment recording endpoint
 * Records UPI payment attempts and pending confirmations
 * Since UPI payments happen outside the app, this tracks the intent
 */
export async function POST(request: NextRequest) {
  try {
    // Rate limiting
    const clientId = getClientIdentifier(request);
    const rateLimitResult = await ratelimit.api(`${clientId}:payments:record`);
    
    if (!rateLimitResult.success) {
      const retryAfter = getRetryAfterSeconds(rateLimitResult.reset);
      return NextResponse.json(
        {
          error: 'Too many requests',
          message: 'Please try again later',
          retryAfter,
        },
        {
          status: 429,
          headers: {
            'Retry-After': String(retryAfter),
            ...rateLimitHeaders(rateLimitResult),
          },
        }
      );
    }

    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    const body = await request.json();
    const {
      amount,
      month,
      year,
      studentId, // For parent/admin payments
      paymentMethod,
      transactionId,
      description,
      status: requestedStatus,
    } = body;

    const parsedAmount = Number(amount);

    // Validate required fields
    if (!Number.isFinite(parsedAmount) || parsedAmount <= 0) {
      return NextResponse.json(
        { error: 'Invalid payment amount' },
        { status: 400 }
      );
    }

    // Get user role
    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    const userRole = profile?.role;

    // Determine the student ID
    let payingForStudentId = user.id;

    if (userRole === 'admin') {
      if (!studentId) {
        return NextResponse.json(
          { error: 'studentId is required for admin payment records' },
          { status: 400 }
        );
      }

      payingForStudentId = studentId;
    } else if (userRole === 'parent') {
      if (!studentId) {
        return NextResponse.json(
          { error: 'studentId is required for parent payment records' },
          { status: 400 }
        );
      }

      // Verify parent-student relationship
      const { data: relationship } = await supabase
        .from('parent_student')
        .select('*')
        .eq('parent_id', user.id)
        .eq('student_id', studentId)
        .single();

      if (!relationship) {
        return NextResponse.json(
          { error: 'Invalid student relationship' },
          { status: 403 }
        );
      }

      payingForStudentId = studentId;
    } else if (userRole === 'tutor') {
      // Tutors record cash/GPay collections for students enrolled in their batches.
      if (!studentId) {
        return NextResponse.json(
          { error: 'studentId is required for tutor payment records' },
          { status: 400 }
        );
      }

      const { data: batchLinks } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id);
      const batchIds = batchLinks?.map((b) => b.batch_id) || [];

      const { data: enrollment } = batchIds.length
        ? await supabase
            .from('enrollments')
            .select('id')
            .eq('student_id', studentId)
            .eq('is_active', true)
            .in('batch_id', batchIds)
            .limit(1)
            .maybeSingle()
        : { data: null };

      if (!enrollment) {
        return NextResponse.json(
          { error: 'Student is not enrolled in one of your batches' },
          { status: 403 }
        );
      }

      payingForStudentId = studentId;
    }

    const requested = typeof requestedStatus === 'string' ? requestedStatus : null;
    const normalizedRequestedStatus = normalizeAdminRecordStatus(requested);
    const isStaff = userRole === 'admin' || userRole === 'tutor';

    if (isStaff && requested && !normalizedRequestedStatus) {
      return NextResponse.json(
        { error: 'Invalid status. Use pending, paid, failed, or refunded.' },
        { status: 400 }
      );
    }

    // Tutors collect in person: default to paid (unverified), but only paid/pending allowed.
    if (userRole === 'tutor' && normalizedRequestedStatus && !['paid', 'pending'].includes(normalizedRequestedStatus)) {
      return NextResponse.json(
        { error: 'Tutors may only record paid or pending payments' },
        { status: 400 }
      );
    }

    const finalStatus =
      userRole === 'admin' && normalizedRequestedStatus
        ? normalizedRequestedStatus
        : userRole === 'tutor'
          ? normalizedRequestedStatus || 'paid'
          : 'pending';
    const nowIso = new Date().toISOString();
    const isPaidLikeStatus = isPaidLikePaymentStatus(finalStatus);

    // Optional collection date (YYYY-MM-DD or full ISO) and GPay screenshot URL from staff.
    const paidAtIso = isPaidLikeStatus ? parsePaidAt(body.paidAt) ?? nowIso : null;
    const proofUrl = isStaff ? sanitizeUrl(typeof body.proofUrl === 'string' ? body.proofUrl : null) : null;

    // Idempotent retry: a client-supplied reference already recorded for this student returns that row.
    // ponytail: check-then-insert, so two truly concurrent first attempts can still both insert; add a unique
    // (student_id, reference_id) index once existing rows are deduplicated if that ever matters.
    const clientRef = clientReference(body);
    if (clientRef) {
      const { data: existing } = await supabase
        .from('payments')
        .select('id, reference_id, amount, status')
        .eq('student_id', payingForStudentId)
        .eq('reference_id', clientRef)
        .limit(1)
        .maybeSingle();
      if (existing) {
        return NextResponse.json({
          success: true,
          duplicate: true,
          payment: {
            id: existing.id,
            referenceId: existing.reference_id,
            amount: existing.amount,
            status: existing.status,
            message: existing.status === 'pending'
              ? 'Payment recorded. Admin will verify and confirm.'
              : 'Payment recorded successfully.'
          }
        });
      }
    }

    // Generate a unique reference ID
    const referenceId = clientRef ?? `SVR${Date.now()}${Math.random().toString(36).substr(2, 4).toUpperCase()}`;

    // Create payment record
    const { data: payment, error } = await supabase
      .from('payments')
      .insert({
        student_id: payingForStudentId,
        paid_by: user.id,
        amount: parsedAmount,
        month: month,
        year: year,
        status: finalStatus,
        payment_method: paymentMethod ? sanitizeInput(paymentMethod) : 'upi',
        reference_id: referenceId,
        transaction_id: transactionId ? sanitizeInput(transactionId) : null,
        description: description ? sanitizeDescription(description) : null,
        paid_at: paidAtIso,
        proof_url: proofUrl,
        verified_by: userRole === 'admin' && finalStatus !== 'pending' ? user.id : null,
        verified_at: userRole === 'admin' && finalStatus !== 'pending' ? nowIso : null,
        created_at: nowIso
      })
      .select()
      .single();

    if (error) {
      console.error('Error creating payment:', error);
      return NextResponse.json(
        { error: 'Failed to record payment' },
        { status: 500 }
      );
    }

    syncSheetsAfterResponse({
      event: 'payment_created',
      source: userRole === 'admin' ? 'admin_manual' : userRole === 'tutor' ? 'tutor_manual' : 'api_record',
      paymentId: payment.id,
      studentId: payment.student_id,
      paidBy: payment.paid_by,
      amountPaise: payment.amount,
      status: payment.status,
      paymentMethod: payment.payment_method,
      transactionId: payment.transaction_id,
      referenceId: payment.reference_id,
      month: payment.month,
      year: payment.year,
      verifiedBy: payment.verified_by,
      notes: payment.description,
      timestamp: payment.created_at,
    });

    return NextResponse.json({
      success: true,
      payment: {
        id: payment.id,
        referenceId: payment.reference_id,
        amount: payment.amount,
        status: payment.status,
        message: payment.status === 'pending'
          ? 'Payment recorded. Admin will verify and confirm.'
          : 'Payment recorded successfully.'
      }
    });

  } catch (error) {
    console.error('Payment record error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Get payment history for the authenticated user
 */
export async function GET(request: NextRequest) {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    const { searchParams } = new URL(request.url);
    const studentId = searchParams.get('studentId');
    const status = searchParams.get('status');
    const year = searchParams.get('year');

    // Get user role
    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    const userRole = profile?.role;

    let query = supabase
      .from('payments')
      .select('*')
      .order('created_at', { ascending: false });

    // Role-based filtering
    if (userRole === 'student') {
      query = query.eq('student_id', user.id);
    } else if (userRole === 'parent') {
      if (studentId) {
        // Verify relationship
        const { data: relationship } = await supabase
          .from('parent_student')
          .select('*')
          .eq('parent_id', user.id)
          .eq('student_id', studentId)
          .single();

        if (relationship) {
          query = query.eq('student_id', studentId);
        } else {
          return NextResponse.json({ payments: [] });
        }
      } else {
        // Get all children's payments
        const { data: children } = await supabase
          .from('parent_student')
          .select('student_id')
          .eq('parent_id', user.id);

        const childIds = children?.map(c => c.student_id) || [];
        query = query.in('student_id', childIds);
      }
    } else if (userRole === 'tutor') {
      // Tutors see payments from their batch students
      const { data: batches } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id);

      const batchIds = batches?.map(b => b.batch_id) || [];

      const { data: students } = await supabase
        .from('enrollments')
        .select('student_id')
        .in('batch_id', batchIds)
        .eq('is_active', true);

      const studentIds = students?.map(s => s.student_id) || [];
      query = query.in('student_id', studentIds);
    }
    // Admins see all (no filter)

    // Apply optional filters
    if (status) {
      query = query.eq('status', status);
    }
    if (year) {
      query = query.eq('year', parseInt(year));
    }

    const { data: payments, error } = await query.limit(50);

    if (error) {
      console.error('Error fetching payments:', error);
      return NextResponse.json(
        { error: 'Failed to fetch payments' },
        { status: 500 }
      );
    }

    return NextResponse.json({ payments: payments || [] });

  } catch (error) {
    console.error('Payment fetch error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Update an existing payment record (Admin only)
 */
export async function PATCH(request: NextRequest) {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const { data: { user } } = await supabase.auth.getUser();

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      );
    }

    // Verify admin role
    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    const role = profile?.role;
    if (role !== 'admin' && role !== 'tutor') {
      return NextResponse.json(
        { error: 'Admin access required' },
        { status: 403 }
      );
    }

    const body = await request.json();
    const {
      paymentId,
      amount,
      month,
      year,
      studentId,
      paymentMethod,
      transactionId,
      description,
      status: requestedStatus,
    } = body;

    if (!paymentId) {
      return NextResponse.json(
        { error: 'paymentId is required' },
        { status: 400 }
      );
    }

    const { data: existingPayment } = await supabase
      .from('payments')
      .select('status, paid_at, student_id')
      .eq('id', paymentId)
      .maybeSingle();

    if (!existingPayment) {
      return NextResponse.json({ error: 'Payment not found' }, { status: 404 });
    }

    // Tutors manage fee entries (any age, verified or not) for students in their own batches, and may
    // approve/reject pending submissions. Admin-only: moving an entry to another student, marking a settled
    // entry failed/refunded, and deleting. RLS + the guard_tutor_payment_update trigger enforce the same.
    // A tutor re-sending the entry's current status is a plain edit, not a status change.
    const tutorStatusChange =
      role === 'tutor' &&
      requestedStatus !== undefined &&
      requestedStatus !== null &&
      normalizeAdminRecordStatus(requestedStatus) !== existingPayment.status;

    if (role === 'tutor') {
      if (!(await tutorManagesStudent(supabase, user.id, existingPayment.student_id))) {
        return NextResponse.json({ error: 'Student is not enrolled in one of your batches' }, { status: 403 });
      }
      if (tutorStatusChange) {
        const next = normalizeVerificationStatus(requestedStatus);
        if (existingPayment.status !== 'pending' || !next) {
          return NextResponse.json({ error: 'Tutors can only approve or reject pending payments. Ask admin for other status changes.' }, { status: 403 });
        }
      }
    }

    const updates: any = {};
    if (amount !== undefined) updates.amount = Number(amount);
    if (month !== undefined) updates.month = month ? Number(month) : null;
    if (year !== undefined) updates.year = Number(year);
    if (studentId !== undefined && role === 'admin') updates.student_id = studentId;
    if (paymentMethod !== undefined) updates.payment_method = sanitizeInput(paymentMethod);
    if (transactionId !== undefined) updates.transaction_id = transactionId ? sanitizeInput(transactionId) : null;
    if (description !== undefined) updates.description = description ? sanitizeDescription(description) : null;
    if (typeof body.proofUrl === 'string' || body.proofUrl === null) updates.proof_url = sanitizeUrl(body.proofUrl);
    const paidAtOverride = parsePaidAt(body.paidAt);
    if (paidAtOverride) updates.paid_at = paidAtOverride;

    if (tutorStatusChange) {
      // Approval (pending → paid) or rejection (pending → failed), stamped with the approving tutor.
      const next = normalizeVerificationStatus(requestedStatus)!;
      const nowIso = new Date().toISOString();
      updates.status = next;
      updates.verified_by = user.id;
      updates.verified_at = nowIso;
      if (next === 'paid') updates.paid_at = paidAtOverride ?? existingPayment.paid_at ?? nowIso;
    }

    if (requestedStatus !== undefined && role === 'admin') {
      const normalizedStatus = normalizeAdminRecordStatus(requestedStatus);
      if (requestedStatus && !normalizedStatus) {
        return NextResponse.json(
          { error: 'Invalid status. Use pending, paid, failed, or refunded.' },
          { status: 400 }
        );
      }
      updates.status = normalizedStatus;

      // Stamp payment/verification times only on an actual transition into paid, otherwise
      // editing a description would move paid_at (and the verification time) to today.
      const becomesPaid =
        isPaidLikePaymentStatus(normalizedStatus) && !isPaidLikePaymentStatus(existingPayment.status);
      if (becomesPaid) {
        updates.paid_at = paidAtOverride ?? existingPayment.paid_at ?? new Date().toISOString();
        updates.verified_by = user.id;
        updates.verified_at = new Date().toISOString();
      }
    }

    updates.updated_at = new Date().toISOString();

    const { data: payment, error } = await supabase
      .from('payments')
      .update(updates)
      .eq('id', paymentId)
      .select()
      .single();

    if (error) {
      console.error('Error updating payment:', error);
      return NextResponse.json(
        { error: 'Failed to update payment' },
        { status: 500 }
      );
    }

    syncSheetsAfterResponse({
      event: 'payment_updated',
      source: role === 'admin' ? 'admin_edit' : updates.status ? 'tutor_verify' : 'tutor_manual',
      paymentId: payment.id,
      studentId: payment.student_id,
      paidBy: payment.paid_by,
      amountPaise: payment.amount,
      status: payment.status,
      paymentMethod: payment.payment_method,
      transactionId: payment.transaction_id,
      referenceId: payment.reference_id,
      month: payment.month,
      year: payment.year,
      verifiedBy: payment.verified_by,
      notes: payment.description,
      timestamp: payment.updated_at,
    });

    // Approve / reject of a pending entry: tell the student and linked parents.
    const decision = normalizeVerificationStatus(payment.status);
    if (existingPayment.status === 'pending' && decision && payment.status !== existingPayment.status) {
      const reason = typeof body.reason === 'string' ? body.reason : typeof body.notes === 'string' ? body.notes : null;
      runAfterResponse(() => notifyPaymentDecision({ payment, decision, reason: decision === 'failed' ? reason : null, senderId: user.id }));
    }

    return NextResponse.json({
      success: true,
      payment: {
        id: payment.id,
        status: payment.status,
        message: 'Payment record updated successfully.'
      }
    });

  } catch (error) {
    console.error('Payment update error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Delete a payment record. Admin only: tutors correct entries by editing them.
 */
export async function DELETE(request: NextRequest) {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 });
    }
    const { data: { user } } = await supabase.auth.getUser();
    if (!user) {
      return NextResponse.json({ error: 'Authentication required' }, { status: 401 });
    }

    const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).single();
    const role = profile?.role;
    if (role !== 'admin') {
      return NextResponse.json({ error: 'Only admin can delete payment records. Edit the entry instead.' }, { status: 403 });
    }

    const rawPaymentId = new URL(request.url).searchParams.get('paymentId');
    const paymentId = rawPaymentId ? sanitizeUUID(rawPaymentId) : null;
    if (!paymentId) {
      return NextResponse.json({ error: 'Valid paymentId is required' }, { status: 400 });
    }

    const { data: deleted, error } = await supabase
      .from('payments')
      .delete()
      .eq('id', paymentId)
      .select('id, student_id, amount')
      .maybeSingle();

    if (error) {
      console.error('Error deleting payment:', error);
      return NextResponse.json({ error: error.message || 'Failed to delete payment' }, { status: 500 });
    }
    if (!deleted) {
      return NextResponse.json({ error: 'Payment not found' }, { status: 404 });
    }

    syncSheetsAfterResponse();

    return NextResponse.json({ success: true, deleted: deleted.id });
  } catch (error) {
    console.error('Payment delete error:', error);
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}
