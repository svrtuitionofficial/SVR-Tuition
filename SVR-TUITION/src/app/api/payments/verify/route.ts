import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { getClientIdentifier, getRetryAfterSeconds, ratelimit, rateLimitHeaders } from '@/lib/rate-limit';
import { sanitizeInput } from '@/lib/sanitize';
import { logPaymentTransactionEvent } from '@/lib/google-events';
import { runSync } from '@/lib/sheets-sync';
import { isGoogleConfigured } from '@/lib/google-auth';
import { formatPaymentStatusLabel, normalizePaymentStatus, normalizeVerificationStatus } from '@/lib/payment-status';
import { createAdminClient } from '@/lib/supabase/admin';
import { tutorManagesStudent } from '@/lib/tutor-scope';

/**
 * Payment verification endpoint (admin, or a tutor for students in their own batches).
 * A fee counts as paid only once one of them approves the pending submission here (or via record PATCH).
 */
export async function POST(request: NextRequest) {
  try {
    // Rate limiting
    const clientId = getClientIdentifier(request);
    const rateLimitResult = await ratelimit.api(`${clientId}:payments:verify`);
    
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

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    const role = profile?.role;
    if (role !== 'admin' && role !== 'tutor') {
      return NextResponse.json(
        { error: 'Admin or tutor access required' },
        { status: 403 }
      );
    }

    const body = await request.json();
    const {
      paymentId,
      status,
      transactionId,
      notes
    } = body;

    if (!paymentId) {
      return NextResponse.json(
        { error: 'Payment ID is required' },
        { status: 400 }
      );
    }

    const normalizedStatus = normalizeVerificationStatus(status);
    if (!normalizedStatus) {
      return NextResponse.json(
        { error: 'Invalid status. Use "paid" or "failed" (legacy "confirmed"/"rejected" is also accepted).' },
        { status: 400 }
      );
    }

    // Get the payment record
    const { data: payment, error: fetchError } = await supabase
      .from('payments')
      .select('*')
      .eq('id', paymentId)
      .single();

    if (fetchError || !payment) {
      return NextResponse.json(
        { error: 'Payment not found' },
        { status: 404 }
      );
    }

    if (payment.status !== 'pending') {
      return NextResponse.json(
        { error: 'Payment has already been processed' },
        { status: 400 }
      );
    }

    if (role === 'tutor' && !(await tutorManagesStudent(supabase, user.id, payment.student_id))) {
      return NextResponse.json(
        { error: 'Student is not enrolled in one of your batches' },
        { status: 403 }
      );
    }

    // fee_status / admin_actions have admin-only write policies: after the role + scope checks above,
    // write them with the service client so a tutor approval updates them too.
    const privileged = (createAdminClient() as typeof supabase | null) ?? supabase;

    const sanitizedTransactionId = transactionId ? sanitizeInput(transactionId) : payment.transaction_id;
    const sanitizedNotes = notes ? sanitizeInput(notes) : null;
    const verifiedAt = new Date().toISOString();

    // Update payment status
    const { error: updateError } = await supabase
      .from('payments')
      .update({
        status: normalizedStatus,
        verified_by: user.id,
        verified_at: verifiedAt,
        transaction_id: sanitizedTransactionId,
        notes: sanitizedNotes
      })
      .eq('id', paymentId);

    if (updateError) {
      console.error('Error updating payment:', updateError);
      return NextResponse.json(
        { error: 'Failed to update payment' },
        { status: 500 }
      );
    }

    // If paid, update student's fee status
    if (normalizedStatus === 'paid') {
      await privileged
        .from('fee_status')
        .upsert({
          student_id: payment.student_id,
          month: payment.month,
          year: payment.year,
          paid: true,
          payment_id: paymentId,
          updated_at: new Date().toISOString()
        }, {
          onConflict: 'student_id,month,year'
        });
    }

    // Log the verification action
    await privileged.from('admin_actions').insert({
      admin_id: user.id,
      action: `payment_${normalizedStatus}`,
      target_type: 'payment',
      target_id: paymentId,
      details: JSON.stringify({
        amount: payment.amount,
        student_id: payment.student_id,
        month: payment.month,
        year: payment.year,
        transactionId: sanitizedTransactionId,
        notes: sanitizedNotes
      }),
      created_at: verifiedAt
    });

    await logPaymentTransactionEvent({
      event: 'payment_verified',
      source: role === 'tutor' ? 'tutor_verify' : 'api_verify',
      paymentId,
      studentId: payment.student_id,
      paidBy: payment.paid_by,
      amountPaise: payment.amount,
      status: normalizedStatus,
      paymentMethod: payment.payment_method,
      transactionId: sanitizedTransactionId,
      referenceId: payment.reference_id,
      month: payment.month,
      year: payment.year,
      verifiedBy: user.id,
      notes: sanitizedNotes,
      timestamp: verifiedAt,
    });

    if (isGoogleConfigured()) {
      await Promise.allSettled([
        runSync('payments'),
        runSync('dashboard'),
      ]);
    }

    return NextResponse.json({
      success: true,
      message: `Payment marked as ${formatPaymentStatusLabel(normalizedStatus).toLowerCase()}`,
      payment: {
        id: paymentId,
        status: normalizedStatus,
        verifiedAt
      }
    });

  } catch (error) {
    console.error('Payment verification error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

/**
 * Get pending payments for admin verification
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

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();

    // Tutors: RLS ("Tutors can view batch student payments") already scopes the rows to their batches.
    if (profile?.role !== 'admin' && profile?.role !== 'tutor') {
      return NextResponse.json(
        { error: 'Admin or tutor access required' },
        { status: 403 }
      );
    }

    const { searchParams } = new URL(request.url);
    const requestedStatus = searchParams.get('status');
    const statusFilter = normalizePaymentStatus(requestedStatus) || 'pending';

    // Pending payments with student details + this month's summary, in parallel (independent queries).
    const monthStart = new Date(new Date().getFullYear(), new Date().getMonth(), 1).toISOString();
    const paymentsQuery = supabase
      .from('payments')
      .select(`
        *,
        student:profiles!payments_student_id_fkey (
          full_name,
          email,
          phone
        ),
        payer:profiles!payments_paid_by_fkey (
          full_name,
          role
        )
      `)
      .eq('status', statusFilter)
      .order('created_at', { ascending: false })
      .limit(100);
    const statsQuery = supabase
      .from('payments')
      .select('status, amount')
      .gte('created_at', monthStart);
    const [{ data: payments, error }, { data: stats }] = await Promise.all([paymentsQuery, statsQuery]);

    if (error) {
      console.error('Error fetching payments:', error);
      return NextResponse.json(
        { error: 'Failed to fetch payments' },
        { status: 500 }
      );
    }

    const summary = {
      pending: 0,
      pendingAmount: 0,
      paid: 0,
      paidAmount: 0,
      failed: 0,
      // Legacy alias fields kept for backward compatibility in consumers.
      confirmed: 0,
      confirmedAmount: 0,
      rejected: 0
    };

    stats?.forEach((p) => {
      const normalized = normalizePaymentStatus(p.status);
      if (normalized === 'pending') {
        summary.pending++;
        summary.pendingAmount += p.amount;
      } else if (normalized === 'paid') {
        summary.paid++;
        summary.paidAmount += p.amount;
      } else if (normalized === 'failed') {
        summary.failed++;
      }
    });

    summary.confirmed = summary.paid;
    summary.confirmedAmount = summary.paidAmount;
    summary.rejected = summary.failed;

    return NextResponse.json({
      payments: payments || [],
      summary,
      appliedStatusFilter: statusFilter,
    });

  } catch (error) {
    console.error('Payment fetch error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
