import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { getClientIdentifier, getRetryAfterSeconds, ratelimit, rateLimitHeaders } from '@/lib/rate-limit';
import { sanitizeInput, sanitizeDescription, sanitizeUrl } from '@/lib/sanitize';
import { logPaymentTransactionEvent } from '@/lib/google-events';
import { runSync } from '@/lib/sheets-sync';
import { isGoogleConfigured } from '@/lib/google-auth';
import { isPaidLikePaymentStatus, normalizeAdminRecordStatus } from '@/lib/payment-status';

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

    // Optional collection date (YYYY-MM-DD) and GPay screenshot URL from staff.
    const paidAtInput = typeof body.paidAt === 'string' ? body.paidAt.trim() : '';
    const paidAtDate = /^\d{4}-\d{2}-\d{2}$/.test(paidAtInput) ? new Date(`${paidAtInput}T12:00:00+05:30`) : null;
    const paidAtIso = isPaidLikeStatus
      ? paidAtDate && !Number.isNaN(paidAtDate.getTime()) && paidAtDate.getTime() <= Date.now()
        ? paidAtDate.toISOString()
        : nowIso
      : null;
    const proofUrl = isStaff ? sanitizeUrl(typeof body.proofUrl === 'string' ? body.proofUrl : null) : null;

    // Generate a unique reference ID
    const referenceId = `SVR${Date.now()}${Math.random().toString(36).substr(2, 4).toUpperCase()}`;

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

    await logPaymentTransactionEvent({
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

    if (isGoogleConfigured()) {
      await Promise.allSettled([
        runSync('payments'),
        runSync('dashboard'),
      ]);
    }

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

    // Tutors may only edit their own unverified entries within 24h (RLS enforces the same).
    if (role === 'tutor') {
      const editable = await tutorEditableEntry(supabase, paymentId, user.id);
      if (!editable.ok) return NextResponse.json({ error: editable.error }, { status: editable.status });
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
    if (typeof body.paidAt === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(body.paidAt)) {
      const d = new Date(`${body.paidAt}T12:00:00+05:30`);
      if (!Number.isNaN(d.getTime()) && d.getTime() <= Date.now()) updates.paid_at = d.toISOString();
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
      
      const isPaidLikeStatus = isPaidLikePaymentStatus(normalizedStatus);
      if (isPaidLikeStatus) {
        // Only set these if not already set, or if we want to update the verification time
        updates.paid_at = new Date().toISOString();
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

    await logPaymentTransactionEvent({
      event: 'payment_updated',
      source: role === 'admin' ? 'admin_edit' : 'tutor_manual',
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

    if (isGoogleConfigured()) {
      await Promise.allSettled([
        runSync('payments'),
        runSync('dashboard'),
      ]);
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

const TUTOR_EDIT_WINDOW_MS = 24 * 60 * 60 * 1000;

async function tutorEditableEntry(
  supabase: NonNullable<Awaited<ReturnType<typeof createClient>>>,
  paymentId: string,
  tutorId: string
): Promise<{ ok: true } | { ok: false; status: number; error: string }> {
  const { data: existing } = await supabase
    .from('payments')
    .select('id, paid_by, verified_by, created_at')
    .eq('id', paymentId)
    .maybeSingle();
  if (!existing) return { ok: false, status: 404, error: 'Payment not found' };
  if (existing.paid_by !== tutorId) return { ok: false, status: 403, error: 'You can only change entries you recorded' };
  if (existing.verified_by) return { ok: false, status: 403, error: 'Entry already verified by admin' };
  if (Date.now() - new Date(existing.created_at).getTime() > TUTOR_EDIT_WINDOW_MS) {
    return { ok: false, status: 403, error: 'Entries can only be changed within 24 hours. Ask admin.' };
  }
  return { ok: true };
}

/**
 * Delete a payment record. Admin: any. Tutor: own unverified entry within 24h (undo).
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
    if (role !== 'admin' && role !== 'tutor') {
      return NextResponse.json({ error: 'Admin access required' }, { status: 403 });
    }

    const paymentId = new URL(request.url).searchParams.get('paymentId');
    if (!paymentId) {
      return NextResponse.json({ error: 'paymentId is required' }, { status: 400 });
    }

    if (role === 'tutor') {
      const editable = await tutorEditableEntry(supabase, paymentId, user.id);
      if (!editable.ok) return NextResponse.json({ error: editable.error }, { status: editable.status });
    }

    const { data: deleted, error } = await supabase
      .from('payments')
      .delete()
      .eq('id', paymentId)
      .select('id, student_id, amount')
      .maybeSingle();

    if (error) {
      console.error('Error deleting payment:', error);
      return NextResponse.json({ error: 'Failed to delete payment' }, { status: 500 });
    }
    if (!deleted) {
      return NextResponse.json({ error: 'Payment not found' }, { status: 404 });
    }

    if (isGoogleConfigured()) {
      await Promise.allSettled([runSync('payments'), runSync('dashboard')]);
    }

    return NextResponse.json({ success: true, deleted: deleted.id });
  } catch (error) {
    console.error('Payment delete error:', error);
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 });
  }
}
