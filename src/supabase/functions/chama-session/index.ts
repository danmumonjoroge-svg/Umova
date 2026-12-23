// chama-session: ONE FILE version for pasting into the Supabase dashboard editor (core.ts + index.ts merged).
// Settings: turn OFF 'Verify JWT' for this function. Do not put the service-role key anywhere else.
// supabase/functions/chama-session/index.ts
// Deploy:  supabase functions deploy chama-session
// Secrets: none to add by hand. SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided to the function by Supabase.
// NEVER put the service-role key in the Chama app, Vercel, or any REACT_APP_ variable.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

// Core of the chama-session function. No Deno imports here so it can be tested in Node with a fake client.
// Flow: phone + password + chama_id  ->  checks via the database  ->  a one-time token the browser exchanges for a real
// Supabase session whose app_metadata carries chama_id, chama_user_id, chama_member_id. Only this function (service role)
// can write app_metadata, so the claims cannot be forged by a user.

const OFFICIAL_OR_MEMBER = ['member', 'admin', 'chairperson', 'treasurer', 'secretary', 'welfare_officer'];

type Admin = {
  rpc: (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: any }>;
  auth: { admin: {
    listUsers: (a: { page: number; perPage: number }) => Promise<{ data: any; error: any }>;
    createUser: (a: any) => Promise<{ data: any; error: any }>;
    updateUserById: (id: string, a: any) => Promise<{ data: any; error: any }>;
    generateLink: (a: any) => Promise<{ data: any; error: any }>;
  } };
};

const json = (status: number, body: unknown, cors: Record<string, string>) =>
  new Response(typeof body === 'string' ? body : JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': typeof body === 'string' ? 'text/plain' : 'application/json' } });

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// One auth identity per (chama user, chama), so two chamas open at once can never swap claims on token refresh.
const emailFor = (userId: string, chamaId: string) => `chama-${userId}-${chamaId}@chama.umova.invalid`;

async function handle(req: Request, admin: Admin, cors: Record<string, string>): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json(405, 'Use POST', cors);

  let b: any;
  try { b = await req.json(); } catch { return json(400, 'Send phone, password and chama_id', cors); }
  const phone = String(b?.phone ?? '').trim();
  const password = String(b?.password ?? '');
  const chamaId = String(b?.chama_id ?? '');
  if (!phone || !password || password.length > 200 || phone.length > 30 || !UUID.test(chamaId)) return json(400, 'Send phone, password and chama_id', cors);

  // 1) same password check the app already uses
  const auth = await admin.rpc('authenticate_user', { p_phone: phone, p_password: password });
  if (auth.error || !auth.data || !auth.data[0]) return json(401, 'Incorrect phone number or password', cors);
  const userId: string = auth.data[0].user_id;

  // 2) the person must belong to THIS chama, be active, and the chama must be licensed
  const ms = await admin.rpc('get_user_memberships', { p_user_id: userId });
  if (ms.error) return json(500, 'Could not check your chama. Try again.', cors);
  const m = (ms.data || []).find((x: any) => x.chama_id === chamaId);
  if (!m || (m.status && m.status !== 'active')) return json(403, 'You are not an active member of that chama', cors);
  if (m.license_status !== 'active' && m.license_status !== 'trial') return json(403, 'This chama licence is not active', cors);
  if (m.license_expiry && new Date(m.license_expiry) < new Date(new Date().toDateString())) return json(403, 'This chama licence has expired', cors);

  // 3) find or create the identity for this (user, chama), set claims, mint a one-time sign-in token
  const email = emailFor(userId, chamaId);
  const claims = { chama_id: chamaId, chama_user_id: userId, chama_member_id: m.chama_member_id, chama_role: m.role };
  const created = await admin.auth.admin.createUser({ email, email_confirm: true, app_metadata: claims, user_metadata: {} });
  if (created.error) {
    // already exists: look it up and refresh the claims (role may have changed since last time)
    let found: any = null;
    for (let page = 1; page <= 20 && !found; page++) {
      const l = await admin.auth.admin.listUsers({ page, perPage: 1000 });
      if (l.error) return json(500, 'Could not start a secure session', cors);
      found = (l.data?.users || []).find((u: any) => u.email === email);
      if (!l.data?.users || l.data.users.length < 1000) break;
    }
    if (!found) return json(500, 'Could not start a secure session', cors);
    const up = await admin.auth.admin.updateUserById(found.id, { app_metadata: claims });
    if (up.error) return json(500, 'Could not start a secure session', cors);
  }
  const link = await admin.auth.admin.generateLink({ type: 'magiclink', email });
  const hashed = link.data?.properties?.hashed_token;
  if (link.error || !hashed) return json(500, 'Could not start a secure session', cors);
  return json(200, { token_hash: hashed }, cors);
}


const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

Deno.serve((req) => {
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false, autoRefreshToken: false } });
  return handle(req, admin as any, cors);
});
