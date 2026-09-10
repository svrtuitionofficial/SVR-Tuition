import { NextRequest, NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { validateMessage } from '@/lib/chat-discipline'
import { sendPushToUsers } from '@/lib/send-push'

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
    const { receiver_id, text, attachment_url, attachment_name, batch_id } = body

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

    // Insert message
    const { data, error } = await supabase
      .from('messages')
      .insert({
        sender_id: user.id,
        receiver_id: receiver_id || user.id, // For batch messages, receiver could be null or self. RLS allows sender=auth.uid()
        ...(batch_id ? { batch_id: batch_id } : {}),
        text: text ? validateMessage(text).sanitizedText : null,
        attachment_url: attachment_url || null,
        attachment_name: attachment_name || null,
      })
      .select()
      .single()

    if (error) {
      // Postgres triggering exceptions for time constraints will be caught here
      return NextResponse.json({ error: error.message }, { status: 403 })
    }

    // Push to the receiver (1:1 chats only). Never fails the send.
    if (receiver_id && receiver_id !== user.id) {
      try {
        const { data: sender } = await supabase.from('profiles').select('full_name, role').eq('id', user.id).single()
        const preview = data?.text ? String(data.text).slice(0, 120) : attachment_name ? `📎 ${attachment_name}` : 'Sent an attachment'
        await sendPushToUsers([receiver_id], {
          title: sender?.full_name || 'New message',
          body: preview,
          url: sender?.role === 'student' ? '/tutor/chat' : '/student/chat',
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
