-- The create-post flow (src/hooks/useMutualAidPosts.ts) inserts `tags` and `contact_info`,
-- and PostCard / PostDetails render them, but neither column existed in the live database,
-- so every post insert failed with PGRST204 (column not found in schema cache).
-- The mismatch was invisible while TypeScript ran in non-strict mode.

ALTER TABLE public.mutual_aid_posts
  ADD COLUMN IF NOT EXISTS tags text[] DEFAULT '{}'::text[],
  ADD COLUMN IF NOT EXISTS contact_info text;

-- contact_info is personal data. The old read policy was `USING (true)` for every role,
-- including logged-out visitors, which would have exposed it publicly. Every page that reads
-- this table already sits behind sign-in, so restrict reads to authenticated users.
DROP POLICY IF EXISTS "Mutual aid posts are viewable by everyone" ON public.mutual_aid_posts;
CREATE POLICY "Mutual aid posts are viewable by signed-in members"
  ON public.mutual_aid_posts FOR SELECT TO authenticated
  USING (true);
