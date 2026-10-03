/**
 * Shared homework pending/overdue rule (port of `screens/student/homework/homework_shared.dart`).
 * The dashboard tile counts pending + overdue, same as the Homework list.
 */

/** Overdue: unsubmitted and past its due date — study topics included. */
export function isHomeworkOverdue(submitted: boolean, dueDate: string | null | undefined, todayIso: string): boolean {
  return !submitted && Boolean(dueDate) && (dueDate as string) < todayIso
}

/** Pending: unsubmitted, not yet past due (or undated). */
export function isHomeworkPending(submitted: boolean, dueDate: string | null | undefined, todayIso: string): boolean {
  return !submitted && !isHomeworkOverdue(submitted, dueDate, todayIso)
}
