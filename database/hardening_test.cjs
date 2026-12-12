const {PGlite} = require('@electric-sql/pglite')
const assert = require('node:assert/strict')
const {readFileSync} = require('node:fs')

const fixtures = [
  'finance_touch_updated_at', 'guard_leave_request_update',
  'guard_tutor_payment_update', 'log_payment_audit', 'revision_quiz_schedules_touch',
]
const migration = name => readFileSync(`${__dirname}/${name}.sql`, 'utf8')

async function run() {
  const db = new PGlite()
  try {
    await db.exec(`
      create role anon;
      create role authenticated;
      create role service_role;
      create schema auth;
      create function auth.uid() returns int language sql stable as $$
        select current_setting('svr.fixture_user', true)::int
      $$;
      grant usage on schema auth to authenticated;
      create table public.access_logs(user_id int);
      insert into public.access_logs values (1),(2),(2),(3);
      alter table public.access_logs enable row level security;
      grant select on public.access_logs to authenticated;
      create policy "Users can view own access logs" on public.access_logs
        for select using (user_id = auth.uid());
      create table public.payments(month int, touched int not null default 0);
      alter table public.payments add constraint payments_month_range
        check (month >= 1 and month <= 12) not valid;
      grant insert on public.payments to authenticated;
      ${fixtures.map(name => `
        create function public.${name}() returns trigger language plpgsql security definer
        set search_path = pg_catalog as $$ begin new.touched := new.touched + 1; return new; end; $$;
        grant execute on function public.${name}() to anon, authenticated, service_role;
        create trigger ${name} before insert on public.payments
        for each row execute function public.${name}();
      `).join('')}
    `)
    const canExecute = async (role, name) => (await db.query(
      'select has_function_privilege($1, $2, $3) as allowed',
      [role, `public.${name}()`, 'EXECUTE']
    )).rows[0].allowed
    const isValidated = async () => (await db.query(
      "select convalidated from pg_constraint where conrelid='public.payments'::regclass and conname='payments_month_range'"
    )).rows[0].convalidated

    const verifyLogPolicy = async () => {
      await db.exec("set role authenticated; set svr.fixture_user = '2';")
      try {
        assert.deepEqual((await db.query('select user_id from public.access_logs')).rows,
          [{user_id: 2}, {user_id: 2}])
      } finally {
        await db.exec('reset role')
      }
    }
    await verifyLogPolicy()
    await db.exec(migration('access_logs_rls_initplan'))
    await verifyLogPolicy()
    await db.exec("set role authenticated; set svr.fixture_user = '2';")
    try {
      const plan = await db.query('explain (format json) select user_id from public.access_logs')
      assert.match(JSON.stringify(plan.rows), /InitPlan/)
    } finally {
      await db.exec('reset role')
    }
    await db.exec(migration('access_logs_rls_initplan_rollback'))
    await verifyLogPolicy()

    await db.exec(migration('trigger_permissions'))
    for (const name of fixtures) {
      assert.equal(await canExecute('anon', name), false)
      assert.equal(await canExecute('authenticated', name), false)
      assert.equal(await canExecute('service_role', name), true)
    }
    await db.exec('set role authenticated; insert into public.payments (month) values (1), (12), (null); reset role;')
    assert.deepEqual((await db.query('select distinct touched from public.payments')).rows, [{touched: 5}])
    assert.equal(await isValidated(), false)
    await db.exec(migration('validate_payment_month'))
    assert.equal(await isValidated(), true)
    await assert.rejects(db.exec('insert into public.payments (month) values (13)'), {code: '23514'})

    await db.exec(migration('validate_payment_month_rollback'))
    assert.equal(await isValidated(), false)
    await assert.rejects(db.exec('insert into public.payments (month) values (0)'), {code: '23514'})
    assert.equal((await db.query('select count(*) as n from public.payments')).rows[0].n, 3)
    await db.exec(migration('trigger_permissions_rollback'))
    for (const name of fixtures) {
      assert.equal(await canExecute('anon', name), true)
      assert.equal(await canExecute('authenticated', name), true)
    }
  } finally {
    await db.close()
  }
  console.log('PASS trigger permissions, trigger execution, month validation, access log policy results and rollbacks')
}
run().catch(error => {
  console.error(error.message)
  process.exitCode = 1
})
