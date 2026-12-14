'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { CHANNELS, SEND_TO, TEMPLATE_CATEGORIES } from '@/lib/ops/template'
import { whatsAppUrl } from '@/lib/whatsapp'
import { dateTime, Field, fieldClass, formClass, Panel, read, ResourceStatus, rowClass, Status, useAction, useResource, userId } from './shared'

type Template = { id: string; name: string; title: string; body: string; category: string; channels: string[]; is_system: boolean }
type Trigger = { event: string; enabled: boolean; template_id: string | null; channels: string[]; send_to: string; config: { day?: number } }
type WhatsApp = { id: string; recipient_name: string | null; phone: string | null; title: string; body: string; created_at: string }

export function WhatsAppQueue() {
  const action = useAction()
  const queue = useResource(useCallback(() => read<WhatsApp[]>(createClient().from('message_deliveries').select(
    'id,recipient_name,phone,title,body,created_at',
  ).eq('wa_status', 'pending').order('created_at').limit(100)), []))
  return <Panel title="WhatsApp queue">
    <ResourceStatus resource={queue} /><Status message={action.message} error={action.failed} />
    {queue.value?.length === 0 && <Status message="The queue is empty." />}
    {queue.value?.map(item => {
      const url = whatsAppUrl(item.phone, `${item.title}\n\n${item.body}`)
      return <div className="space-y-2 border-b pb-2" key={item.id}>
        <p className="font-medium">{item.recipient_name || 'Family'} · {dateTime(item.created_at)}</p>
        <p className="whitespace-pre-wrap text-sm">{item.body}</p>
        <div className={rowClass}>
          {url && <Button asChild size="sm" variant="outline"><a href={url} target="_blank" rel="noopener noreferrer">Open WhatsApp</a></Button>}
          {url && <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
            if (window.confirm('Mark this message as sent after sending it in WhatsApp?')) void action.run(async () => {
              await read(createClient().from('message_deliveries').update({ wa_status: 'sent', wa_sent_at: new Date().toISOString(), wa_sent_by: await userId() })
                .eq('id', item.id).eq('wa_status','pending').select('id').single())
              queue.reload()
            }, 'Delivery marked sent.')
          }}>Mark sent</Button>}
          <Button size="sm" variant="ghost" disabled={action.busy} onClick={() => {
            if (window.confirm('Remove this message from the WhatsApp queue?')) void action.run(async () => {
              await read(createClient().from('message_deliveries').update({ wa_status: 'skipped' }).eq('id', item.id).eq('wa_status','pending').select('id').single())
              queue.reload()
            }, 'Delivery skipped.')
          }}>Skip</Button>
        </div>
      </div>
    })}
  </Panel>
}

function Channels({ selected }: { selected: string[] }) {
  return <fieldset className={rowClass}><legend>Channels</legend>{CHANNELS.map(channel => <label className={rowClass} key={channel}>
    <input type="checkbox" name="channels" value={channel} defaultChecked={selected.includes(channel)} />{channel.replaceAll('_',' ')}
  </label>)}</fieldset>
}

