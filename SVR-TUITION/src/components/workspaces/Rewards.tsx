'use client'

import Link from 'next/link'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { FamilyWorkspace } from './Learning'
import { batches, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, rowClass, Status, useAction, useResource, Workspace } from './shared'

type Item = { id: string; name: string; description: string | null; cost_points: number; stock: number | null; is_active: boolean }
type Request = { id: string; student_id: string; item_name: string; cost_points: number; status: string }
type Challenge = { id: string; title: string; description: string; target: number; progress: number; bonus_points: number; is_active?: boolean }
type Overview = { balance: number; current_streak: number; longest_streak: number; week_earned: number; freeze_tokens: number; days: { day: string; frozen: boolean }[] }
type Entry = { id: string; reason: string; points: number; note: string | null; created_at: string }
type Leader = { rank: number; student_id: string; full_name: string; points: number }

const db = createClient

export function Rewards({ role }: { role: 'student' | 'parent' }) {
  return <FamilyWorkspace title="Streaks & Rewards" role={role}>{id => <RewardDetails key={id} student={id} role={role} />}</FamilyWorkspace>
}

function RewardDetails({ role, student }: { role: 'student' | 'parent'; student: string }) {
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    const [overview, challenges, items, requests, points, referral] = await Promise.all([
      read<Overview>(client.rpc('rewards_overview', { p_student: student })),
      read<Challenge[]>(client.rpc('my_challenges', { p_student: student })),
      read<Item[]>(client.from('reward_items').select('*').eq('is_active', true).order('cost_points')),
      read<Request[]>(client.from('reward_redemptions').select('id,student_id,item_name,cost_points,status').eq('student_id', student).order('created_at', { ascending: false }).limit(40)),
      read<Entry[]>(client.from('points_ledger').select('id,reason,points,note,created_at').eq('student_id', student).order('created_at', { ascending: false }).limit(30)),
      read<{ code: string; uses: number; points: number }>(client.rpc('my_referral_code')),
    ])
    return { overview, challenges, items, requests, points, referral }
  }, [student]))
  const boardBatches = useResource(useCallback(() => role === 'student' ? batches('student') : Promise.resolve([]), [role]))
  const [boardBatch, setBoardBatch] = useState('')
  const [encouragement, setEncouragement] = useState('')
  const leaders = useResource(useCallback(() => boardBatch ? read<Leader[]>(
    db().rpc('points_leaderboard', { p_batch: boardBatch, p_days: 7, p_limit: 25 }),
  ) : Promise.resolve([]), [boardBatch]))
  const rows = data.value
  if (!rows) return <ResourceStatus resource={data} />
  return <>
    <Status message={action.message} error={action.failed} />
    <Panel title="Points and study streak">
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        <p><strong>{rows.overview.balance}</strong> points</p><p><strong>{rows.overview.current_streak}</strong> day streak</p>
        <p><strong>{rows.overview.longest_streak}</strong> day best</p><p><strong>{rows.overview.freeze_tokens}</strong> streak freezes</p>
      </div>
      <p className="text-sm text-muted-foreground">{rows.overview.week_earned} points earned this week</p>
      <div className={rowClass}>{rows.overview.days.map(day => <span key={day.day} className="rounded-lg bg-muted px-2 py-1 text-xs" title={day.frozen ? 'Streak freeze' : 'Active day'}>{day.day.slice(5)}{day.frozen ? ' · Freeze' : ''}</span>)}</div>
    </Panel>
    <Panel title="Weekly challenges">
      {!rows.challenges.length && <Status message="No active challenges this week." />}
      {rows.challenges.map(challenge => <div key={challenge.id}>
        <p className="font-medium">{challenge.title}</p>
        <p className="text-sm text-muted-foreground">{challenge.description} · {challenge.progress}/{challenge.target} · {challenge.bonus_points} bonus points</p>
        <progress className="h-2 w-full accent-indigo-600" aria-label={challenge.title} value={Math.min(challenge.progress, challenge.target)} max={challenge.target} />
      </div>)}
    </Panel>
    <Panel title="Rewards store">
      {!rows.items.length && <Status message="No rewards are currently available." />}
      {rows.items.map(item => <div className="flex flex-wrap items-center justify-between gap-3 border-b pb-2" key={item.id}>
        <div><p className="font-medium">{item.name} · {item.cost_points} points</p><p className="text-sm text-muted-foreground">{item.description}{item.stock !== null && ` · ${item.stock} available`}</p></div>
        {role === 'student' && <Button disabled={action.busy || rows.overview.balance < item.cost_points || item.stock === 0} onClick={() => {
          if (window.confirm(`Redeem ${item.name} for ${item.cost_points} points?`)) void action.run(async () => {
            await read(db().rpc('redeem_reward', { p_item: item.id })); data.reload()
          }, 'Reward requested.')
        }}>Redeem</Button>}
      </div>)}
    </Panel>
    <Panel title="Reward requests">
      {!rows.requests.length && <Status message="No reward requests yet." />}
      {rows.requests.map(item => <div key={item.id} className={rowClass}>
        <span>{item.item_name} · {item.cost_points} points · {item.status}</span>
        {role === 'student' && item.status === 'requested' && <Button size="sm" variant="outline" disabled={action.busy} onClick={() =>
          void action.run(async () => { await read(db().rpc('decide_redemption', { p_id: item.id, p_action: 'cancel' })); data.reload() }, 'Request cancelled.')
        }>Cancel request</Button>}
      </div>)}
    </Panel>
    <Panel title="Points history">
      {!rows.points.length && <Status message="Points earned will appear here." />}
      {rows.points.map(entry => <p key={entry.id} className="border-b pb-2 text-sm">{entry.points > 0 ? '+' : ''}{entry.points} · {entry.note || entry.reason.replaceAll('_', ' ')} · {dateTime(entry.created_at)}</p>)}
    </Panel>
    {!!rows.referral?.code && <Panel title="Refer a family">
      <p>Code <strong>{rows.referral.code}</strong> · {rows.referral.uses} referrals · {rows.referral.points} points</p>
      <Button asChild variant="outline"><Link href={`/enquire?ref=${encodeURIComponent(rows.referral.code)}`}>Open referral link</Link></Button>
    </Panel>}
    {role === 'parent' && <Panel title="Send encouragement">
      <form className="space-y-3" onSubmit={event => {
        event.preventDefault()
        void action.run(async () => {
          await read(db().rpc('send_encouragement', { p_student: student, p_message: encouragement.trim() })); setEncouragement('')
        }, 'Encouragement sent.')
      }}>
        <Field label="Message"><textarea className={fieldClass} maxLength={200} required value={encouragement} onChange={event => setEncouragement(event.target.value)} /></Field>
        <Button disabled={action.busy || !encouragement.trim()}>Send encouragement</Button>
      </form>
    </Panel>}
    {role === 'student' && <Panel title="Weekly batch leaderboard">
      <Picker label="Batch" options={boardBatches.value ?? []} value={boardBatch} onChange={setBoardBatch} />
      <ResourceStatus resource={boardBatches} /><ResourceStatus resource={leaders} />
      {!!boardBatch && leaders.value?.length === 0 && <Status message="No points earned in this batch yet." />}
      {leaders.value?.map(leader => <p key={leader.student_id}>#{leader.rank} · {leader.full_name} · {leader.points} points</p>)}
    </Panel>}
  </>
}

export function RewardsAdmin() {
  const [item, setItem] = useState<Item | null>(null)
  const [batch, setBatch] = useState('')
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = db()
    const [items, requests, challenges, available] = await Promise.all([
      read<Item[]>(client.from('reward_items').select('*').order('name')),
      read<Request[]>(client.from('reward_redemptions').select('id,student_id,item_name,cost_points,status').in('status', ['requested', 'approved']).order('created_at').limit(100)),
      read<Challenge[]>(client.from('weekly_challenges').select('*').order('created_at', { ascending: false })),
      batches('admin'),
    ])
    const ids = [...new Set(requests.map(row => row.student_id))]
    const students = ids.length ? await read<{ id: string; full_name: string | null; email: string }[]>(
      client.from('profiles').select('id,full_name,email').in('id', ids),
    ) : []
    return { items, requests, challenges, available, students }
  }, []))
  const rows = data.value
  return <Workspace title="Rewards Store">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {rows && <>
      <Panel title="Reward requests">
        {!rows.requests.length && <Status message="No pending requests." />}
        {rows.requests.map(request => {
          const student = rows.students.find(row => row.id === request.student_id)
          return <div key={request.id} className="space-y-2 border-b pb-2">
            <p>{student?.full_name || student?.email || 'Student'} · {request.item_name} · {request.cost_points} points · {request.status}</p>
            <div className={rowClass}>{(request.status === 'requested' ? ['approve', 'fulfil', 'reject'] : ['fulfil', 'reject']).map(decision => <Button key={decision} size="sm" variant="outline" className="capitalize" disabled={action.busy} onClick={() => {
              if (window.confirm(`${decision} this reward request?`)) void action.run(async () => {
                await read(db().rpc('decide_redemption', { p_id: request.id, p_action: decision })); data.reload()
              }, 'Request updated.')
            }}>{decision}</Button>)}</div>
          </div>
        })}
      </Panel>
      <Panel title={item ? 'Edit reward' : 'Add reward'}>
        <form key={item?.id ?? 'new'} className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            const stock = String(values.get('stock') ?? '')
            const row = { name: values.get('name'), description: values.get('description') || null,
              cost_points: Number(values.get('price')), stock: stock ? Number(stock) : null, is_active: values.has('active') }
            const query = db().from('reward_items')
            await read(item ? query.update(row).eq('id', item.id).select('id').single() : query.insert(row))
            setItem(null); form.reset(); data.reload()
          }, 'Reward saved.')
        }}>
          <Field label="Name"><input name="name" className={fieldClass} required minLength={2} maxLength={80} defaultValue={item?.name} /></Field>
          <Field label="Description"><input name="description" className={fieldClass} maxLength={300} defaultValue={item?.description ?? ''} /></Field>
          <Field label="Points"><input name="price" className={fieldClass} type="number" required min={1} max={100000} defaultValue={item?.cost_points} /></Field>
          <Field label="Stock (optional)"><input name="stock" className={fieldClass} type="number" min={0} defaultValue={item?.stock ?? ''} /></Field>
          <label className={rowClass}><input name="active" type="checkbox" defaultChecked={item?.is_active ?? true} /> Available</label>
          <div className={rowClass}><Button disabled={action.busy}>Save reward</Button>{item && <Button type="button" variant="outline" onClick={() => setItem(null)}>Cancel</Button>}</div>
        </form>
        {rows.items.map(reward => <div key={reward.id} className={rowClass}><span>{reward.name} · {reward.cost_points} points · {reward.is_active ? 'Active' : 'Inactive'}</span>
          <Button size="sm" variant="outline" onClick={() => setItem(reward)}>Edit</Button></div>)}
      </Panel>
      <Panel title="Weekly challenges">
        <form className={formClass} onSubmit={event => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void action.run(async () => {
            await read(db().from('weekly_challenges').insert({
              batch_id: batch || null, title: values.get('title'), description: values.get('description') || null,
              kind: values.get('kind'), target: Number(values.get('target')), bonus_points: Number(values.get('bonus')),
            }))
            form.reset(); setBatch(''); data.reload()
          }, 'Challenge created.')
        }}>
          <Field label="Title"><input name="title" className={fieldClass} required minLength={3} maxLength={80} /></Field>
          <Field label="Description"><input name="description" className={fieldClass} maxLength={300} /></Field>
          <Field label="Challenge type"><select name="kind" className={fieldClass}>
            <option value="homework_all">All homework</option><option value="attendance_all">Attendance</option><option value="quiz_count">Quizzes</option>
            <option value="active_days">Active days</option><option value="points_earned">Points earned</option>
          </select></Field>
          <Picker label="Batch" options={rows.available} value={batch} onChange={setBatch} placeholder="All students" />
          <Field label="Target"><input name="target" className={fieldClass} type="number" min={1} max={1000} required /></Field>
          <Field label="Bonus points"><input name="bonus" className={fieldClass} type="number" min={1} max={1000} required /></Field>
          <Button disabled={action.busy}>Create challenge</Button>
        </form>
        {rows.challenges.map(challenge => <div key={challenge.id} className={rowClass}>
          <p>{challenge.title} · {challenge.bonus_points} points</p>
          <Button variant="outline" size="sm" disabled={action.busy} onClick={() => void action.run(async () => {
            await read(db().from('weekly_challenges').update({ is_active: !challenge.is_active }).eq('id', challenge.id).select('id').single()); data.reload()
          })}>{challenge.is_active ? 'Deactivate' : 'Activate'}</Button>
        </div>)}
      </Panel>
    </>}
  </Workspace>
}
