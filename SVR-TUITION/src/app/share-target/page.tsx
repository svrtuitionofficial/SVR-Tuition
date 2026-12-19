import Link from 'next/link'
import { redirect } from 'next/navigation'
import { BookOpen, MessageCircleQuestion, MessageSquare, ArrowLeft, ExternalLink } from 'lucide-react'
import { createClient } from '@/lib/supabase/server'
import { CopySharedButton } from './CopySharedButton'

function safeHttpUrl(raw?: string): string | null {
  if (!raw) return null
  try {
    const parsed = new URL(raw)
    return parsed.protocol === 'https:' || parsed.protocol === 'http:' ? parsed.toString() : null
  } catch {
    return null
  }
}

export default async function ShareTargetPage({
  searchParams,
}: {
  searchParams: Promise<{ title?: string; text?: string; url?: string }>
}) {
  const supabase = await createClient()
  const params = await searchParams
  const title = (params.title ?? '').trim()
  const text = (params.text ?? '').trim()
  const url = safeHttpUrl(params.url?.trim())

  if (!supabase) {
    redirect('/unavailable')
  }

  const {
    data: { user },
  } = await supabase.auth.getUser()

  if (!user) {
    const next = new URLSearchParams()
    if (title) next.set('title', title)
    if (text) next.set('text', text)
    if (url) next.set('url', url)
    const target = next.toString() ? `/share-target?${next.toString()}` : '/share-target'
    redirect(`/login?redirect=${encodeURIComponent(target)}`)
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .maybeSingle()

  const role = profile?.role === 'tutor' || profile?.role === 'admin' || profile?.role === 'parent'
    ? profile.role
    : 'student'
  const base = `/${role}`
  const combinedText = [title, text, url].filter(Boolean).join('\n')

  const destinations = [
    ...(role === 'student'
      ? [{ href: `${base}/homework`, label: 'Open Homework', desc: 'Go to your assignments', icon: BookOpen }]
      : []),
    ...(role !== 'parent'
      ? [
          { href: `${base}/doubts`, label: 'Ask in Doubt Desk', desc: 'Paste the shared note or link', icon: MessageCircleQuestion },
          { href: `${base}/chat`, label: 'Open Messages', desc: 'Share with your tutor or student', icon: MessageSquare },
        ]
      : []),
  ]

  return (
    <main className="min-h-screen bg-slate-50 dark:bg-slate-950 px-4 py-10 flex items-start justify-center">
      <div className="w-full max-w-lg rounded-2xl border border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 shadow-sm p-6 space-y-5">
        <div className="flex items-center justify-between gap-3">
          <div>
            <h1 className="text-xl font-bold text-slate-900 dark:text-white">Shared with SVR Tuition</h1>
            <p className="text-sm text-slate-500 dark:text-slate-400">
              Copy this note or jump straight to where you want to use it.
            </p>
          </div>
          <Link
            href={base}
            className="inline-flex items-center gap-1.5 text-sm font-medium text-indigo-600 dark:text-indigo-400 hover:underline shrink-0"
          >
            <ArrowLeft className="w-4 h-4" />
            Home
          </Link>
        </div>

        {combinedText ? (
          <div className="rounded-xl bg-slate-50 dark:bg-slate-800/60 border border-slate-200 dark:border-slate-700 p-4 space-y-2">
            {title && <p className="font-semibold text-slate-900 dark:text-white break-words">{title}</p>}
            {text && <p className="text-sm text-slate-700 dark:text-slate-200 whitespace-pre-wrap break-words">{text}</p>}
            {url && (
              <a
                href={url}
                target="_blank"
                rel="noopener noreferrer"
                className="inline-flex items-center gap-1 text-sm text-indigo-600 dark:text-indigo-400 hover:underline break-all"
              >
                {url}
                <ExternalLink className="w-3.5 h-3.5 shrink-0" />
              </a>
            )}
            <div className="pt-2">
              <CopySharedButton value={combinedText} />
            </div>
          </div>
        ) : (
          <div className="rounded-xl border border-dashed border-slate-300 dark:border-slate-700 p-6 text-center text-sm text-slate-500 dark:text-slate-400">
            No shared text or link was received.
          </div>
        )}

        {destinations.length > 0 && (
          <div className="grid gap-2.5">
            {destinations.map(({ href, label, desc, icon: Icon }) => (
              <Link
                key={href}
                href={href}
                className="flex items-center gap-3 rounded-xl border border-slate-200 dark:border-slate-800 px-4 py-3 hover:border-indigo-400 hover:bg-indigo-50/40 dark:hover:bg-indigo-950/30 transition-colors"
              >
                <span className="w-9 h-9 rounded-lg bg-indigo-100 dark:bg-indigo-900/40 text-indigo-600 dark:text-indigo-300 flex items-center justify-center shrink-0">
                  <Icon className="w-4 h-4" />
                </span>
                <span className="min-w-0">
                  <span className="block text-sm font-semibold text-slate-900 dark:text-white">{label}</span>
                  <span className="block text-xs text-slate-500 dark:text-slate-400">{desc}</span>
                </span>
              </Link>
            ))}
          </div>
        )}
      </div>
    </main>
  )
}
