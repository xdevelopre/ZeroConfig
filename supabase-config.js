// ZERO Config public Supabase client configuration.
// Only the publishable key belongs in browser code. Never add a service_role/secret key here.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';
export const SUPABASE_URL = 'https://dutxglpthjdpyurycbuj.supabase.co';
export const SUPABASE_PUBLISHABLE_KEY = 'sb_publishable_54jWUWVqyO004QzA94uKBw_C7OaKjSr';
export const supabase = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
});
