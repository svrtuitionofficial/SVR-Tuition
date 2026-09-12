// Ported from globals.css (oklch → hex) + the Tailwind palette the web UI leans on.
export const palette = {
  slate: { 50: '#f8fafc', 100: '#f1f5f9', 200: '#e2e8f0', 300: '#cbd5e1', 400: '#94a3b8', 500: '#64748b', 600: '#475569', 700: '#334155', 800: '#1e293b', 900: '#0f172a', 950: '#020617' },
  blue: { 50: '#eff6ff', 100: '#dbeafe', 200: '#bfdbfe', 300: '#93c5fd', 400: '#60a5fa', 500: '#3b82f6', 600: '#2563eb', 700: '#1d4ed8', 800: '#1e40af', 900: '#1e3a8a' },
  cyan: { 50: '#ecfeff', 100: '#cffafe', 200: '#a5f3fc', 300: '#67e8f9', 400: '#22d3ee', 500: '#06b6d4', 600: '#0891b2', 700: '#0e7490', 800: '#155e75', 900: '#164e63' },
  indigo: { 50: '#eef2ff', 100: '#e0e7ff', 200: '#c7d2fe', 300: '#a5b4fc', 400: '#818cf8', 500: '#6366f1', 600: '#4f46e5', 700: '#4338ca', 800: '#3730a3', 900: '#312e81' },
  violet: { 50: '#f5f3ff', 100: '#ede9fe', 200: '#ddd6fe', 300: '#c4b5fd', 400: '#a78bfa', 500: '#8b5cf6', 600: '#7c3aed', 700: '#6d28d9' },
  emerald: { 50: '#ecfdf5', 100: '#d1fae5', 200: '#a7f3d0', 300: '#6ee7b7', 400: '#34d399', 500: '#10b981', 600: '#059669', 700: '#047857', 800: '#065f46', 900: '#064e3b' },
  green: { 50: '#f0fdf4', 100: '#dcfce7', 200: '#bbf7d0', 300: '#86efac', 400: '#4ade80', 500: '#22c55e', 600: '#16a34a', 700: '#15803d', 800: '#166534' },
  amber: { 50: '#fffbeb', 100: '#fef3c7', 200: '#fde68a', 300: '#fcd34d', 400: '#fbbf24', 500: '#f59e0b', 600: '#d97706', 700: '#b45309', 800: '#92400e', 900: '#78350f' },
  orange: { 50: '#fff7ed', 100: '#ffedd5', 200: '#fed7aa', 300: '#fdba74', 400: '#fb923c', 500: '#f97316', 600: '#ea580c', 700: '#c2410c' },
  rose: { 50: '#fff1f2', 100: '#ffe4e6', 200: '#fecdd3', 300: '#fda4af', 400: '#fb7185', 500: '#f43f5e', 600: '#e11d48', 700: '#be123c', 800: '#9f1239' },
  red: { 50: '#fef2f2', 100: '#fee2e2', 500: '#ef4444', 600: '#dc2626', 700: '#b91c1c' },
  purple: { 50: '#faf5ff', 100: '#f3e8ff', 200: '#e9d5ff', 300: '#d8b4fe', 400: '#c084fc', 500: '#a855f7', 600: '#9333ea', 700: '#7e22ce', 800: '#6b21a8' },
  pink: { 50: '#fdf2f8', 100: '#fce7f3', 500: '#ec4899', 600: '#db2777' },
  teal: { 50: '#f0fdfa', 100: '#ccfbf1', 200: '#99f6e4', 400: '#2dd4bf', 500: '#14b8a6', 600: '#0d9488' },
  white: '#ffffff',
  black: '#000000',
}

export type ThemeColors = {
  background: string
  foreground: string
  card: string
  cardBorder: string
  primary: string
  primaryForeground: string
  secondary: string
  secondaryForeground: string
  muted: string
  mutedForeground: string
  accent: string
  destructive: string
  border: string
  input: string
  inputBorder: string
  success: string
  warning: string
  info: string
  surface: string
  surfaceElevated: string
  tabBar: string
  overlay: string
  gradientPrimary: [string, string]
  gradientSidebar: [string, string]
}

export const lightColors: ThemeColors = {
  background: '#f9fafb',
  foreground: '#0f172a',
  card: '#ffffff',
  cardBorder: '#e2e8f0',
  primary: '#2563eb',
  primaryForeground: '#ffffff',
  secondary: '#ecf3f8',
  secondaryForeground: '#0f171f',
  muted: '#eaeff3',
  mutedForeground: '#64748b',
  accent: '#0891b2',
  destructive: '#dc2626',
  border: '#d7dfe5',
  input: '#ffffff',
  inputBorder: '#cbd5e1',
  success: '#059669',
  warning: '#d97706',
  info: '#0891b2',
  surface: '#f1f5f9',
  surfaceElevated: '#ffffff',
  tabBar: '#ffffff',
  overlay: 'rgba(15,23,42,0.6)',
  gradientPrimary: ['#06b6d4', '#2563eb'],
  gradientSidebar: ['#f8fafc', '#ecfeff'],
}

export const darkColors: ThemeColors = {
  background: '#0b1220',
  foreground: '#eaeff3',
  card: '#111a2b',
  cardBorder: '#1e293b',
  primary: '#3b82f6',
  primaryForeground: '#0b1220',
  secondary: '#0f1923',
  secondaryForeground: '#eaeff3',
  muted: '#172033',
  mutedForeground: '#94a3b8',
  accent: '#22d3ee',
  destructive: '#f87171',
  border: '#1f2937',
  input: '#0f172a',
  inputBorder: '#334155',
  success: '#34d399',
  warning: '#fbbf24',
  info: '#22d3ee',
  surface: '#0f172a',
  surfaceElevated: '#1e293b',
  tabBar: '#0f172a',
  overlay: 'rgba(0,0,0,0.7)',
  gradientPrimary: ['#0891b2', '#1d4ed8'],
  gradientSidebar: ['#020617', '#0f172a'],
}
