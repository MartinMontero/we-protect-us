# Environments, database changes and first-admin setup

## One Supabase project per environment
| Environment | Supabase project | Status |
|---|---|---|
| Local / dev | any scratch project, or the production project until staging exists | in use |
| Staging | **not created yet** (creating a project is a billing decision) | missing |
| Production | `sedwmymsmgykmunpqmdy` ("Mutual aid app", us-east-2) | restored 2026-12-13, no users yet |

The app reads two build-time variables (see `.env.example`): `VITE_SUPABASE_URL` and
`VITE_SUPABASE_PUBLISHABLE_KEY`. There is no hardcoded fallback; a build without them fails
with a clear message. Local: copy `.env.example` to `.env.local`. Hosting/CI: set them as
build variables per environment. Never put a `service_role` key in a `VITE_` variable;
anything with that prefix is shipped to every browser.

## Database changes
- All schema changes are SQL files in `supabase/migrations/`, applied in filename order.
- The two migrations dated `20261213*` were applied to the live project on 2026-12-13.
- Known drift: the live migration history (17 entries, UUID names) does not match the
  original 15 repo files by name. Contents were equivalent; the live project has three
  early entries with no repo file. Do not rely on filename matching until a staging project
  is rebuilt from the repo and diffed against production.
- Never grant `EXECUTE` on a `public` function to `anon` unless it is meant to be public.
  New functions in `public` no longer get anonymous execute by default. Role-check helpers
  live in the `private` schema, which the API does not expose.

## First super admin (one time per environment)
Nobody can grant roles until a super admin exists, by design. Sign up in the app, then run
`supabase/bootstrap/grant_super_admin.sql` (edit the email) in the Supabase SQL editor.
Later roles are assigned in the admin area. Rules enforced in the database:
admins can grant `moderator`/`user`; only super admins can grant `admin`/`super_admin`;
the assigner recorded is always the signed-in caller.

## Checks that run on every pull request
`npm run check` = strict typecheck, lint (no errors, warnings capped at the current 107),
production build. Run it locally before pushing.
