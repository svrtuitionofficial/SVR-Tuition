'use client'

import { QRCodeSVG } from 'qrcode.react'
import { useRouter } from 'next/navigation'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { createClient } from '@/lib/supabase/client'
import { Field, fieldClass, Panel, read, ResourceStatus, Status, useAction } from '@/components/workspaces/shared'
import { useResource } from '@/components/workspaces/shared'

type Factor = { id: string; uri: string; secret: string }

function CodeForm({ factorId, verified }: { factorId: string; verified: () => void }) {
  const [code, setCode] = useState('')
  const action = useAction()
  return <form className="space-y-3" onSubmit={event => {
    event.preventDefault()
    void action.run(async () => {
      await read(createClient().auth.mfa.challengeAndVerify({ factorId, code }))
      setCode('')
      verified()
    })
  }}>
    <Field label="Authenticator code"><input className={fieldClass} inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} value={code}
      onChange={event => setCode(event.target.value.replace(/\D/g, ''))} required /></Field>
    <Status message={action.message} error={action.failed} />
    <Button disabled={action.busy || code.length !== 6}>Verify code</Button>
  </form>
}

function Setup({ verified }: { verified: () => void }) {
  const [factor, setFactor] = useState<Factor | null>(null)
  const action = useAction()
  return factor ? <div className="space-y-3">
    <p>Scan this code with your authenticator app or enter the setup key there manually.</p>
    <QRCodeSVG value={factor.uri} marginSize={2} title="Authenticator setup QR code" size={180} />
    <p className="break-all font-mono text-sm">{factor.secret}</p>
    <CodeForm factorId={factor.id} verified={verified} />
  </div> : <>
    <Button disabled={action.busy} onClick={() => void action.run(async () => {
      const mfa = createClient().auth.mfa
      const factors = await read<{ all: { id: string; factor_type: string; status: string }[] }>(mfa.listFactors())
      for (const item of factors.all) {
        if (item.status === 'unverified' && item.factor_type === 'totp') await read(mfa.unenroll({ factorId: item.id }))
      }
      const result = await read<{ id: string; totp: { uri: string; secret: string } }>(mfa.enroll({
        factorType: 'totp', issuer: 'SVR Tuition', friendlyName: 'SVR Tuition authenticator',
      }))
      setFactor({ id: result.id, ...result.totp })
    })}>Set up authenticator</Button>
    <Status message={action.message} error={action.failed} />
  </>
}

function useFactors() {
  return useResource(useCallback(() => read<{ totp: { id: string; friendly_name?: string }[] }>(createClient().auth.mfa.listFactors()), []))
}

export function AdminMfaWall() {
  const router = useRouter()
  const factors = useFactors()
  const existing = factors.value?.totp[0]
  const verified = () => router.refresh()
  return <main className="mx-auto w-full max-w-lg px-4 py-8">
    <Panel title="Two-step verification">
      <ResourceStatus resource={factors} />
      {factors.value && (existing ? <>
        <p>Enter the six-digit code from your authenticator to continue to the admin workspace.</p>
        <CodeForm factorId={existing.id} verified={verified} />
      </> : <Setup verified={verified} />)}
      <SignOutButton />
    </Panel>
  </main>
}

export function AdminMfaSettings() {
  const factors = useFactors()
  const policy = useResource(useCallback(() => read<{ require_admin_mfa: boolean }>(
    createClient().from('owner_settings').select('require_admin_mfa').eq('id',1).single(),
  ), []))
  const action = useAction()
  return <Panel title="Admin two-step verification">
    <ResourceStatus resource={factors} /><ResourceStatus resource={policy} />
    {factors.value?.totp.length === 0 && <Setup verified={factors.reload} />}
    {!!factors.value?.totp.length && <p>An authenticator is set up for this account.</p>}
    {policy.value && !!factors.value?.totp.length && <label className="flex items-center gap-2">
      <input type="checkbox" checked={policy.value.require_admin_mfa} disabled={action.busy} onChange={event => {
        const required = event.target.checked
        if (!window.confirm(required ? 'Require every admin to set up an authenticator?' : 'Allow admins without an authenticator to sign in?')) return
        void action.run(async () => {
          const level = await read<{ currentLevel: string }>(createClient().auth.mfa.getAuthenticatorAssuranceLevel())
          if (level.currentLevel !== 'aal2') throw new Error('Sign in with your authenticator before updating this policy.')
          await read(createClient().from('owner_settings').update({ require_admin_mfa: required }).eq('id',1).select('id').single())
          policy.reload()
        }, 'Verification policy saved.')
      }} /> Require two-step verification for admins
    </label>}
    <Status message={action.message} error={action.failed} />
  </Panel>
}
