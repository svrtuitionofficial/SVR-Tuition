// Executes the real migration SQL against embedded Postgres with a stub of Supabase's auth/storage schemas,
// then checks which storage objects each persona can SELECT (list / download / sign) under RLS.
import { PGlite } from '@electric-sql/pglite'
import { readFileSync } from 'fs'
import assert from 'assert/strict'

// Run from repo root: npm i --no-save @electric-sql/pglite && node scripts/sql/storage-rls.check.mjs
const MIG = new URL('./', import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')
const db = new PGlite()

const U = {
  studentA: '00000000-0000-0000-0000-0000000000a1', studentB: '00000000-0000-0000-0000-0000000000b1',
  studentC: '00000000-0000-0000-0000-0000000000c1', parentA: '00000000-0000-0000-0000-0000000000a2',
  parentB: '00000000-0000-0000-0000-0000000000b2', tutorT: '00000000-0000-0000-0000-0000000000d1',
  tutor2: '00000000-0000-0000-0000-0000000000d2', admin: '00000000-0000-0000-0000-0000000000e1',
}

await db.exec(`
  CREATE ROLE authenticated NOLOGIN;
  CREATE SCHEMA auth; CREATE SCHEMA storage;
  CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT 'authenticated' $$;
  CREATE TABLE storage.buckets (id text PRIMARY KEY, name text, public boolean);
  CREATE TABLE storage.objects (id serial PRIMARY KEY, bucket_id text, name text, owner uuid);
  CREATE FUNCTION storage.foldername(name text) RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $$
    DECLARE _parts text[]; BEGIN _parts := string_to_array(name, '/'); RETURN _parts[1:array_length(_parts, 1) - 1]; END $$;
  ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
  GRANT USAGE ON SCHEMA storage, auth, public TO authenticated;
  GRANT SELECT ON storage.objects TO authenticated;
  GRANT EXECUTE ON FUNCTION storage.foldername(text), auth.uid() TO authenticated;

  CREATE TYPE public.user_role AS ENUM ('admin', 'tutor', 'student', 'parent');
  CREATE TABLE public.profiles (id uuid PRIMARY KEY, role user_role);
  CREATE TABLE public.parent_student (parent_id uuid, student_id uuid);
  CREATE TABLE public.enrollments (student_id uuid, batch_id int, is_active boolean);
  CREATE TABLE public.batch_tutors (batch_id int, tutor_id uuid);
  ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.parent_student ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.enrollments ENABLE ROW LEVEL SECURITY;
  ALTER TABLE public.batch_tutors ENABLE ROW LEVEL SECURITY;
`)
// Real helper from the web repo (SECURITY DEFINER role lookup).
await db.exec(`
  CREATE OR REPLACE FUNCTION public.get_auth_role() RETURNS user_role AS $$
    SELECT p.role FROM public.profiles p WHERE p.id = auth.uid() LIMIT 1;
  $$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp;
  GRANT EXECUTE ON FUNCTION public.get_auth_role() TO authenticated;
  INSERT INTO storage.buckets VALUES ('payment-proofs','payment-proofs',true),('homework','homework',true),('avatars','avatars',true);
`)

// The two policies being replaced, exactly as shipped.
await db.exec(readFileSync(MIG + '20260910_storage_authenticated_select_policy.sql', 'utf8'))
// 20260911 lives only in the web repo; this is its payment-proofs read policy verbatim.
const fee = `DROP POLICY IF EXISTS "Read payment proofs" ON storage.objects;
CREATE POLICY "Read payment proofs" ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'payment-proofs' AND (public.get_auth_role() IN ('admin', 'tutor') OR (storage.foldername(name))[1] = (select auth.uid())::text));
-- 4. Tutors may edit`
await db.exec(fee.slice(fee.indexOf('DROP POLICY IF EXISTS "Read payment proofs"'), fee.indexOf('-- 4. Tutors may edit')))

await db.exec(`
  INSERT INTO public.profiles VALUES
    ('${U.studentA}','student'),('${U.studentB}','student'),('${U.studentC}','student'),
    ('${U.parentA}','parent'),('${U.parentB}','parent'),('${U.tutorT}','tutor'),('${U.tutor2}','tutor'),('${U.admin}','admin');
  INSERT INTO public.parent_student VALUES ('${U.parentA}','${U.studentA}'),('${U.parentB}','${U.studentB}');
  INSERT INTO public.batch_tutors VALUES (1,'${U.tutorT}'),(2,'${U.tutor2}');
  INSERT INTO public.enrollments VALUES ('${U.studentA}',1,true),('${U.studentB}',2,true),('${U.studentC}',1,false);
  INSERT INTO storage.objects (bucket_id, name, owner) VALUES
    ('homework',         '${U.studentA}/1-hwA.pdf', '${U.studentA}'),
    ('homework',         '${U.studentB}/1-hwB.pdf', '${U.studentB}'),
    ('homework',         '${U.studentC}/1-hwC.pdf', '${U.studentC}'),
    ('homework',         'Batch 1/Maths/Unit/1-marksheetA.pdf', '${U.tutorT}'),
    ('test-submissions', '${U.studentB}/1-testB.pdf', '${U.studentB}'),
    ('test-papers',      'Batch 1/1-paper.pdf', '${U.tutorT}'),
    ('chat-attachments', 'doubts/${U.studentA}/1-doubtA.png', '${U.studentA}'),
    ('payment-proofs',   '${U.studentA}/1-proofA.jpg', '${U.parentA}'),
    ('payment-proofs',   '${U.studentB}/1-proofB.jpg', '${U.tutor2}'),
    ('avatars',          'x/1-avatar.png', '${U.studentB}');
`)

async function visible(user) {
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${user}', false);`)
  const r = await db.query(`SELECT bucket_id || ':' || regexp_replace(name, '^.*/1-', '') AS k FROM storage.objects ORDER BY 1`)
  await db.exec('RESET ROLE')
  return r.rows.map((x) => x.k)
}

// Baseline: prove the old policies leaked.
const before = await visible(U.studentA)
assert.ok(before.includes('homework:hwB.pdf'), 'expected old policy to leak B homework to A')
console.log('BEFORE  studentA sees:', before.join(', '))

await db.exec(readFileSync(MIG + '20260918_storage_scoped_select.sql', 'utf8'))

const expect = {
  studentA: ['avatars:avatar.png', 'chat-attachments:doubtA.png', 'homework:hwA.pdf', 'payment-proofs:proofA.jpg'],
  studentB: ['avatars:avatar.png', 'homework:hwB.pdf', 'payment-proofs:proofB.jpg', 'test-submissions:testB.pdf'],
  parentA:  ['avatars:avatar.png', 'chat-attachments:doubtA.png', 'homework:hwA.pdf', 'payment-proofs:proofA.jpg'],
  parentB:  ['avatars:avatar.png', 'homework:hwB.pdf', 'payment-proofs:proofB.jpg', 'test-submissions:testB.pdf'],
  // tutorT teaches A (active) and C (inactive enrollment -> no access) + owns the tutor uploads.
  tutorT:   ['avatars:avatar.png', 'chat-attachments:doubtA.png', 'homework:hwA.pdf', 'homework:marksheetA.pdf', 'payment-proofs:proofA.jpg', 'test-papers:paper.pdf'],
  tutor2:   ['avatars:avatar.png', 'homework:hwB.pdf', 'payment-proofs:proofB.jpg', 'test-submissions:testB.pdf'],
}
for (const [who, want] of Object.entries(expect)) {
  const got = await visible(U[who])
  assert.deepEqual(got, want, `${who}: got ${got}`)
  console.log(`PASS ${who.padEnd(8)} -> ${got.join(', ')}`)
}
const adminSees = await visible(U.admin)
assert.equal(adminSees.length, 10)
console.log(`PASS admin    -> all ${adminSees.length} objects`)
assert.deepEqual(await visible('00000000-0000-0000-0000-00000000ffff'), ['avatars:avatar.png'])
console.log('PASS unknown user -> avatars only')
const pub = await db.query(`SELECT public FROM storage.buckets WHERE id = 'payment-proofs'`)
assert.equal(pub.rows[0].public, false)
console.log('PASS payment-proofs bucket forced private')
// Idempotency: re-apply.
await db.exec(readFileSync(MIG + '20260918_storage_scoped_select.sql', 'utf8'))
console.log('PASS migration re-applies cleanly')

// ---- 20260919: payment-proofs INSERT scope (student own, parent linked child, tutor enrolled student, admin any).
await db.exec(`GRANT INSERT ON storage.objects TO authenticated; GRANT USAGE ON SEQUENCE storage.objects_id_seq TO authenticated;`)
await db.exec(readFileSync(MIG + '20260919_payment_proofs_insert_scope.sql', 'utf8'))
async function canUpload(user, folder) {
  await db.exec(`SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', '${user}', false);`)
  try {
    await db.exec(`INSERT INTO storage.objects (bucket_id, name, owner) VALUES ('payment-proofs', '${folder}/9-new.jpg', '${user}')`)
    return true
  } catch { return false } finally { await db.exec('RESET ROLE') }
}
const uploads = [
  ['studentA', U.studentA, true], ['studentA', U.studentB, false],
  ['parentA', U.studentA, true], ['parentA', U.studentB, false],
  ['tutorT', U.studentA, true], ['tutorT', U.studentB, false], ['tutorT', U.studentC, false],
  ['admin', U.studentB, true], ['studentA', 'general', false],
]
for (const [who, folder, want] of uploads) {
  assert.equal(await canUpload(U[who], folder), want, `${who} upload into ${folder}`)
  console.log(`PASS ${who.padEnd(8)} upload proof into ${folder === 'general' ? 'general' : Object.keys(U).find((k) => U[k] === folder)} -> ${want ? 'allowed' : 'denied'}`)
}
await db.exec(readFileSync(MIG + '20260919_payment_proofs_insert_scope.sql', 'utf8'))
console.log('PASS 20260919 re-applies cleanly')
