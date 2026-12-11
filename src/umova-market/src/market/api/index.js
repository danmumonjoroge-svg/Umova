import { createDemoAdapter } from './demoAdapter.js';
import { createSupabaseAdapter } from './supabaseAdapter.js';
const url = import.meta.env.VITE_SUPABASE_URL, key = import.meta.env.VITE_SUPABASE_ANON_KEY;
export const api = url && key ? createSupabaseAdapter(url, key) : createDemoAdapter();
