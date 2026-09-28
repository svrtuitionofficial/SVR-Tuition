/** Stable id the app sends for one achievement, e.g. `streak:7:2026-09-28`, `badge:quiz-master`, `goal:2026-w40`. */
export const ACHIEVEMENT_KEY = /^[a-z0-9:_-]{1,64}$/

/** Parent-facing text for one achievement. */
export function achievementMessage(studentName: string, title: string): { title: string; message: string } {
  const name = studentName.trim() || 'Your child'
  return { title: `${name} earned an achievement 🎉`, message: `${name}: ${title}. Keep encouraging them!` }
}
