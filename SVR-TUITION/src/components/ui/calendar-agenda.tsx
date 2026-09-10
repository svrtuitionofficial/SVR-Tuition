'use client'

import { useMemo } from 'react'
import { Calendar, Download, ExternalLink } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { CalendarEventItem, downloadIcs, getGoogleCalendarLink } from '@/lib/calendar-events'
import { formatDateIST } from '@/lib/date-utils'

interface CalendarAgendaProps {
  title: string
  subtitle: string
  events: CalendarEventItem[]
  fileName: string
}

export function CalendarAgenda({ title, subtitle, events, fileName }: CalendarAgendaProps) {
  const groupedEvents = useMemo(() => {
    const groups: Record<string, CalendarEventItem[]> = {}

    events.forEach((event) => {
      const dayKey = formatDateIST(event.start)
      if (!groups[dayKey]) groups[dayKey] = []
      groups[dayKey].push(event)
    })

    return Object.entries(groups)
      .sort(([a], [b]) => new Date(a).getTime() - new Date(b).getTime())
      .map(([date, grouped]) => ({
        date,
        items: grouped.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime()),
      }))
  }, [events])

  return (
    <div className="space-y-6">
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">{title}</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">{subtitle}</p>
        </div>

        <Button
          onClick={() => downloadIcs(events, fileName)}
          disabled={events.length === 0}
          variant="outline"
        >
          <Download className="w-4 h-4 mr-2" />
          Download All (.ics)
        </Button>
      </div>

      {events.length === 0 ? (
        <Card>
          <CardContent className="py-12 text-center">
            <Calendar className="w-12 h-12 text-gray-400 mx-auto mb-4" />
            <p className="text-gray-500">No upcoming events to display</p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-4">
          {groupedEvents.map((group) => (
            <Card key={group.date}>
              <CardHeader className="pb-3">
                <CardTitle className="text-lg">
                  {new Date(group.date).toLocaleDateString('en-IN', {
                    weekday: 'long',
                    day: 'numeric',
                    month: 'long',
                    year: 'numeric',
                  })}
                </CardTitle>
              </CardHeader>
              <CardContent className="space-y-3">
                {group.items.map((event) => (
                  <div
                    key={event.id}
                    className="p-4 rounded-xl border bg-card/60 flex flex-col lg:flex-row lg:items-center justify-between gap-3"
                  >
                    <div>
                      <p className="font-semibold text-gray-900 dark:text-white">{event.title}</p>
                      <p className="text-sm text-muted-foreground mt-1">
                        {new Date(event.start).toLocaleTimeString('en-IN', {
                          hour: '2-digit',
                          minute: '2-digit',
                          hour12: true,
                        })}
                        {' - '}
                        {new Date(event.end || event.start).toLocaleTimeString('en-IN', {
                          hour: '2-digit',
                          minute: '2-digit',
                          hour12: true,
                        })}
                        {event.category ? ` • ${event.category}` : ''}
                      </p>
                      {event.description && (
                        <p className="text-sm text-muted-foreground mt-1">{event.description}</p>
                      )}
                    </div>

                    <div className="flex items-center gap-2">
                      <Button
                        size="sm"
                        variant="outline"
                        onClick={() => downloadIcs([event], `${fileName}-${event.id}`)}
                      >
                        <Download className="w-4 h-4 mr-1" />
                        ICS
                      </Button>
                      <a
                        href={getGoogleCalendarLink(event)}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="inline-flex items-center gap-1 px-3 py-2 rounded-md text-sm border hover:bg-muted"
                      >
                        <ExternalLink className="w-4 h-4" />
                        Google
                      </a>
                    </div>
                  </div>
                ))}
              </CardContent>
            </Card>
          ))}
        </div>
      )}
    </div>
  )
}
