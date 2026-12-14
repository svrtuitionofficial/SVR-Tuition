// Run with Node and @electric-sql/pglite on NODE_PATH. In-memory only.
const {PGlite} = require('@electric-sql/pglite')
const assert = require('node:assert/strict')
async function run() {
  const db = new PGlite()
  await db.exec(`create role anon; create role authenticated; create schema auth;
    create function auth.uid() returns uuid language sql as $$ select '00000000-0000-0000-0000-000000000001'::uuid $$;
    create function public.is_parent_of(uuid) returns boolean language sql as $$ select false $$;
    create table payments(id uuid primary key default gen_random_uuid(), student_id uuid, amount int, month int, year int,
    status text, payment_method text, transaction_id text, proof_url text, paid_by uuid, notes text, paid_at timestamptz,
    reference_id text, bundle_ref text, created_at timestamptz default now(), updated_at timestamptz);`)
  await db.exec(require('node:fs').readFileSync(__dirname+'/fee_replay.sql','utf8'))
  const submit = async (months, utr, proof=null) => (await db.query(
    'select submit_fee_payment(auth.uid(), $1::jsonb,null,$2,$3,now(),null) ids',
    [JSON.stringify(months.map(month=>({month,year:2026,amount:5000}))),utr,proof])).rows[0].ids
  const first = await submit([1,2],'123456789012')
  assert.deepEqual(await submit([2,1],'123456789012'),first)
  assert.deepEqual(await submit(['02','01'],'123456789012'),first)
  await db.exec("update payments set status='paid'")
  assert.deepEqual(await submit([1,2],'123456789012'),first)
  const split = await submit([1],'123456789013')
  assert.notEqual(split[0],first[0])
  const photo = await submit([3],null,'proof-a')
  assert.deepEqual(await submit([3],null,'proof-a'),photo)
  await assert.rejects(submit([4,13],'123456789014'),/Invalid month/)
  await assert.rejects(submit([4,'04'],'123456789014'),/Each fee period may appear only once/)
  assert.equal((await db.query('select count(*) n from payments')).rows[0].n,4)
  await db.exec(require('node:fs').readFileSync(__dirname+'/fee_replay_rollback.sql','utf8'))
  const rolledBack = await db.query("select prosrc not like '%fee_submission_receipts%' as restored from pg_proc where proname='submit_fee_payment'")
  assert.equal(rolledBack.rows[0].restored,true)
  assert.equal((await db.query('select count(*) n from payments')).rows[0].n,4)
  await db.close()
  console.log('PASS bundle replay, numeric normalization, paid replay, installment, screenshot replay, atomic rollback, duplicate period rejection')
}
run().catch(e=>{console.error(e.message); process.exitCode=1})
