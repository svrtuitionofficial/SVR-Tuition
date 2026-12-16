import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { validateMessage } from '@/lib/chat-discipline'
import { sendPushToUsers } from '@/lib/send-push'
import { sanitizeUUID } from '@/lib/sanitize'

export async function POST(req: NextRequest) {
  try {
    const supabase = await createClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Supabase configuration is missing' }, { status: 500 })
    }

    const { data: { user } } = await supabase.auth.getUser()
    
    if (!user) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const body = await req.json()
    const { receiver_id, text, attachment_url, attachment_name, batch_id, reply_to_id } = body

    if (!receiver_id && !batch_id) {
      return NextResponse.json({ error: 'Missing receiver or batch ID' }, { status: 400 })
    }

    // Validate and sanitize the message text
    if (text) {
      const validation = validateMessage(text)
      if (!validation.valid) {
        return NextResponse.json({ error: validation.error }, { status: 400 })
      }
    }

    // Quoted reply (1:1 only): the target must be a message between these same two people.
    let replyToId: string | null = null
    if (reply_to_id) {
      replyToId = sanitizeUUID(reply_to_id)
      if (!replyToId || batch_id || !receiver_id) {
        return NextResponse.json({ error: 'Invalid reply target' }, { status: 400 })
      }
      const { data: target } = await supabase.from('messages').select('sender_id, receiver_id').eq('id', replyToId).maybeSingle()
      const pair = (a: string, b: string) => [a, b].sort().join(':')
      if (!target || pair(target.sender_id, target.receiver_id) !== pair(user.id, receiver_id)) {
        return NextResponse.json({ error: 'Invalid reply target' }, { status: 400 })
      }
    }

    // Insert message
    const insert = (withReply: boolean) =>
      supabase
        .from('messages')
        .insert({
          sender_id: user.id,
          receiver_id: receiver_id || user.id, // For batch messages, receiver could be null or self. RLS allows sender=auth.uid()
          ...(batch_id ? { batch_id: batch_id } : {}),
          text: text ? validateMessage(text).sanitizedText : null,
          attachment_url: attachment_url || null,
          attachment_name: attachment_name || null,
          ...(withReply && replyToId ? { reply_to_id: replyToId } : {}),
        })
        .select()
        .single()

    let result = await insert(true)
    // reply_to_id column not migrated yet (20260928_chat_reply_to.sql): send without the quote instead of failing.
    if (result.error && replyToId && /reply_to_id/i.test(result.error.message)) result = await insert(false)
    const { data, error } = result

    if (error) {
      // Postgres triggering exceptions for time constraints will be caught here
      return NextResponse.json({ error: error.message }, { status: 403 })
    }

    // Push to the receiver (1:1 chats only). Never fails the send.
    if (receiver_id && receiver_id !== user.id) {
      try {
        const [{ data: sender }, { data: receiver }] = await Promise.all([
          supabase.from('profiles').select('full_name, role').eq('id', user.id).single(),
          supabase.from('profiles').select('role').eq('id', receiver_id).maybeSingle(),
        ])
        const preview = data?.text ? String(data.text).slice(0, 120) : attachment_name ? `📎 ${attachment_name}` : 'Sent an attachment'
        const targetUrl =
          sender?.role === 'student'
            ? (receiver?.role === 'admin' ? `/admin/chat/${user.id}` : `/tutor/chat/${user.id}`)
            : `/student/chat/${user.id}`
        await sendPushToUsers([receiver_id], {
          title: sender?.full_name || 'New message',
          body: preview,
          // Per-peer deep link: `/tutor/chat/<studentId>` / `/admin/chat/<studentId>` / `/student/chat/<tutorId>`.
          url: targetUrl,
          tag: `chat-${user.id}`,
        })
      } catch (pushErr) {
        console.error('Chat push failed:', pushErr)
      }
    }

    return NextResponse.json({ data })
  } catch (error: any) {
    return NextResponse.json({ error: 'Internal Server Error' }, { status: 500 })
  }
}
