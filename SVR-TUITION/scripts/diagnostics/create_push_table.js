// Create push_subscriptions table via Supabase HTTP SQL endpoint
const https = require('https')

const PROJECT_REF = process.env.SUPABASE_PROJECT_REF || 'vgdlqzytxbgphqfkqfyl'
const SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || ''

// Each SQL statement must be run separately through the management API
const statements = [
  `CREATE TABLE IF NOT EXISTS public.push_subscriptions (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    endpoint TEXT NOT NULL,
    p256dh TEXT NOT NULL,
    auth TEXT NOT NULL,
    expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    CONSTRAINT push_subscriptions_user_id_key UNIQUE (user_id)
  )`,
  `ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY`,
]

const policies = [
  { name: 'Users can read own push subscription', cmd: 'SELECT', using: 'auth.uid() = user_id', check: null },
  { name: 'Users can insert own push subscription', cmd: 'INSERT', using: null, check: 'auth.uid() = user_id' },
  { name: 'Users can update own push subscription', cmd: 'UPDATE', using: 'auth.uid() = user_id', check: null },
  { name: 'Users can delete own push subscription', cmd: 'DELETE', using: 'auth.uid() = user_id', check: null },
]

function httpRequest(hostname, path, method, body, headers) {
  return new Promise((resolve, reject) => {
    const postData = body ? JSON.stringify(body) : ''
    const options = {
      hostname,
      path,
      method,
      headers: {
        'Content-Type': 'application/json',
        ...headers,
      }
    }
    if (postData) options.headers['Content-Length'] = Buffer.byteLength(postData)

    const req = https.request(options, (res) => {
      let data = ''
      res.on('data', (c) => data += c)
      res.on('end', () => resolve({ status: res.statusCode, data, headers: res.headers }))
    })
    req.on('error', reject)
    if (postData) req.write(postData)
    req.end()
  })
}

async function main() {
  // Try the Supabase Management API SQL endpoint
  // POST https://api.supabase.com/v1/projects/{ref}/database/query
  console.log('Attempting to create table via Supabase Management API...\n')
  
  const fullSql = statements.join(';\n') + ';'
  
  const result = await httpRequest(
    'api.supabase.com',
    `/v1/projects/${PROJECT_REF}/database/query`,
    'POST',
    { query: fullSql },
    {
      'Authorization': `Bearer ${SERVICE_ROLE_KEY}`,
    }
  )

  console.log('Management API Status:', result.status)
  
  if (result.status === 200 || result.status === 201) {
    console.log('✅ Table created successfully!')
    console.log(result.data.substring(0, 300))
    
    // Now create policies
    for (const policy of policies) {
      let policySQL = `CREATE POLICY "${policy.name}" ON public.push_subscriptions FOR ${policy.cmd}`
      if (policy.using) policySQL += ` USING (${policy.using})`
      if (policy.check) policySQL += ` WITH CHECK (${policy.check})`
      
      const pResult = await httpRequest(
        'api.supabase.com',
        `/v1/projects/${PROJECT_REF}/database/query`,
        'POST',
        { query: policySQL },
        { 'Authorization': `Bearer ${SERVICE_ROLE_KEY}` }
      )
      console.log(`Policy "${policy.name}": ${pResult.status === 200 ? '✅' : '❌ ' + pResult.data.substring(0, 200)}`)
    }
  } else {
    console.log('Response:', result.data.substring(0, 500))
    console.log('\n⚠️  Management API did not work (may need a project access token, not service role key).')
    console.log('\n📋 Please run this SQL manually in the Supabase SQL Editor:')
    console.log('URL: https://supabase.com/dashboard/project/vgdlqzytxbgphqfkqfyl/sql/new\n')
    console.log(fullSql)
    
    for (const policy of policies) {
      let policySQL = `\nCREATE POLICY "${policy.name}" ON public.push_subscriptions FOR ${policy.cmd}`
      if (policy.using) policySQL += ` USING (${policy.using})`
      if (policy.check) policySQL += ` WITH CHECK (${policy.check})`
      console.log(policySQL + ';')
    }
  }
  
  // Verify
  console.log('\n--- Verification ---')
  const { createClient } = require('@supabase/supabase-js')
  const supabase = createClient(
    `https://${PROJECT_REF}.supabase.co`,
    SERVICE_ROLE_KEY,
    { auth: { autoRefreshToken: false, persistSession: false } }
  )
  
  const { error } = await supabase.from('push_subscriptions').select('id').limit(0)
  if (error) {
    console.log('❌ Table still does not exist:', error.message)
  } else {
    console.log('✅ Table verified — push_subscriptions exists and is accessible!')
  }
}

main().catch(console.error)
