const assert = require('node:assert/strict')
const {randomUUID, randomBytes} = require('node:crypto')
const {execFileSync} = require('node:child_process')

const base = new URL(process.env.SVR_LOCAL_API_URL)
const container = process.env.SVR_LOCAL_DB_CONTAINER ?? ''
assert.ok(['127.0.0.1', 'localhost'].includes(base.hostname))
assert.match(container, /^supabase_db_svr-supabase-[a-f0-9]+$/)
const serviceKey = process.env.SVR_LOCAL_SERVICE_KEY
const publicKey = process.env.SVR_LOCAL_ANON_KEY
const fixtureRun = randomUUID()
const password = randomBytes(24).toString('hex')
const accounts = {}

async function request(path, {key = publicKey, token = key, method = 'GET', body, status = 200} = {}) {
  const response = await fetch(new URL(path, base), {
    method,
    headers: {apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json'},
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  if (response.status !== status) {
    const error = await response.json().catch(() => ({}))
    throw new Error(`${method} ${path.split('?')[0]} returned ${response.status} ${error.code ?? ''} ${error.message ?? ''}`)
  }
  return response.json()
}
const admin = (path, options) => request(path, {...options, key: serviceKey})
function sql(statement) {
  execFileSync('docker', ['exec', container, 'psql', '-Xq', '-v', 'ON_ERROR_STOP=1',
    '-U', 'postgres', '-d', 'postgres', '-c', statement], {stdio: ['ignore', 'ignore', 'pipe']})
}

async function run() {
  for (const name of ['student', 'other', 'parent', 'tutor', 'admin']) {
    const email = `svr-${name}-${fixtureRun}@example.test`
    const user = await admin('/auth/v1/admin/users', {method: 'POST',
      body: {email, password, email_confirm: true, user_metadata: {full_name: `Fixture ${name}`}}})
    assert.match(user.id, /^[a-f0-9-]{36}$/)
    accounts[name] = {id: user.id, email}
  }
  const {student, other, parent, tutor, admin: operator} = accounts
  const batch = randomUUID()
  sql(`begin;
    update public.profiles set role='parent' where id='${parent.id}';
    update public.profiles set role='tutor' where id='${tutor.id}';
    update public.profiles set role='admin' where id='${operator.id}';
    insert into public.batches(id,name,subject) values ('${batch}','Fixture section','Mathematics');
    insert into public.enrollments(student_id,batch_id) values ('${student.id}','${batch}');
    insert into public.batch_tutors(tutor_id,batch_id) values ('${tutor.id}','${batch}');
    insert into public.parent_student(parent_id,student_id) values ('${parent.id}','${student.id}');
    insert into public.attendance(student_id,batch_id,date,status) values ('${student.id}','${batch}',current_date,'present');
    insert into storage.buckets(id,name,public) values ('payment-proofs','payment-proofs',false) on conflict (id) do nothing;
    commit;`)
  for (const account of Object.values(accounts)) {
    const session = await request('/auth/v1/token?grant_type=password', {method:'POST',
      body:{email:account.email,password}})
    assert.equal(session.user.id, account.id)
    account.token = session.access_token
  }
  const profiles = (account, ids) => request(
    `/rest/v1/profiles?select=id&id=in.(${ids.join(',')})`, {token:account.token})
  assert.deepEqual(await profiles(student,[student.id,other.id]), [{id:student.id}])
  assert.deepEqual(await profiles(parent,[student.id,other.id]), [{id:student.id}])
  assert.equal((await request(`/rest/v1/attendance?select=id&batch_id=eq.${batch}`, {token:tutor.token})).length, 1)
  assert.equal((await profiles(operator,[student.id,other.id])).length, 2)
  const proofPath = `payment-proofs/${student.id}/${fixtureRun}.txt`
  const upload = await fetch(new URL(`/storage/v1/object/${proofPath}`, base), {
    method:'POST', headers:{apikey:publicKey, Authorization:`Bearer ${student.token}`, 'Content-Type':'text/plain'},
    body:'synthetic payment proof',
  })
  assert.equal(upload.status, 200, 'student can upload own private proof')
  const download = await fetch(new URL(`/storage/v1/object/authenticated/${proofPath}`, base), {
    headers:{apikey:publicKey, Authorization:`Bearer ${parent.token}`},
  })
  assert.equal(download.status, 200, 'linked parent can read private proof')
  assert.equal(await download.text(), 'synthetic payment proof')
  const submit = account => request('/rest/v1/rpc/submit_fee_payment', {
    method:'POST', token:account.token,
    body:{
      p_student_id:student.id, p_items:[{month:8,year:2026,amount:5000}],
      p_bundle_ref:null, p_transaction_id:'123456789012', p_proof_url:null,
      p_paid_at:null, p_notes:'local fixture',
    },
  })
  const payments = await Promise.all([submit(student),submit(parent),submit(student),submit(parent)])
  assert.equal(payments[0].length,1)
  for (const ids of payments) assert.deepEqual(ids,payments[0])
  const counters = await Promise.all(Array.from({length:6}, () =>
    admin('/rest/v1/rpc/api_rate_limit_hit', {method:'POST',
      body:{p_key:`svr-fixture-${fixtureRun}`,p_window_seconds:86400}})))
  assert.deepEqual(counters.sort((a,b)=>a-b),[1,2,3,4,5,6])
  const recovery = await admin('/auth/v1/admin/generate_link', {method:'POST',
    body:{type:'recovery',email:other.email}})
  assert.ok(recovery.hashed_token)
  const recovered = await request('/auth/v1/verify', {method:'POST',
    body:{type:'recovery',token_hash:recovery.hashed_token}})
  assert.equal(recovered.user.id,other.id)
  await admin(`/auth/v1/admin/users/${other.id}`, {method:'DELETE'})
  assert.deepEqual(await profiles(operator,[other.id]), [])
  console.log('PASS local role journeys, private proof round trip, concurrent fee replay and rate-limit counting, Auth recovery and deletion cascade')
}
run().catch(error => {
  console.error(error.message)
  process.exitCode = 1
})
