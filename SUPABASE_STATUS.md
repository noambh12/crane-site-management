# CraneOps live readiness

- Project: `pyartaewcshdbrpqxmxi`.
- Owner explicitly approved function hardening and temporary live acceptance fixtures.
- Applied migration: `20261106150903_harden_craneops_function_access`.
- All six exposed SECURITY DEFINER warnings were removed; the security advisor returned no findings after the change.
- Privileged implementations and trigger helpers are in `private`; three compatible invoker RPCs remain in `public`.
- The private schema is not exposed through the Data API (HTTP 406/PGRST106), and anonymous reads of all seven application tables return HTTP 401.
- 90 live SQL acceptance checks passed, using authenticated/anonymous PostgreSQL roles and synthetic JWT identity fixtures. This verifies the actual grants, RLS, constraints, RPCs and triggers on the hosted database; it does not claim real email/password login or email delivery testing.
- Every live test fixture ran inside a rolled-back transaction. Follow-up counts confirmed zero Auth users and zero rows in all seven application tables.
- Email/password is enabled; automatic email confirmation is off (email verification required).

## Private application

The owner explicitly approved owner-only hosting. The private URL is included in the owner handoff rather than this public source repository.

The deployed access policy allows one owner account, no groups and no external visitors. An unauthenticated request returned HTTP 401. Source was saved to the hosting service's private repository; no merge was performed in `noambh12/crane-site-management`.

The hosted static browser application renders the existing authenticated CraneOps React components. It contains a public Supabase publishable key, no administrator credentials and no demo fixtures. The development-only offline demo remains separate.

## Remaining owner setup

In Supabase Authentication → URL Configuration, set Site URL and allow the exact redirect URL:

`<the owner-private Site URL from the handoff>`

These Auth URL settings were not changed by the available database tools. Then open the private Site with the owning ChatGPT account, create a CraneOps account, verify its email and create the first company. Signup/email confirmation and login require the owner's participation; no real account was created on their behalf.

Do not rerun the original table creation migration or the already-applied hardening SQL. New hosted schema changes need a separately reviewed migration and owner approval. No service-role/secret key is required by the frontend.
