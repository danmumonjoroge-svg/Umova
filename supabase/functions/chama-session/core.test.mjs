import test from 'node:test'; import assert from 'node:assert/strict';
import { build } from '/home/claude/umova_work/node_modules/esbuild/lib/main.js';
await build({ entryPoints: ['core.ts'], outfile: '/tmp/core.mjs', format: 'esm', bundle: true, logLevel: 'error' });
const { handle, emailFor } = await import('/tmp/core.mjs');
const CH = 'c1000000-0000-0000-0000-000000000001', U = '77777777-0000-0000-0000-000000000001', M = 'a1000000-0000-0000-0000-000000000001';
function fake(o = {}) {
  const calls = { created: [], updated: [], links: [] };
  const users = o.users || [];
  return { calls, admin: {
    rpc: async (fn, a) => fn === 'authenticate_user'
      ? (a.p_password === 'right' ? { data: [{ user_id: U }], error: null } : { data: null, error: { message: 'Incorrect' } })
      : { data: o.memberships ?? [{ chama_id: CH, chama_member_id: M, role: 'chairperson', status: 'active', license_status: 'active', license_expiry: null }], error: null },
    auth: { admin: {
      createUser: async (a) => { calls.created.push(a); return users.some((u) => u.email === a.email) ? { error: { message: 'exists' } } : { data: { user: { id: 'new' } }, error: null }; },
      listUsers: async () => ({ data: { users }, error: null }),
      updateUserById: async (id, a) => { calls.updated.push({ id, a }); return { data: {}, error: null }; },
      generateLink: async (a) => { calls.links.push(a); return { data: { properties: { hashed_token: 'tok123' } }, error: null }; },
    } } } };
}
const req = (body, method = 'POST') => new Request('http://x/', { method, body: method === 'POST' ? JSON.stringify(body) : undefined });
const cors = { 'Access-Control-Allow-Origin': '*' };
test('good login returns a token and sets claims server-side', async () => {
  const f = fake(); const r = await handle(req({ phone: '0711', password: 'right', chama_id: CH }), f.admin, cors);
  assert.equal(r.status, 200); assert.deepEqual(await r.json(), { token_hash: 'tok123' });
  assert.deepEqual(f.calls.created[0].app_metadata, { chama_id: CH, chama_user_id: U, chama_member_id: M, chama_role: 'chairperson' });
  assert.deepEqual(f.calls.created[0].user_metadata, {});
  assert.equal(f.calls.created[0].email, emailFor(U, CH)); assert.equal(f.calls.links[0].type, 'magiclink');
});
test('wrong password is refused and no identity is touched', async () => {
  const f = fake(); const r = await handle(req({ phone: '0711', password: 'bad', chama_id: CH }), f.admin, cors);
  assert.equal(r.status, 401); assert.equal(f.calls.created.length + f.calls.links.length, 0);
});
test('chama the person does not belong to is refused', async () => {
  const f = fake(); const r = await handle(req({ phone: '0711', password: 'right', chama_id: 'c9999999-0000-0000-0000-000000000009' }), f.admin, cors);
  assert.equal(r.status, 403); assert.equal(f.calls.links.length, 0);
});
test('inactive member, expired or suspended licence refused', async () => {
  for (const x of [{ status: 'inactive' }, { license_status: 'expired' }, { license_status: 'suspended' }, { license_expiry: '2020-01-01' }]) {
    const f = fake({ memberships: [{ chama_id: CH, chama_member_id: M, role: 'member', status: 'active', license_status: 'active', license_expiry: null, ...x }] });
    const r = await handle(req({ phone: '0711', password: 'right', chama_id: CH }), f.admin, cors);
    assert.equal(r.status, 403, JSON.stringify(x)); assert.equal(f.calls.links.length, 0);
  }
});
test('existing identity gets its claims refreshed (role change)', async () => {
  const f = fake({ users: [{ id: 'u-1', email: emailFor(U, CH) }] });
  const r = await handle(req({ phone: '0711', password: 'right', chama_id: CH }), f.admin, cors);
  assert.equal(r.status, 200); assert.equal(f.calls.updated[0].id, 'u-1'); assert.equal(f.calls.updated[0].a.app_metadata.chama_member_id, M);
});
test('bad input and wrong method', async () => {
  const f = fake();
  assert.equal((await handle(req({ phone: '', password: 'right', chama_id: CH }), f.admin, cors)).status, 400);
  assert.equal((await handle(req({ phone: '1', password: 'right', chama_id: 'nope' }), f.admin, cors)).status, 400);
  assert.equal((await handle(req({}, 'GET'), f.admin, cors)).status, 405);
  assert.equal((await handle(req({}, 'OPTIONS'), f.admin, cors)).status, 200);
});
