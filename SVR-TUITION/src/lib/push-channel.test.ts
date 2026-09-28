import { describe, expect, it } from 'vitest'
import { pushChannelId } from '@/lib/send-push'

describe('pushChannelId', () => {
  it('maps pushes to the app-created Android channels', () => {
    expect(pushChannelId({ title: 't', body: 'b', url: '/parent/attendance' })).toBe('attendance')
    expect(pushChannelId({ title: 't', body: 'b', data: { type: 'late_arrival' } })).toBe('attendance')
    expect(pushChannelId({ title: 't', body: 'b', url: '/student/chat/abc' })).toBe('chat')
    expect(pushChannelId({ title: 't', body: 'b', tag: 'fee_reminder' })).toBe('fees')
    expect(pushChannelId({ title: 't', body: 'b', url: '/student/homework/1/view' })).toBe('academic')
    expect(pushChannelId({ title: 't', body: 'b', data: { type: 'announcement' } })).toBe('announcements')
    expect(pushChannelId({ title: 't', body: 'b' })).toBe('default')
    expect(pushChannelId({ title: 't', body: 'b', data: { type: 'template' } })).toBe('default')
  })
})
