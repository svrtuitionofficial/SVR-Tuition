/**
 * Parses a score input string which can be a plain number or a fraction.
 * If a fraction is provided (e.g., "46/60"), it calculates the percentage out of 100.
 * 
 * @param input The raw input string from the user
 * @returns The calculated numeric score (percentage) or null if invalid
 */
export function parseScoreExpression(input: string): number | null {
  const trimmed = input.trim()
  if (!trimmed) return null

  // Handle fraction like 46/60
  if (trimmed.includes('/')) {
    const parts = trimmed.split('/')
    if (parts.length === 2) {
      const num = parseFloat(parts[0])
      const den = parseFloat(parts[1])
      if (!isNaN(num) && !isNaN(den) && den !== 0) {
        return Math.round((num / den) * 100)
      }
    }
    return null
  }

  // Handle normal number
  const parsed = parseInt(trimmed, 10)
  return isNaN(parsed) ? null : parsed
}
