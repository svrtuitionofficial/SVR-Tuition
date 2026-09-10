// Quick check if push_subscriptions table exists
const { createClient } = require('@supabase/supabase-js')

const supabase = createClient(
  'https://vgdlqzytxbgphqfkqfyl.supabase.co',
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InZnZGxxenl0eGJncGhxZmtxZnlsIiwicm9sZSI6InNlcnZpY2Vfcm9sZSIsImlhdCI6MTc2OTg2NTc3OSwiZXhwIjoyMDg1NDQxNzc5fQ.pVIoZqARfwSywUm2sR8GiGfJ5POTScD353ua5o1bfKU',
  { auth: { autoRefreshToken: false, persistSession: false } }
)

async function check() {
  const { data, error } = await supabase
    .from('push_subscriptions')
    .select('id')
    .limit(1)

  if (error) {
    console.log('❌ Table does NOT exist:', error.message)
    console.log('Error code:', error.code)
  } else {
    console.log('✅ Table exists! Rows:', data?.length || 0)
  }
}

check()
