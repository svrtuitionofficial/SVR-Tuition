import { createAdminClient } from '../../src/lib/supabase/admin';

async function checkPhone() {
  const adminClient = createAdminClient();
  if (!adminClient) {
    console.error('Admin client not found');
    return;
  }

  const { data, error } = await adminClient
    .from('profiles')
    .select('email, full_name, role, phone, father_phone, mother_phone');

  if (error) {
    console.error('Error fetching profiles:', error);
    return;
  }

  console.log(`Found ${data?.length} profiles`);
  (data as any[])?.forEach(p => {
    console.log(`Email: ${p.email}, Role: ${p.role}, Phone: ${p.phone}, Father: ${p.father_phone}, Mother: ${p.mother_phone}`);
  });
}

checkPhone();
