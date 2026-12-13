-- One-time operator script: create the FIRST super admin of an environment.
--
-- Why this is not a migration: nobody can grant roles until a super admin exists
-- (public.user_roles is writable only by super admins, and public.assign_user_role()
-- requires one). The first grant therefore has to come from outside the app, by someone
-- with database owner access. Deliberately NOT automated ("first user to sign up becomes
-- admin" is a takeover risk on a public signup form).
--
-- How to run: sign up normally through the app first, then run this in the Supabase SQL
-- editor for the target project (it runs as the database owner, which bypasses row-level
-- security). Replace the email, run once, and do not commit the edited copy.
--
-- After that, further roles are assigned in the app's admin area (or with
-- select public.assign_user_role('<user uuid>', 'admin');) while signed in as that super admin.

insert into public.user_roles (user_id, role, assigned_by)
select u.id, 'super_admin', u.id          -- assigned_by is NOT NULL; self-assigned by the operator
from auth.users u
where lower(u.email) = lower('REPLACE-WITH-YOUR-EMAIL@example.org')
on conflict (user_id, role) do nothing
returning user_id, role, assigned_at;
-- Zero rows returned means no account has that email: sign up first, or check the spelling.
