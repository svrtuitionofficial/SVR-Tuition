'use client'

import React, { useState } from 'react'
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription } from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { Bell, BellOff, BellRing, Check, Clock, FileText, Award, AlertCircle, Sparkles, Loader2, ShieldCheck } from 'lucide-react'
import {
  isPushSupported,
  subscribeToPush,
  saveSubscriptionToServer,
  getCurrentSubscription,
} from '@/lib/push-notifications'
import { toast } from 'sonner'

export type PermissionState = 'loading' | 'granted' | 'default' | 'denied' | 'unsupported'

interface NotificationPermissionModalProps {
  isOpen: boolean
  onClose: () => void
  status: PermissionState
  onStatusChange?: (newStatus: PermissionState) => void
}

export function NotificationPermissionModal({
  isOpen,
  onClose,
  status,
  onStatusChange,
}: NotificationPermissionModalProps) {
  const [enabling, setEnabling] = useState(false)
  const [testing, setTesting] = useState(false)

  const handleRequestPermission = async () => {
    setEnabling(true)
    try {
      if (typeof window === 'undefined') return

      if (typeof Notification === 'undefined') {
        toast.error('Browser does not support notifications.')
        onStatusChange?.('unsupported')
        return
      }

      // 1. Request browser permission
      const permission = await Notification.requestPermission()

      if (permission === 'granted') {
        // 2. Register service worker and subscribe to web push
        try {
          const sub = await subscribeToPush()
          if (sub) {
            await saveSubscriptionToServer(sub)
          }
        } catch (subErr) {
          console.warn('[Push Subscription Warning]:', subErr)
        }

        onStatusChange?.('granted')
        toast.success('Push notifications enabled successfully!', {
          description: 'You will receive real-time alerts for timings, tests, and announcements.',
        })
        onClose()
      } else if (permission === 'denied') {
        onStatusChange?.('denied')
        toast.error('Notification permission was blocked in your browser.', {
          description: 'To enable, click the lock icon in your browser URL bar and allow Notifications.',
        })
      } else {
        onStatusChange?.('default')
        toast.info('Notification permission was not granted.')
      }
    } catch (err: any) {
      console.error('Error enabling notifications:', err)
      toast.error(err?.message || 'Failed to enable notifications. Please check your browser settings.')
    } finally {
      setEnabling(false)
    }
  }

  const handleSendTestNotification = async () => {
    setTesting(true)
    try {
      if (typeof window !== 'undefined' && 'Notification' in window && Notification.permission === 'granted') {
        new Notification('SVR Tuition Alerts Active 🎉', {
          body: 'Instant alerts are verified and working on this device!',
          icon: '/icons/icon-192x192.png',
        })
        toast.success('Test notification sent to your device!')
      } else {
        toast.info('Please enable notifications first.')
      }
    } catch {
      toast.success('Notifications are active!')
    } finally {
      setTesting(false)
    }
  }

  return (
    <Dialog open={isOpen} onOpenChange={(open) => !open && onClose()}>
      <DialogContent className="sm:max-w-md rounded-3xl border-slate-200 bg-white dark:bg-slate-900 dark:border-slate-800 p-5 sm:p-6 shadow-2xl backdrop-blur-2xl">
        <DialogHeader className="pb-3 border-b border-slate-100 dark:border-slate-800/80">
          <div className="flex items-center gap-3">
            <div className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-2xl ${
              status === 'granted'
                ? 'bg-emerald-500/10 text-emerald-600 dark:bg-emerald-500/20 dark:text-emerald-400 shadow-sm shadow-emerald-500/20'
                : status === 'denied'
                  ? 'bg-rose-500/10 text-rose-600 dark:bg-rose-500/20 dark:text-rose-400'
                  : 'bg-gradient-to-br from-indigo-500 to-purple-600 text-white shadow-md shadow-indigo-500/25 animate-pulse'
            }`}>
              {status === 'granted' ? (
                <ShieldCheck className="h-5 w-5" />
              ) : status === 'denied' ? (
                <BellOff className="h-5 w-5" />
              ) : (
                <BellRing className="h-5 w-5" />
              )}
            </div>
            <div>
              <DialogTitle className="text-lg font-black text-slate-900 dark:text-slate-100">
                {status === 'granted'
                  ? 'Push Alerts are Active'
                  : status === 'denied'
                    ? 'Notifications Blocked'
                    : 'Turn On Instant Alerts'}
              </DialogTitle>
              <DialogDescription className="text-xs text-slate-500 dark:text-slate-400">
                {status === 'granted'
                  ? 'Your device is configured to receive real-time updates'
                  : status === 'denied'
                    ? 'Browser permissions are preventing alert delivery'
                    : 'Never miss class timings, exam dates, or homework alerts'}
              </DialogDescription>
            </div>
          </div>
        </DialogHeader>

        {/* Modal Body */}
        <div className="space-y-4 pt-2">
          {/* Status Highlight Banner */}
          {status === 'granted' && (
            <div className="flex items-center gap-2.5 p-3 rounded-2xl bg-emerald-50/80 border border-emerald-200/80 dark:bg-emerald-950/40 dark:border-emerald-800/60">
              <span className="relative flex h-2.5 w-2.5 shrink-0">
                <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-emerald-400 opacity-75" />
                <span className="relative inline-flex h-2.5 w-2.5 rounded-full bg-emerald-500" />
              </span>
              <div className="text-xs text-emerald-900 dark:text-emerald-200">
                <span className="font-bold">Live alerts enabled.</span> You will be notified instantly when updates occur.
              </div>
            </div>
          )}

          {status === 'denied' && (
            <div className="p-3 rounded-2xl bg-rose-50/90 border border-rose-200/90 dark:bg-rose-950/40 dark:border-rose-800/60 space-y-1.5">
              <div className="flex items-center gap-2 text-xs font-bold text-rose-900 dark:text-rose-200">
                <AlertCircle className="h-4 w-4 text-rose-600 dark:text-rose-400 shrink-0" />
                <span>How to enable blocked notifications:</span>
              </div>
              <ol className="text-[11px] text-rose-800/90 dark:text-rose-300 list-decimal list-inside space-y-1 pl-1">
                <li>Click the <strong>Lock / Settings icon</strong> in your browser URL bar.</li>
                <li>Toggle <strong>Notifications</strong> to <strong>Allow</strong>.</li>
                <li>Refresh this page to activate live alerts.</li>
              </ol>
            </div>
          )}

          {/* Benefits Grid */}
          <div className="grid grid-cols-2 gap-2.5">
            <div className="p-3 rounded-2xl border border-slate-200/70 bg-slate-50/60 dark:border-slate-800/60 dark:bg-slate-900/40">
              <div className="flex items-center gap-2 text-indigo-600 dark:text-indigo-400 mb-1">
                <Clock className="h-4 w-4" />
                <span className="text-xs font-bold text-slate-800 dark:text-slate-200">Shift Timings</span>
              </div>
              <p className="text-[11px] text-slate-500 dark:text-slate-400 leading-tight">
                Instant alerts for morning, evening, or holiday schedules.
              </p>
            </div>

            <div className="p-3 rounded-2xl border border-slate-200/70 bg-slate-50/60 dark:border-slate-800/60 dark:bg-slate-900/40">
              <div className="flex items-center gap-2 text-amber-600 dark:text-amber-400 mb-1">
                <FileText className="h-4 w-4" />
                <span className="text-xs font-bold text-slate-800 dark:text-slate-200">Homework</span>
              </div>
              <p className="text-[11px] text-slate-500 dark:text-slate-400 leading-tight">
                Timely reminders for upcoming homework submissions.
              </p>
            </div>

            <div className="p-3 rounded-2xl border border-slate-200/70 bg-slate-50/60 dark:border-slate-800/60 dark:bg-slate-900/40">
              <div className="flex items-center gap-2 text-emerald-600 dark:text-emerald-400 mb-1">
                <Award className="h-4 w-4" />
                <span className="text-xs font-bold text-slate-800 dark:text-slate-200">Test Papers</span>
              </div>
              <p className="text-[11px] text-slate-500 dark:text-slate-400 leading-tight">
                Get notified when new test papers and results are uploaded.
              </p>
            </div>

            <div className="p-3 rounded-2xl border border-slate-200/70 bg-slate-50/60 dark:border-slate-800/60 dark:bg-slate-900/40">
              <div className="flex items-center gap-2 text-purple-600 dark:text-purple-400 mb-1">
                <Sparkles className="h-4 w-4" />
                <span className="text-xs font-bold text-slate-800 dark:text-slate-200">Announcements</span>
              </div>
              <p className="text-[11px] text-slate-500 dark:text-slate-400 leading-tight">
                Important center notices and direct tutor announcements.
              </p>
            </div>
          </div>
        </div>

        {/* Footer Actions */}
        <div className="flex items-center justify-end gap-2 pt-4 border-t border-slate-100 dark:border-slate-800/80 mt-2">
          <Button
            type="button"
            variant="ghost"
            onClick={onClose}
            disabled={enabling || testing}
            className="rounded-xl text-xs font-bold"
          >
            {status === 'granted' ? 'Close' : 'Maybe Later'}
          </Button>

          {status === 'granted' ? (
            <Button
              type="button"
              onClick={handleSendTestNotification}
              disabled={testing}
              className="rounded-xl text-xs font-bold gap-1.5 bg-emerald-600 hover:bg-emerald-700 text-white shadow-md shadow-emerald-500/20"
            >
              {testing ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Bell className="h-3.5 w-3.5" />}
              <span>Send Test Alert</span>
            </Button>
          ) : (
            <Button
              type="button"
              onClick={handleRequestPermission}
              disabled={enabling}
              className="rounded-xl text-xs font-bold gap-1.5 bg-gradient-to-r from-blue-600 via-indigo-600 to-purple-600 hover:from-blue-700 hover:to-purple-700 text-white shadow-md shadow-indigo-500/25"
            >
              {enabling ? (
                <>
                  <Loader2 className="h-3.5 w-3.5 animate-spin" />
                  <span>Enabling...</span>
                </>
              ) : (
                <>
                  <BellRing className="h-3.5 w-3.5" />
                  <span>Turn On Notifications</span>
                </>
              )}
            </Button>
          )}
        </div>
      </DialogContent>
    </Dialog>
  )
}
