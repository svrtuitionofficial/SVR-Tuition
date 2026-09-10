import { describe, expect, it } from 'vitest'
import {
  addMinutes,
  buildBatchScheduleEvents,
  buildDailyTuitionTimingEvents,
  buildIcs,
  combineDateAndTime
} from '@/lib/calendar-events'

describe('calendar-events', () => {
  it('combines date with provided time', () => {
    const iso = combineDateAndTime('2026-04-10', '14:30')
    const date = new Date(iso)

    expect(date.getHours()).toBe(14)
    expect(date.getMinutes()).toBe(30)
  })

  it('adds minutes to an ISO date', () => {
    const start = '2026-04-10T10:00:00.000Z'
    const end = addMinutes(start, 90)

    expect(new Date(end).getTime()).toBe(new Date(start).getTime() + 90 * 60 * 1000)
  })

  it('builds valid ICS output with events', () => {
    const content = buildIcs([
      {
        id: 'evt-1',
        title: 'Math Test',
        start: '2026-04-10T10:00:00.000Z',
        end: '2026-04-10T11:00:00.000Z',
      },
    ])

    expect(content).toContain('BEGIN:VCALENDAR')
    expect(content).toContain('BEGIN:VEVENT')
    expect(content).toContain('SUMMARY:Math Test')
    expect(content).toContain('END:VCALENDAR')
  })

  it('creates recurring batch schedule events', () => {
    const events = buildBatchScheduleEvents(
      [
        {
          id: 'batch-1',
          name: 'Grade 10 Math',
          subject: 'Math',
          schedule: {
            days: ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'],
            time: '16:00-17:30',
          },
        },
      ],
      {
        daysAhead: 3,
      }
    )

    expect(events.length).toBeGreaterThan(0)
    expect(events[0].title).toBe('Grade 10 Math Class')
    expect(events[0].category).toBe('Class')
  })

  it('builds daily tuition timing events for morning and evening', () => {
    const events = buildDailyTuitionTimingEvents([
      {
        id: 't-1',
        date: '2026-08-29',
        morning_start_time: '06:00',
        morning_end_time: '08:00',
        morning_active: true,
        morning_notes: 'Maths Formula Test',
        evening_start_time: '17:30',
        evening_end_time: '20:30',
        evening_active: true,
        evening_notes: 'Physics numericals',
        batch_name: 'Class 10'
      },
      {
        id: 't-2',
        date: '2026-08-30',
        is_holiday: true,
        holiday_reason: 'Sunday Off',
      }
    ])

    expect(events.length).toBe(3) // 1 morning + 1 evening + 1 holiday
    expect(events[0].title).toContain('Morning Tuition')
    expect(events[0].description).toBe('Maths Formula Test')
    expect(events[1].title).toContain('Evening Tuition')
    expect(events[2].title).toContain('Holiday')
  })
})
