import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';

/**
 * Push notification subscription endpoint
 * Stores push subscription for the authenticated user
 */
export async function POST(request: NextRequest) {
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

    const body = await request.json().catch(() => null);
    if (!body || typeof body !== 'object') {
      return NextResponse.json({ error: 'Invalid subscription data' }, { status: 400 });
    }
    const { subscription, enabled } = body;

    if (enabled === false) {
      // User is disabling notifications - remove specific device subscription or all for user
      let query = supabase.from('push_subscriptions').delete().eq('user_id', user.id);
      if (subscription?.endpoint) {
        query = query.eq('endpoint', subscription.endpoint);
      }
      const { error } = await query;
      if (error) return NextResponse.json({ error: 'Failed to disable subscription' }, { status: 500 });

      return NextResponse.json({
        success: true,
        message: 'Push notifications disabled'
      });
    }

    if (!subscription || typeof subscription.endpoint !== 'string') {
      return NextResponse.json(
        { error: 'Invalid subscription data' },
        { status: 400 }
      );
    }

    if (!subscription.endpoint.startsWith('https://')) {
      return NextResponse.json(
        { error: 'Invalid push endpoint' },
        { status: 400 }
      );
    }

    if (
      typeof subscription.keys?.p256dh !== 'string' ||
      typeof subscription.keys?.auth !== 'string' ||
      subscription.keys.p256dh.length === 0 ||
      subscription.keys.auth.length === 0
    ) {
      return NextResponse.json(
        { error: 'Invalid push subscription keys' },
        { status: 400 }
      );
    }

    const expiry = subscription.expirationTime;
    if (expiry != null && (typeof expiry !== 'number' || !Number.isFinite(new Date(expiry).getTime()))) {
      return NextResponse.json({ error: 'Invalid expiration time' }, { status: 400 });
    }

    // Never transfer another account's endpoint with an elevated client.
    const { error } = await supabase.from('push_subscriptions').upsert({
      user_id: user.id,
      endpoint: subscription.endpoint,
      p256dh: subscription.keys.p256dh,
      auth: subscription.keys.auth,
      expires_at: expiry == null ? null : new Date(expiry).toISOString(),
      updated_at: new Date().toISOString(),
    }, { onConflict: 'endpoint' });

    if (error?.code === '42501' && error.message.includes('USING expression')) {
      return NextResponse.json({ error: 'Renew this device subscription', code: 'renew_subscription' }, { status: 409 });
    }

    if (error) {
      console.error('Error storing subscription:', error);
      return NextResponse.json(
        { error: 'Failed to store subscription' },
        { status: 500 }
      );
    }

    return NextResponse.json({
      success: true,
      message: 'Push notifications enabled'
    });

  } catch (error) {
    console.error('Push subscribe error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}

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

    // Check if user has any active subscription
    const { data: subscriptions, count, error } = await supabase
      .from('push_subscriptions')
      .select('endpoint, expires_at', { count: 'exact' })
      .eq('user_id', user.id)
      .order('updated_at', { ascending: false })
      .limit(1);

    if (error) return NextResponse.json({ error: 'Failed to read subscription' }, { status: 500 });

    const activeSub = subscriptions && subscriptions.length > 0 ? subscriptions[0] : null;

    return NextResponse.json({
      enabled: Boolean(subscriptions && subscriptions.length > 0),
      subscriptionCount: count ?? 0,
      subscription: activeSub ? {
        endpoint: activeSub.endpoint,
        expiresAt: activeSub.expires_at
      } : null
    });

  } catch (error) {
    console.error('Push status error:', error);
    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
