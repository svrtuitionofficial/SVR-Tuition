/**
 * Bulk "move students to batch" planning (port of `planBatchMove` in the Flutter
 * `lib/screens/admin/components/user_manager.dart`, shared with the batch roster's add / move flows).
 */

export interface ExistingEnrollment {
  id: string
  student_id: string
  is_active: boolean
}

export interface BatchMovePlan {
  /** Target-batch enrollment row ids to reactivate. */
  reactivate: string[]
  /** Student ids needing a new enrollment row in the target. */
  insert: string[]
  /** Students already active in the target (nothing to do). */
  alreadyActive: number
}

/**
 * Split `studentIds` into target rows to reactivate, students to insert and students already active, from the
 * target's existing enrollments of those students (any state).
 */
export function planBatchMove(studentIds: string[], existingInTarget: ExistingEnrollment[]): BatchMovePlan {
  const byStudent = new Map(existingInTarget.map((r) => [r.student_id, r]))
  const reactivate: string[] = []
  const insert: string[] = []
  let alreadyActive = 0
  for (const id of new Set(studentIds)) {
    const ex = byStudent.get(id)
    if (!ex) insert.push(id)
    else if (ex.is_active) alreadyActive++
    else reactivate.push(ex.id)
  }
  return { reactivate, insert, alreadyActive }
}

/** Seats the plan needs in the target batch. */
export function seatsNeeded(plan: BatchMovePlan): number {
  return plan.reactivate.length + plan.insert.length
}