export function MessagingSettings({ onTemplatesChanged }: { onTemplatesChanged: () => void }) {
  const [edit, setEdit] = useState<Template | null>(null)
  const action = useAction()
  const data = useResource(useCallback(async () => {
    const client = createClient()
    const [templates, triggers] = await Promise.all([
      read<Template[]>(client.from('message_templates').select('id,name,title,body,category,channels,is_system').order('name')),
      read<Trigger[]>(client.from('message_triggers').select('event,enabled,template_id,channels,send_to,config').order('event')),
    ])
    return { templates, triggers }
  }, []))
  return <>
    <Panel title="Messaging templates">
      <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
      <form className={formClass} key={edit?.id ?? 'new'} onSubmit={event => {
        event.preventDefault()
        const form = event.currentTarget
        const values = new FormData(form)
        void action.run(async () => {
          const channels = values.getAll('channels')
          if (!channels.length) throw new Error('Choose at least one delivery channel.')
          const patch = {
            name: String(values.get('name')).trim(), title: String(values.get('title')).trim(), body: String(values.get('body')).trim(),
            category: values.get('category'), channels, updated_at: new Date().toISOString(),
          }
          const query = createClient().from('message_templates')
          await read(edit ? query.update(patch).eq('id',edit.id).select('id').single() : query.insert({ ...patch, created_by: await userId() }))
          setEdit(null); form.reset(); data.reload(); onTemplatesChanged()
        }, 'Template saved.')
      }}>
        <Field label="Template name"><input className={fieldClass} name="name" maxLength={80} required defaultValue={edit?.name} /></Field>
        <Field label="Message title"><input className={fieldClass} name="title" maxLength={100} required defaultValue={edit?.title} /></Field>
        <Field label="Message body"><textarea className={fieldClass} name="body" maxLength={1000} required defaultValue={edit?.body} /></Field>
        <Field label="Category"><select className={fieldClass} name="category" defaultValue={edit?.category ?? 'general'}>{TEMPLATE_CATEGORIES.map(category => <option key={category}>{category}</option>)}</select></Field>
        <Channels selected={edit?.channels ?? ['inapp','push']} />
        <div className={rowClass}><Button disabled={action.busy}>Save template</Button>{edit && <Button type="button" variant="outline" onClick={() => setEdit(null)}>Cancel</Button>}</div>
      </form>
      {data.value?.templates.map(template => <div className={rowClass} key={template.id}>
        <span>{template.name}</span><Button size="sm" variant="outline" onClick={() => setEdit(template)}>Edit</Button>
        {!template.is_system && <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
          if (data.value?.triggers.some(trigger => trigger.template_id === template.id)) return
          if (window.confirm(`Delete the “${template.name}” template?`)) void action.run(async () => {
            await read(createClient().from('message_templates').delete().eq('id', template.id).select('id').single())
            if (edit?.id === template.id) setEdit(null)
            data.reload(); onTemplatesChanged()
          }, 'Template deleted.')
        }}>Delete</Button>}
      </div>)}
    </Panel>
    <Panel title="Automatic messages">
      <ResourceStatus resource={data} />
      {data.value?.triggers.map(trigger => <form key={trigger.event} className={`${formClass} border-b pb-3`} onSubmit={event => {
        event.preventDefault()
        const values = new FormData(event.currentTarget)
        void action.run(async () => {
          const enabled = values.has('enabled'), templateId = values.get('template')
          const channels = values.getAll('channels')
          if (enabled && (!templateId || !channels.length)) throw new Error('Choose a template and at least one delivery channel before enabling.')
          if (enabled && !window.confirm('Enable delivery of automatic messages with these settings?')) return
          await read(createClient().from('message_triggers').update({ enabled, template_id: templateId || null, channels,
            send_to: values.get('sendTo'), config: trigger.event === 'fee_due' ? { day: Number(values.get('day')) } : trigger.config,
            updated_by: await userId(), updated_at: new Date().toISOString(),
          }).eq('event',trigger.event).select('event').single())
          data.reload()
        }, 'Automatic message settings saved.')
      }}>
        <label className={`${rowClass} capitalize`}><input type="checkbox" name="enabled" defaultChecked={trigger.enabled} /> {trigger.event.replaceAll('_',' ')}</label>
        <Field label="Template"><select className={fieldClass} name="template" defaultValue={trigger.template_id ?? ''}>
          <option value="">Choose a template</option>{data.value?.templates.map(row => <option key={row.id} value={row.id}>{row.name}</option>)}
        </select></Field>
        <Field label="Recipients"><select className={fieldClass} name="sendTo" defaultValue={trigger.send_to}>{SEND_TO.map(value => <option key={value}>{value}</option>)}</select></Field>
        <Channels selected={trigger.channels} />
        {trigger.event === 'fee_due' && <Field label="Day of the month"><input className={fieldClass} type="number" name="day" min={1} max={28} required defaultValue={trigger.config.day ?? 10} /></Field>}
        <Button className="self-end" disabled={action.busy}>Save automatic message</Button>
      </form>)}
    </Panel>
  </>
}
