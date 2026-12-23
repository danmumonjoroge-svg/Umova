// supabase/functions/chama-session/index.ts
// Deploy:  supabase functions deploy chama-session
// Secrets: none to add by hand. SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided to the function by Supabase.
// NEVER put the service-role key in the Chama app, Vercel, or any REACT_APP_ variable.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { handle } from './core.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

Deno.serve((req) => {
  const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false, autoRefreshToken: false } });
  return handle(req, admin as any, cors);
});
