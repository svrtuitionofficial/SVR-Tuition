import { createAdminClient } from '../../src/lib/supabase/admin';

async function diagnose() {
  const adminClient = createAdminClient();
  if (!adminClient) {
    console.error('Admin client not found');
    return;
  }

  const { data, error } = await adminClient
    .from('profiles')
    .select('*')
    .limit(1);

  if (error) {
    console.error('Error fetching profiles:', error);
    return;
  }

  if (data && data.length > 0) {
    const profile = data[0] as any;
    console.log('Keys in profiles table:', Object.keys(profile));
    console.log('Sample data:', profile);
  } else {
    console.log('No profiles found');
  }
}

diagnose();
