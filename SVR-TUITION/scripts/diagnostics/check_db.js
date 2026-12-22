const { createClient } = require('@supabase/supabase-js');

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

if (!supabaseUrl || !serviceRoleKey) {
  console.error('Environment variables missing');
  process.exit(1);
}

const supabase = createClient(supabaseUrl, serviceRoleKey);

async function run() {
  console.log('Checking Profiles Table...');
  const { data: profiles, error: pError } = await supabase
    .from('profiles')
    .select('id, email, phone, full_name');
  
  if (pError) console.error('Profile Error:', pError);
  else {
    console.log(`Found ${profiles.length} profiles:`);
    profiles.forEach(p => console.log(`- ${p.email}: Phone: ${p.phone}`));
  }

  console.log('\nChecking Auth Users...');
  const { data: { users }, error: aError } = await supabase.auth.admin.listUsers();
  
  if (aError) console.error('Auth Error:', aError);
  else {
    console.log(`Found ${users.length} auth users:`);
    users.forEach(u => {
      console.log(`- ${u.email}: Phone: ${u.phone}, Metadata Phone: ${u.user_metadata?.phone}`);
    });
  }
}

run();
