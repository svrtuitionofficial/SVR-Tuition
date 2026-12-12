const assert = require('node:assert/strict')
const {readFileSync} = require('node:fs')
const {Pool} = require('pg')

async function run() {
  const url = new URL(process.env.SVR_FIXTURE_DATABASE_URL)
  if (!['localhost', '127.0.0.1'].includes(url.hostname) ||
      url.pathname !== '/svr_fee_fixture') {
    throw new Error('Use a fresh local database named svr_fee_fixture')
  }
  const db = new Pool({connectionString: url.href, max: 8})
  try {
    await db.query(`
      do $$ begin
        if not exists (select from pg_roles where rolname = 'anon') then create role anon; end if;
        if not exists (select from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
      end $$;
      create schema auth;
      grant usage on schema auth to postgres;
      create function auth.uid() returns uuid language sql as $$
        select '00000000-0000-0000-0000-000000000001'::uuid $$;
      create function public.is_parent_of(uuid) returns boolean language sql as $$ select false $$;
      create table public.payments(
        id uuid primary key default gen_random_uuid(), student_id uuid, amount int,
        month int, year int, status text, payment_method text, transaction_id text,
        proof_url text, paid_by uuid, notes text, paid_at timestamptz, reference_id text,
        bundle_ref text, created_at timestamptz default now(), updated_at timestamptz
      );
      alter table public.payments owner to postgres;
    `)
    await db.query(readFileSync(`${__dirname}/fee_replay.sql`, 'utf8'))
    const submit = async () => (await db.query(
      'select pg_backend_pid() as connection, public.submit_fee_payment(auth.uid(), $1, null, $2, null, now(), null) as ids',
      [JSON.stringify([{month: 8, year: 2026, amount: 5000}]), '123456789012']
    )).rows[0]
    const results = await Promise.all(Array.from({length: 8}, submit))
    assert.ok(new Set(results.map(r => r.connection)).size > 1)
    for (const result of results) assert.deepEqual(result.ids, results[0].ids)
    assert.equal((await db.query('select count(*)::int as n from public.payments')).rows[0].n, 1)
    assert.equal((await db.query('select count(*)::int as n from public.fee_submission_receipts')).rows[0].n, 1)
    console.log('PASS eight separate PostgreSQL requests returned one payment and one replay receipt')

    await db.query(`
      create index idx_payments_student on public.payments (student_id);
      create index idx_payments_student_id on public.payments (student_id);
    `)
    await db.query(readFileSync(`${__dirname}/payment_duplicate_index.sql`, 'utf8'))
    const indexState = async () => (await db.query(`
      select to_regclass('public.idx_payments_student') is not null as duplicate,
             to_regclass('public.idx_payments_student_id') is not null as retained
    `)).rows[0]
    assert.deepEqual(await indexState(), {duplicate: false, retained: true})
    await db.query(readFileSync(`${__dirname}/payment_duplicate_index_rollback.sql`, 'utf8'))
    assert.deepEqual(await indexState(), {duplicate: true, retained: true})
    console.log('PASS concurrent index removal and rollback preserved the covering index')
  } finally {
    await db.end()
  }
}
run().catch(error => {
  console.error(error.message)
  process.exitCode = 1
})
