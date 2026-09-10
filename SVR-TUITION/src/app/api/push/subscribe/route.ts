import { NextRequest, NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { ratelimit } from '@/lib/rate-limit';

/**
 * Push notification subscription endpoint
 * Stores push subscription for the authenticated user
 */
export async function POST(request: NextRequest) {
  try {
    // Rate limiting
    const ip = request.headers.get('x-forwarded-for') || 'unknown';
    const rateLimitResult = await ratelimit.api(ip);
    
    if (!rateLimitResult.success) {
      return NextResponse.json(
        { error: 'Too many requests' },
        { status: 429 }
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
    const { subscription, enabled } = body;

    if (enabled === false) {
      // User is disabling notifications - remove specific device subscription or all for user
      let query = supabase.from('push_subscriptions').delete().eq('user_id', user.id);
      if (subscription?.endpoint) {
        query = query.eq('endpoint', subscription.endpoint);
      }
      await query;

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

    // Store or update the subscription (endpoint-first for multi-device, with user_id fallback)
    let { error } = await supabase
      .from('push_subscriptions')
      .upsert({
        user_id: user.id,
        endpoint: subscription.endpoint,
        p256dh: subscription.keys?.p256dh,
        auth: subscription.keys?.auth,
        expires_at: subscription.expirationTime ? new Date(subscription.expirationTime).toISOString() : null,
        updated_at: new Date().toISOString()
      }, {
        onConflict: 'endpoint'
      });

    // If live DB hasn't run the multi-device migration yet, fallback seamlessly to user_id conflict
    if (error && (error.message?.includes('constraint') || error.code === '42P10')) {
      const fallbackResult = await supabase
        .from('push_subscriptions')
        .upsert({
          user_id: user.id,
          endpoint: subscription.endpoint,
          p256dh: subscription.keys?.p256dh,
          auth: subscription.keys?.auth,
          expires_at: subscription.expirationTime ? new Date(subscription.expirationTime).toISOString() : null,
          updated_at: new Date().toISOString()
        }, {
          onConflict: 'user_id'
        });
      error = fallbackResult.error;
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
    const { data: subscriptions } = await supabase
      .from('push_subscriptions')
      .select('*')
      .eq('user_id', user.id);

    const activeSub = subscriptions && subscriptions.length > 0 ? subscriptions[0] : null;

    return NextResponse.json({
      enabled: Boolean(subscriptions && subscriptions.length > 0),
      subscriptionCount: subscriptions?.length || 0,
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
