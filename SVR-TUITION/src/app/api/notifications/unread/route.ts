import { NextResponse } from 'next/server';
import { createClient } from '@/lib/supabase/server';
import { addPrivateCacheHeaders } from '@/lib/api-cache';

/**
 * Lightweight unread-count endpoint used by the service worker periodic sync.
 */
export async function GET() {
  try {
    const supabase = await createClient();
    if (!supabase) {
      return addPrivateCacheHeaders(NextResponse.json({ count: 0 }, { status: 200 }));
    }

    const {
      data: { user },
    } = await supabase.auth.getUser();

    if (!user) {
      return addPrivateCacheHeaders(NextResponse.json({ count: 0 }, { status: 200 }));
    }

    const { count, error } = await supabase
      .from('notifications')
      .select('*', { count: 'exact', head: true })
      .eq('user_id', user.id)
      .eq('read', false);

    if (error) {
      console.error('Unread notifications query failed:', error);
      return addPrivateCacheHeaders(NextResponse.json({ count: 0 }, { status: 200 }));
    }

    return addPrivateCacheHeaders(NextResponse.json({ count: count || 0 }));
  } catch (error) {
    console.error('Unread notifications route error:', error);
    return addPrivateCacheHeaders(NextResponse.json({ count: 0 }, { status: 200 }));
  }
}
