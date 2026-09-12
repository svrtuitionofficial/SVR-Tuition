import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { createAdminClient } from '@/lib/supabase/admin';
import { getClientIdentifier, getRetryAfterSeconds, ratelimit, rateLimitHeaders } from '@/lib/rate-limit';
import { sanitizeInput } from '@/lib/sanitize';
import { logPaymentTransactionEvent } from '@/lib/google-events';
import { runSync } from '@/lib/sheets-sync';
import { isGoogleConfigured } from '@/lib/google-auth';

/**
 * Record a student/parent UPI transaction and mark the payment as paid.
 */
export async function POST(request: NextRequest) {
  try {
    const clientId = getClientIdentifier(request);
    const rateLimitResult = await ratelimit.api(`${clientId}:payments:attempt`);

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

    const role = profile?.role || 'student';

    const body = await request.json();
    const paymentId = typeof body.paymentId === 'string' ? body.paymentId : '';
    const rawTransactionId = typeof body.transactionId === 'string' ? body.transactionId : '';
    const rawPaidAt = typeof body.paidAt === 'string' ? body.paidAt : '';
    const rawAmountPaid = typeof body.amountPaid === 'number' ? body.amountPaid : null;
    const rawProofUrl = typeof body.proofUrl === 'string' ? body.proofUrl : '';
    const proofUrl = rawProofUrl.trim() ? sanitizeInput(rawProofUrl.trim()) : null;

    if (!paymentId || (!rawTransactionId.trim() && !proofUrl)) {
      return NextResponse.json(
        { error: 'paymentId and either transactionId or payment screenshot are required' },
        { status: 400 }
      );
    }

    const { data: payment, error: paymentError } = await supabase
      .from('payments')
      .select('*')
      .eq('id', paymentId)
      .single();

    if (paymentError || !payment) {
      return NextResponse.json(
        { error: 'Payment not found' },
        { status: 404 }
      );
    }

    if (payment.status !== 'pending') {
      return NextResponse.json(
        { error: 'Only pending payments can accept new transaction attempts' },
        { status: 400 }
      );
    }

    if (role === 'student' && payment.student_id !== user.id) {
      return NextResponse.json(
        { error: 'Forbidden' },
        { status: 403 }
      );
    }

    if (role === 'parent') {
      const { data: relationship } = await supabase
        .from('parent_student')
        .select('id')
        .eq('parent_id', user.id)
        .eq('student_id', payment.student_id)
        .single();

      if (!relationship) {
        return NextResponse.json(
          { error: 'Forbidden' },
          { status: 403 }
        );
      }
    }

    const adminClient = createAdminClient();
    if (!adminClient) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      );
    }
    const adminDb = adminClient as any;

    const transactionId = rawTransactionId.trim() ? sanitizeInput(rawTransactionId.trim()) : (proofUrl ? 'UPI-RECEIPT' : '');
    const parsedAmount = Number(rawAmountPaid);
    const amountPaid = Number.isFinite(parsedAmount) && parsedAmount > 0
      ? Math.round(parsedAmount)
      : payment.amount;

    let paidAt = new Date().toISOString();
    if (rawPaidAt.trim()) {
      const parsedPaidAt = new Date(rawPaidAt);
      if (Number.isNaN(parsedPaidAt.getTime())) {
        return NextResponse.json(
          { error: 'Invalid paidAt timestamp' },
          { status: 400 }
        );
      }
      paidAt = parsedPaidAt.toISOString();
    }

    const { data: updatedPayment, error: updateError } = await adminDb
      .from('payments')
      .update({
        amount: amountPaid,
        status: 'paid',
        transaction_id: transactionId,
        payment_method: 'upi',
        paid_at: paidAt,
      })
      .eq('id', payment.id)
      .select('id, student_id, amount, status, transaction_id, payment_method, paid_at, reference_id, month, year, paid_by, updated_at, proof_url')
      .single();

    if (updateError || !updatedPayment) {
      console.error('Error updating payment with transaction details:', updateError);
      return NextResponse.json(
        { error: 'Failed to save payment details' },
        { status: 500 }
      );
    }

    if (payment.month && payment.year) {
      const { error: feeStatusError } = await adminDb
        .from('fee_status')
        .upsert({
          student_id: payment.student_id,
          month: payment.month,
          year: payment.year,
          paid: true,
          payment_id: payment.id,
          updated_at: paidAt,
        }, {
          onConflict: 'student_id,month,year',
        });

      if (feeStatusError) {
        console.error('Error updating fee_status:', feeStatusError);
      }
    }

    const { error: paymentEventError } = await adminDb
      .from('payment_events')
      .insert({
        payment_id: payment.id,
        event_type: 'payment_attempt',
        old_status: payment.status,
        new_status: 'paid',
        amount_change: amountPaid,
        created_by: user.id,
        metadata: {
          source: 'student_upi_submit',
          transaction_id: transactionId,
          paid_at: paidAt,
          amount_paid: amountPaid,
          due_amount: payment.amount,
        },
      });

    if (paymentEventError) {
      console.error('Error logging payment attempt event:', paymentEventError);
    }

    await logPaymentTransactionEvent({
      event: 'payment_attempt',
      source: 'api_attempt',
      paymentId: payment.id,
      studentId: payment.student_id,
      paidBy: user.id,
      amountPaise: amountPaid,
      status: 'paid',
      paymentMethod: 'upi',
      transactionId,
      referenceId: updatedPayment.reference_id,
      month: payment.month,
      year: payment.year,
      notes: `UPI transaction submitted and marked paid at ${paidAt}`,
      timestamp: paidAt,
    });

    if (isGoogleConfigured()) {
      await Promise.allSettled([
        runSync('payments'),
        runSync('dashboard'),
      ]);
    }

    return NextResponse.json({
      success: true,
      attempt: {
        id: updatedPayment.id,
        paymentId: payment.id,
        status: 'paid',
        transactionId,
        amountPaid,
        paidAt,
      },
    });
  } catch (error) {
    console.error('Payment attempt error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
