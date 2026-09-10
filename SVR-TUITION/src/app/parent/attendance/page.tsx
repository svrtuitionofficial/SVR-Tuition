'use client'

import { useState, useEffect } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Profile, Attendance } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { getStartOfMonthIST, getEndOfMonthIST } from '@/lib/date-utils'
import { Button } from '@/components/ui/button'
import { SelectField } from '@/components/ui/select-field'
import { 
  Calendar, 
  CheckCircle, 
  XCircle, 
  Clock,
  ChevronLeft,
  ChevronRight,
  Eye
} from 'lucide-react'

export default function ParentAttendancePage() {
  const [students, setStudents] = useState<Profile[]>([])
  const [selectedStudent, setSelectedStudent] = useState<string | null>(null)
  const [attendance, setAttendance] = useState<(Attendance & { batch?: { name: string } })[]>([])
  const [loading, setLoading] = useState(true)
  const [currentMonth, setCurrentMonth] = useState(new Date())
  const [parentId, setParentId] = useState<string | null>(null)
  const supabase = createClient()

  useEffect(() => {
    loadStudents()
  }, [])

  useEffect(() => {
    if (selectedStudent) {
      loadAttendance()
    }
  }, [selectedStudent, currentMonth])

  async function loadStudents() {
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) return

      setParentId(user.id)
      const cacheKey = `offline:parent-students:${user.id}`
      const cached = await readOfflineCache<Profile[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudents(cached)
        if (!selectedStudent) {
          setSelectedStudent(cached[0].id)
        }
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const { data: links } = await supabase
        .from('parent_student')
        .select('student_id')
        .eq('parent_id', user.id)

      if (!links || links.length === 0) {
        setLoading(false)
        return
      }

      const studentIds = links.map((l: { student_id: string }) => l.student_id)
      const { data: studentProfiles } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      if (studentProfiles) {
        setStudents(studentProfiles as Profile[])
        if (studentProfiles.length > 0) {
          setSelectedStudent(studentProfiles[0].id)
        }
        await writeOfflineCache(cacheKey, studentProfiles as Profile[], 30 * 60 * 1000)
      }
    } catch (error) {
      console.error('Error loading students:', error)
    } finally {
      setLoading(false)
    }
  }

  async function loadAttendance() {
    if (!selectedStudent) return

    const monthKey = `${currentMonth.getFullYear()}-${String(currentMonth.getMonth() + 1).padStart(2, '0')}`
    const cacheKey = parentId
      ? `offline:parent-attendance:${parentId}:${selectedStudent}:${monthKey}`
      : null
    if (cacheKey) {
      const cached = await readOfflineCache<(Attendance & { batch?: { name: string } })[]>(cacheKey)
      if (cached && cached.length > 0) {
        setAttendance(cached)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }
    }

    const startOfMonthIso = getStartOfMonthIST(currentMonth)
    const endOfMonthIso = getEndOfMonthIST(currentMonth)

    const { data } = await supabase
      .from('attendance')
      .select('*, batch:batches(name)')
      .eq('student_id', selectedStudent)
      .gte('date', startOfMonthIso)
      .lte('date', endOfMonthIso)
      .order('date', { ascending: true })

    if (data) {
      const nextAttendance = data as (Attendance & { batch?: { name: string } })[]
      setAttendance(nextAttendance)
      if (cacheKey) {
        await writeOfflineCache(cacheKey, nextAttendance, 20 * 60 * 1000)
      }
    }
  }

  function getDaysInMonth() {
    const year = currentMonth.getFullYear()
    const month = currentMonth.getMonth()
    const daysInMonth = new Date(year, month + 1, 0).getDate()
    const firstDayOfMonth = new Date(year, month, 1).getDay()
    
    const days = []
    
    // Add empty slots for days before the first day of the month
    for (let i = 0; i < firstDayOfMonth; i++) {
      days.push(null)
    }
    
    // Add all days of the month
    for (let day = 1; day <= daysInMonth; day++) {
      const dateStr = `${year}-${String(month + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`
      const dayAttendance = attendance.filter(a => a.date === dateStr)
      days.push({ day, date: dateStr, attendance: dayAttendance })
    }
    
    return days
  }

  function getStatusIcon(status: string) {
    switch (status) {
      case 'present':
        return <CheckCircle className="w-4 h-4 text-green-400" />
      case 'absent':
        return <XCircle className="w-4 h-4 text-red-400" />
      case 'late':
        return <Clock className="w-4 h-4 text-amber-400" />
      default:
        return null
    }
  }

  function getStatusColor(status: string) {
    switch (status) {
      case 'present':
        return 'bg-green-500/20 border-green-500/30'
      case 'absent':
        return 'bg-red-500/20 border-red-500/30'
      case 'late':
        return 'bg-amber-500/20 border-amber-500/30'
      default:
        return 'bg-slate-800/50 border-slate-700/50'
    }
  }

  const presentDays = attendance.filter(a => a.status === 'present').length
  const absentDays = attendance.filter(a => a.status === 'absent').length
  const lateDays = attendance.filter(a => a.status === 'late').length
  const totalDays = attendance.length
  const attendanceRate = totalDays > 0 ? (presentDays / totalDays) * 100 : 0

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="animate-spin rounded-full h-12 w-12 border-t-2 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  if (students.length === 0) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="text-center">
          <Eye className="w-16 h-16 text-slate-600 mx-auto mb-4" />
          <h2 className="text-2xl font-bold text-white mb-2">No Students Linked</h2>
          <p className="text-slate-400">Contact the administrator to link your account.</p>
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-white flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-green-400/20 to-emerald-500/20">
              <Calendar className="w-8 h-8 text-green-400" />
            </div>
            Attendance Records
          </h1>
          <p className="text-slate-400 mt-1">View your child&apos;s attendance history</p>
        </div>

        {students.length > 1 && (
          <SelectField
            value={selectedStudent || ''}
            onChange={(e) => setSelectedStudent(e.target.value)}
            className="w-full sm:w-auto bg-slate-800/50 border-slate-700 text-white focus-visible:ring-amber-500"
          >
            {students.map(s => (
              <option key={s.id} value={s.id}>{s.full_name}</option>
            ))}
          </SelectField>
        )}
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <div className="p-4 rounded-xl bg-green-500/10 border border-green-500/20">
          <div className="flex items-center gap-2 mb-2">
            <CheckCircle className="w-5 h-5 text-green-400" />
            <span className="text-sm text-slate-400">Present</span>
          </div>
          <p className="text-2xl font-bold text-green-400">{presentDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-red-500/10 border border-red-500/20">
          <div className="flex items-center gap-2 mb-2">
            <XCircle className="w-5 h-5 text-red-400" />
            <span className="text-sm text-slate-400">Absent</span>
          </div>
          <p className="text-2xl font-bold text-red-400">{absentDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20">
          <div className="flex items-center gap-2 mb-2">
            <Clock className="w-5 h-5 text-amber-400" />
            <span className="text-sm text-slate-400">Late</span>
          </div>
          <p className="text-2xl font-bold text-amber-400">{lateDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-blue-500/10 border border-blue-500/20">
          <div className="flex items-center gap-2 mb-2">
            <Calendar className="w-5 h-5 text-blue-400" />
            <span className="text-sm text-slate-400">Rate</span>
          </div>
          <p className="text-2xl font-bold text-blue-400">{attendanceRate.toFixed(1)}%</p>
        </div>
      </div>

      {/* Calendar */}
      <div className="p-6 rounded-2xl bg-slate-800/50 border border-slate-700/50 backdrop-blur-sm">
        {/* Month Navigation */}
        <div className="flex items-center justify-between mb-6">
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            onClick={() => setCurrentMonth(new Date(currentMonth.getFullYear(), currentMonth.getMonth() - 1))}
            className="text-slate-400 hover:text-slate-200 hover:bg-slate-700/50"
          >
            <ChevronLeft className="w-5 h-5" />
          </Button>
          <h2 className="text-xl font-semibold text-white">
            {currentMonth.toLocaleDateString('en-IN', { month: 'long', year: 'numeric' })}
          </h2>
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            onClick={() => setCurrentMonth(new Date(currentMonth.getFullYear(), currentMonth.getMonth() + 1))}
            className="text-slate-400 hover:text-slate-200 hover:bg-slate-700/50"
          >
            <ChevronRight className="w-5 h-5" />
          </Button>
        </div>

        {/* Day Headers */}
        <div className="grid grid-cols-7 gap-2 mb-2">
          {['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map(day => (
            <div key={day} className="text-center text-sm font-medium text-slate-400 py-2">
              {day}
            </div>
          ))}
        </div>

        {/* Calendar Grid */}
        <div className="grid grid-cols-7 gap-2">
          {getDaysInMonth().map((dayData, index) => (
            <div
              key={index}
              className={`aspect-square p-2 rounded-xl border transition-colors ${
                dayData 
                  ? dayData.attendance.length > 0
                    ? getStatusColor(dayData.attendance[0].status)
                    : 'bg-slate-900/50 border-slate-700/50'
                  : 'bg-transparent border-transparent'
              }`}
            >
              {dayData && (
                <div className="h-full flex flex-col items-center justify-center">
                  <span className="text-sm text-slate-300">{dayData.day}</span>
                  {dayData.attendance.length > 0 && (
                    <div className="mt-1">
                      {getStatusIcon(dayData.attendance[0].status)}
                    </div>
                  )}
                </div>
              )}
            </div>
          ))}
        </div>

        {/* Legend */}
        <div className="flex items-center justify-center gap-6 mt-6 pt-6 border-t border-slate-700/50">
          <div className="flex items-center gap-2">
            <CheckCircle className="w-4 h-4 text-green-400" />
            <span className="text-sm text-slate-400">Present</span>
          </div>
          <div className="flex items-center gap-2">
            <XCircle className="w-4 h-4 text-red-400" />
            <span className="text-sm text-slate-400">Absent</span>
          </div>
          <div className="flex items-center gap-2">
            <Clock className="w-4 h-4 text-amber-400" />
            <span className="text-sm text-slate-400">Late</span>
          </div>
        </div>
      </div>

      {/* Read-Only Notice */}
      <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20 flex items-center gap-3">
        <Eye className="w-5 h-5 text-amber-400" />
        <p className="text-sm text-slate-400">
          This is a read-only view. Contact the tuition center for any attendance corrections.
        </p>
      </div>
    </div>
  )
}
