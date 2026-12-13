-- Foundation security fix: role system, policy recursion, RPC exposure.
--
-- Problems fixed (all verified against the live database on 2026-12-13):
--   1. RLS policies on public.user_roles (and "Admins can view all profiles") queried
--      public.user_roles from inside a policy on public.user_roles. Postgres rejects every
--      such query with: 42P17 infinite recursion detected in policy for relation "user_roles".
--      Result: role lookups failed for every signed-in user, so the admin area was unusable.
--   2. public.get_users_with_profiles() is SECURITY DEFINER, had no caller check, and was
--      executable by the anonymous role through the public API (/rest/v1/rpc/...). Anyone on
--      the internet could list every member with their role and trust score.
--   3. public.assign_user_role() trusted a caller-supplied assigner_id (forgeable audit trail)
--      and did no permission check of its own.
--   4. public.get_user_role() existed twice; the zero-argument copy was an empty stub with no
--      RETURN, which also made the frontend's rpc('get_user_role') call ambiguous.
--   5. Every function in public was executable by `anon`.
--
-- Design: role checks live in a `private` schema. Supabase only exposes schemas listed in the
-- API settings (public by default), so functions here cannot be called through /rest/v1/rpc.
-- They are SECURITY DEFINER so they read user_roles without re-triggering its own policies.

-- ---------------------------------------------------------------------------
-- 1. Private helpers
-- ---------------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS private;
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated, service_role;

CREATE OR REPLACE FUNCTION private.has_role(_user_id uuid, _role text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = _user_id AND ur.role = _role
  );
$$;

CREATE OR REPLACE FUNCTION private.is_admin(_user_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = _user_id AND ur.role IN ('admin', 'super_admin')
  );
$$;

REVOKE ALL ON FUNCTION private.has_role(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.is_admin(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.has_role(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION private.is_admin(uuid) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 2. Rebuild user_roles policies (non-recursive, authenticated only)
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "Users can view their own roles" ON public.user_roles;
DROP POLICY IF EXISTS "Admins can view all roles" ON public.user_roles;
DROP POLICY IF EXISTS "Super admins can manage all roles" ON public.user_roles;

CREATE POLICY "Users can view their own roles"
  ON public.user_roles FOR SELECT TO authenticated
  USING ((SELECT auth.uid()) = user_id);

CREATE POLICY "Admins can view all roles"
  ON public.user_roles FOR SELECT TO authenticated
  USING (private.is_admin((SELECT auth.uid())));

-- Only a super_admin may insert, change or remove roles. Nobody can grant themselves a role.
CREATE POLICY "Super admins can manage roles"
  ON public.user_roles FOR ALL TO authenticated
  USING (private.has_role((SELECT auth.uid()), 'super_admin'))
  WITH CHECK (private.has_role((SELECT auth.uid()), 'super_admin'));

-- profiles had a recursion-prone admin policy as well.
DROP POLICY IF EXISTS "Admins can view all profiles" ON public.profiles;
CREATE POLICY "Admins can view all profiles"
  ON public.profiles FOR SELECT TO authenticated
  USING (private.is_admin((SELECT auth.uid())));

-- ---------------------------------------------------------------------------
-- 3. Role-aware RPCs
-- ---------------------------------------------------------------------------
-- Remove the empty zero-argument stub that shadowed the real function.
DROP FUNCTION IF EXISTS public.get_user_role();

-- A user can read their own role; admins can read anyone's. Others get NULL.
CREATE OR REPLACE FUNCTION public.get_user_role(user_id uuid DEFAULT auth.uid())
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT CASE
    WHEN $1 IS NULL THEN NULL
    WHEN $1 <> auth.uid() AND NOT private.is_admin(auth.uid()) THEN NULL
    ELSE COALESCE(
      (SELECT ur.role FROM public.user_roles ur
        WHERE ur.user_id = $1
        ORDER BY CASE ur.role
          WHEN 'super_admin' THEN 1
          WHEN 'admin' THEN 2
          WHEN 'moderator' THEN 3
          ELSE 4
        END
        LIMIT 1),
      'user')
  END;
$$;

-- Admin-only member list. Returns no rows to anyone else. One row per user (highest role).
CREATE OR REPLACE FUNCTION public.get_users_with_profiles()
RETURNS TABLE(id uuid, pseudonym text, bio text, trust_score numeric,
              care_points_balance integer, created_at timestamptz, role text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT p.id, p.pseudonym, p.bio, p.trust_score, p.care_points_balance, p.created_at,
         COALESCE(
           (SELECT ur.role FROM public.user_roles ur
             WHERE ur.user_id = p.id
             ORDER BY CASE ur.role
               WHEN 'super_admin' THEN 1
               WHEN 'admin' THEN 2
               WHEN 'moderator' THEN 3
               ELSE 4
             END
             LIMIT 1),
           'user') AS role
  FROM public.profiles p
  WHERE private.is_admin(auth.uid())
  ORDER BY p.created_at DESC;
$$;

CREATE OR REPLACE FUNCTION public.get_users_with_roles()
RETURNS TABLE(user_id uuid, pseudonym text, role text, assigned_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT ur.user_id, p.pseudonym, ur.role, ur.assigned_at
  FROM public.user_roles ur
  LEFT JOIN public.profiles p ON p.id = ur.user_id
  WHERE private.is_admin(auth.uid())
  ORDER BY ur.assigned_at DESC;
$$;

-- Replace the forgeable 3-argument version. The assigner is always the authenticated caller.
--   * admin or super_admin may grant 'moderator' or 'user'
--   * only super_admin may grant 'admin' or 'super_admin'
DROP FUNCTION IF EXISTS public.assign_user_role(uuid, text, uuid);

CREATE OR REPLACE FUNCTION public.assign_user_role(target_user_id uuid, new_role text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  caller uuid := auth.uid();
BEGIN
  IF caller IS NULL THEN
    RAISE EXCEPTION 'Not authenticated' USING ERRCODE = '28000';
  END IF;

  IF new_role NOT IN ('super_admin', 'admin', 'moderator', 'user') THEN
    RAISE EXCEPTION 'Invalid role: %', new_role USING ERRCODE = '22023';
  END IF;

  IF new_role IN ('super_admin', 'admin') THEN
    IF NOT private.has_role(caller, 'super_admin') THEN
      RAISE EXCEPTION 'Only a super admin can grant the % role', new_role USING ERRCODE = '42501';
    END IF;
  ELSIF NOT private.is_admin(caller) THEN
    RAISE EXCEPTION 'Insufficient privileges' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = target_user_id) THEN
    RAISE EXCEPTION 'Target user not found' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.user_roles (user_id, role, assigned_by)
  VALUES (target_user_id, new_role, caller)
  ON CONFLICT (user_id, role)
  DO UPDATE SET assigned_at = now(), assigned_by = caller;
END;
$$;

-- ---------------------------------------------------------------------------
-- 4. Function privileges: nothing is callable anonymously
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.get_user_role(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_users_with_profiles() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_users_with_roles() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_user_role(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_user_role(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_users_with_profiles() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_users_with_roles() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.assign_user_role(uuid, text) TO authenticated, service_role;

-- Trigger functions and housekeeping functions are never meant to be called via the API.
-- (Triggers do not need EXECUTE on the function at fire time.)
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.generate_tool_qr_code() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_time_credits() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.cleanup_expired_oauth_states() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.calculate_network_density() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_solidarity_metrics() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_network_density() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_solidarity_metrics() TO authenticated, service_role;

-- Future functions created in public should not be anonymously executable by default.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE EXECUTE ON FUNCTIONS FROM anon;
