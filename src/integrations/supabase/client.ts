import { createClient } from '@supabase/supabase-js';
import type { Database } from './types';

// The Supabase project is chosen per environment (local, staging, production) through
// build-time variables. There is deliberately no hardcoded fallback: a build with missing
// variables must fail loudly rather than quietly talk to the wrong database.
// See .env.example and docs/ENVIRONMENTS.md.
const SUPABASE_URL = import.meta.env.VITE_SUPABASE_URL;
const SUPABASE_PUBLISHABLE_KEY = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY;

if (!SUPABASE_URL || !SUPABASE_PUBLISHABLE_KEY) {
  throw new Error(
    'Missing VITE_SUPABASE_URL or VITE_SUPABASE_PUBLISHABLE_KEY. ' +
      'Copy .env.example to .env.local and fill in the values for your environment.'
  );
}

// Import the supabase client like this:
// import { supabase } from "@/integrations/supabase/client";
export const supabase = createClient<Database>(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY);
