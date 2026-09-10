'use client'

import React, { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Profile } from '@/types/database'
import { Eye, GraduationCap } from 'lucide-react'

export function ParentSidebarExtras() {
  const [linkedStudents, setLinkedStudents] = useState<Profile[]>([])
  const [supabase] = useState(() => createClient())

  useEffect(() => {
    async function loadLinkedStudents() {
      const { data: { user } } = await supabase.auth.getUser()
      if (user) {
        const { data: links } = await supabase
          .from('parent_student')
          .select('student_id')
          .eq('parent_id', user.id)
        
        if (links && links.length > 0) {
          const studentIds = links.map((l: { student_id: string }) => l.student_id)
          const { data: students } = await supabase
            .from('profiles')
            .select('*')
            .in('id', studentIds)
          
          if (students) {
            setLinkedStudents(students as Profile[])
          }
        }
      }
    }
    loadLinkedStudents()
  }, [supabase])

  return (
    <div className="space-y-6">
      {/* Linked Students Section */}
      {linkedStudents.length > 0 && (
        <div className="space-y-3">
          <p className="text-[10px] font-bold text-muted-foreground uppercase tracking-[0.2em] px-2">
            Linked Students
          </p>
          <div className="space-y-2">
            {linkedStudents.map(student => (
              <div 
                key={student.id} 
                className="flex items-center gap-3 p-2 rounded-xl bg-sidebar-accent/30 border border-sidebar-border/20 group hover:bg-sidebar-accent/50 transition-all duration-300"
              >
                <div className="w-8 h-8 rounded-lg bg-gradient-to-br from-blue-500/20 to-cyan-500/20 flex items-center justify-center text-blue-600 dark:text-blue-400">
                  <GraduationCap size={16} />
                </div>
                <span className="text-xs font-medium text-sidebar-foreground/80 truncate">
                  {student.full_name}
                </span>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* View-Only Notice */}
      <div className="p-3 rounded-xl bg-amber-500/5 border border-amber-500/10">
        <div className="flex items-start gap-2">
          <Eye className="w-3.5 h-3.5 text-amber-500 mt-0.5" />
          <div>
            <p className="text-[10px] font-bold text-amber-600 dark:text-amber-400 uppercase tracking-wider">
              View-Only Access
            </p>
            <p className="text-[10px] text-muted-foreground mt-1 leading-relaxed">
              Read-only access to child records. Contact admin for changes.
            </p>
          </div>
        </div>
      </div>
    </div>
  )
}
