/// <reference types="vite/client" />

interface ImportMetaEnv {
  /** Supabase project URL for this environment, e.g. https://<ref>.supabase.co */
  readonly VITE_SUPABASE_URL: string;
  /** Supabase publishable (anon) key. Safe to ship to browsers; protected by row-level security. */
  readonly VITE_SUPABASE_PUBLISHABLE_KEY: string;
}

interface ImportMeta {
  readonly env: ImportMetaEnv;
}
