'use client'

import { useState } from 'react'
import { exportData, ExportType } from '@/lib/csv-export'
import { Button } from '@/components/ui/button'
import {
  Download,
  FileSpreadsheet,
  Users,
  GraduationCap,
  Calendar,
  CreditCard,
  FileText,
  BarChart3,
  CheckCircle,
} from 'lucide-react'
import { toast } from 'sonner'

const EXPORT_TYPES: {
  type: ExportType
  label: string
  description: string
  icon: React.ElementType
  color: string
}[] = [
  {
    type: 'students',
    label: 'Students',
    description: 'All students with batch info',
    icon: Users,
    color: 'from-blue-500 to-blue-600',
  },
  {
    type: 'tutors',
    label: 'Tutors',
    description: 'All tutors with batch assignments',
    icon: GraduationCap,
    color: 'from-emerald-500 to-emerald-600',
  },
  {
    type: 'attendance',
    label: 'Attendance',
    description: 'Full attendance records',
    icon: Calendar,
    color: 'from-green-500 to-teal-600',
  },
  {
    type: 'payments',
    label: 'Payments',
    description: 'All fee payment records',
    icon: CreditCard,
    color: 'from-amber-500 to-orange-600',
  },
  {
    type: 'marks',
    label: 'Results',
    description: 'Exam scores and percentages',
    icon: FileText,
    color: 'from-indigo-500 to-indigo-600',
  },
  {
    type: 'analytics',
    label: 'Analytics',
    description: 'Daily performance metrics',
    icon: BarChart3,
    color: 'from-blue-500 to-indigo-600',
  },
]

export default function ExportDataPage() {
  const [exporting, setExporting] = useState<ExportType | null>(null)
  const [exported, setExported] = useState<Set<ExportType>>(new Set())

  async function handleExport(type: ExportType) {
    setExporting(type)
    try {
      await exportData(type)
      setExported(prev => new Set(prev).add(type))
      toast.success(`${type.charAt(0).toUpperCase() + type.slice(1)} exported successfully`)
    } catch (error) {
      console.error('Export error:', error)
      toast.error('Export failed. Please try again.')
    } finally {
      setExporting(null)
    }
  }

  async function handleExportAll() {
    for (const { type } of EXPORT_TYPES) {
      setExporting(type)
      try {
        await exportData(type)
        setExported(prev => new Set(prev).add(type))
        await new Promise(r => setTimeout(r, 600))
      } catch {
        toast.error(`Failed to export ${type}`)
      }
    }
    setExporting(null)
    toast.success('All data exported')
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-foreground flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-green-500/20 to-emerald-500/20">
              <FileSpreadsheet className="w-8 h-8 text-green-600 dark:text-green-400" />
            </div>
            Export Data
          </h1>
          <p className="text-muted-foreground mt-1">Download your data as CSV — open in Excel or Google Sheets</p>
        </div>
        <Button
          type="button"
          size="lg"
          onClick={handleExportAll}
          disabled={exporting !== null}
          className="gap-2 bg-gradient-to-r from-green-600 to-emerald-600 text-white hover:from-green-700 hover:to-emerald-700 shadow-none"
        >
          <Download className="w-4 h-4" />
          Export All
        </Button>
      </div>

      {/* Export Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
        {EXPORT_TYPES.map(({ type, label, description, icon: Icon, color }) => {
          const isRunning = exporting === type
          const isDone = exported.has(type) && exporting !== type
          return (
            <Button
              key={type}
              type="button"
              variant="ghost"
              onClick={() => handleExport(type)}
              disabled={exporting !== null}
              className="h-auto w-full flex-col items-stretch justify-start gap-0 p-6 rounded-2xl bg-card border border-border/60 hover:border-border hover:bg-card/80 text-left shadow-sm group"
            >
              <div className="flex items-start justify-between mb-4">
                <div className={`p-3 rounded-xl bg-gradient-to-br ${color}`}>
                  <Icon className="w-6 h-6 text-white" />
                </div>
                {isDone && (
                  <CheckCircle className="w-5 h-5 text-green-400" />
                )}
              </div>
              <h3 className="font-semibold text-foreground text-lg">{label}</h3>
              <p className="text-muted-foreground text-sm mt-1">{description}</p>
              <div className="flex items-center gap-2 mt-4">
                {isRunning ? (
                  <span className="text-sm text-blue-400 flex items-center gap-1.5">
                    <span className="w-3 h-3 rounded-full border-2 border-blue-400 border-t-transparent animate-spin" />
                    Exporting…
                  </span>
                ) : isDone ? (
                  <span className="text-sm text-green-400">Downloaded</span>
                ) : (
                  <span className="text-sm text-muted-foreground group-hover:text-foreground flex items-center gap-1 transition-colors">
                    <Download className="w-3.5 h-3.5" />
                    Download CSV
                  </span>
                )}
              </div>
            </Button>
          )
        })}
      </div>

    </div>
  )
}
