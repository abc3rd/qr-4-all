# TyRQ — new Supabase build + transfer packet

New home: org **TyRQ QR** (free), project **omega-qr**, ref `vysxyywwucjexhlmxqfu`,
us-east-2, `https://vysxyywwucjexhlmxqfu.supabase.co`.
Old project `yszmfqpeszilkmzwigoq` is **not abandoned**: merge later by backup/export.

No secret belongs in chat, this file, or the repo. Database password, service-role
key, owner key: Brad enters / copies them only inside Supabase, Vercel env, and
`qr.omegaui.com/admin`.

## 1. Build schema in the new project (in this order)

Supabase dashboard → project omega-qr → SQL Editor. Run each file whole, in order:

1. `supabase/migrations/20261230072458_qr_scan_server.sql`
   Tables `qr_admin, qr_codes, qr_files, qr_steps, qr_people, qr_scans`; RLS on, no
   policies; RPCs `qr_scan, qr_admin_list/get/save/delete/reset/upload, qr_file`.
   This creates the single legacy owner key inside `qr_admin` (random, in-DB only).
2. `supabase/migrations/20261230073819_qr_person_controls.sql`
   `qr_jumps` + people/step/jump RPCs.
3. `supabase/migrations/20261230191500_qr_email_step.sql`
   Widens step kinds to include `email` (address in `qr_steps.url`, subject in
   `title`, prefilled message in `body`).
4. `supabase/migrations/20261230193000_qr_enterprise_sandboxes.sql`
   `qr_sandboxes, qr_sandbox_members, qr_claims`, `sandbox_id` on codes/files,
   `qr_admin_save_v2` (custom slug), `qr_my_sandbox`, `qr_sandbox_list`,
   `qr_claim_code` (hashed one-time claim token). Generic per owner.

Verify (SQL Editor, counts only):
```sql
select table_name from information_schema.tables
 where table_schema='public' and table_name like 'qr_%' order by 1;
select count(*) as codes from public.qr_codes;
select count(*) as scans from public.qr_scans;
```
Expect 9 qr_ tables, codes 0, scans 0 before seeding.

Retrieve the new owner key **inside the dashboard only**:
```sql
select key from public.qr_admin where id = 1;
```
Copy it straight into a password manager / the admin page. Never paste in chat.
Rotate it any time with:
```sql
update public.qr_admin
   set key = replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','')
 where id = 1;
```
Old browsers must then re-enter the new key at `/admin`.

## 2. Seed Brad's code (same printed QR, custom slug)

After Vercel points at the new project (step 3) and Brad opens `/admin` with the
new owner key, create the code with slug `brad1`, ask_name off, one email step:
address `alonza.curry@gmail.com`, subject `TyRQ test`. Via RPC that is
`qr_admin_save_v2(p_key, {name, slug:'brad1', mode:'personal', ask_name:false,
at_end:'stay', paused:false, steps:[{kind:'email', url:'alonza.curry@gmail.com',
title:'TyRQ test', body:''}]})`. Slug rules: 3–32 chars, lowercase/numbers/hyphens,
reserved words refused, taken slug refused. Every owner gets the same custom-slug
path; nothing is hardcoded to Brad.

## 3. Vercel env switch (qr.omegaui.com)

Current state verified: Vercel project `omega-qr`
(`prj_syg9hnNG346Zo9Ne9iuqFxDSRmsW`, team `cloud-connects`) has **no env vars**;
Supabase URL + publishable key are hardcoded in `api/_lib.js` and
`public/admin.html` pointing at the old project.

Switch, in order:
1. Merge the enterprise branch (env-driven config: `api/_lib.js` reads
   `SUPABASE_URL` / `SUPABASE_PUBLISHABLE_KEY`, admin page reads `/api/config`).
2. In Vercel project omega-qr → Settings → Environment Variables (Production):
   `SUPABASE_URL=https://vysxyywwucjexhlmxqfu.supabase.co` and
   `SUPABASE_PUBLISHABLE_KEY=<new project publishable key from Supabase dashboard>`.
   Publishable key is public by design; still set it in Vercel, not chat/repo.
3. Redeploy production, promote, confirm alias `qr.omegaui.com`.
4. Rollback = set the two env vars back to the old project values and redeploy.
   No DNS change. Old project stays untouched until merge is verified.

## 4. Verify (Brad's phone is the proof)

1. Scan the same custom QR → `https://qr.omegaui.com/r/brad1` → email step page,
   "Open my email app" → mailto to alonza.curry@gmail.com, subject TyRQ test.
2. Admin → code → Scans: one new scan row (time/device/place).
3. Change the email step destination, save, rescan same QR → new destination.
4. Pause the code, rescan → paused page. Unpause, rescan → email step again.
5. Second sandbox isolation: sign up a second owner, confirm empty list and no
   access to Brad's code; claim flow moves a legacy code only with its token.
Only then claim live redirect + analytics + pause proven.

## 5. Old-data merge later (backup/export, preferred)

When login access to old project `yszmfqpeszilkmzwigoq` allows:
1. Export: `pg_dump` the old public qr_ tables (data-only, `--no-owner
   --no-privileges`) or Supabase dashboard backup. Store the dump encrypted,
   outside chat/repo. It contains the old owner key and scan/people data.
2. Restore into a staging schema in the new project first (never straight over
   live tables): load into `merge_old.*`, then copy with dedupe:
   - Codes: match on `slug`. Slug already in new (e.g. `brad1`) wins for live
     destination; old row's steps/people/scans merge under the surviving code id.
     Slugs only in old insert as-is, preserving slug, mode, paused, created_at.
   - Steps: replace only when the surviving code has no steps; else keep new and
     archive old steps in the merge report.
   - People: dedupe on `(code_id, name_key)` then `(code_id, device_id)`;
     keep max scan_count, latest last_seen, furthest next_step.
   - Scans/analytics: insert all old scans remapped to surviving code/person ids;
     dedupe exact `(code_id, person_id, at, position)` duplicates. Analytics
     history is preserved, never reset.
   - Files: copy `qr_files` rows, remap `qr_steps.file_id`.
   - Jumps: drop expired/used; copy live tokens only if still needed.
3. Verify counts before/after per table and per slug; spot-scan 3 old slugs.
4. Owner keys: do **not** import the old `qr_admin.key`. Rotate: new key stays,
   old key dies with the old project. Anyone holding the old key re-enters the new.
5. Keep old project read-only until counts + scans verify, then retire it.

## Per-user signup/claim design (enterprise)

- Supabase Auth email+password (magic link optional) per owner; first sign-in
  `qr_my_sandbox()` creates that owner's sandbox. Codes/files carry `sandbox_id`;
  list/read/write RPCs join `qr_sandbox_members` on `auth.uid()`, so sandboxes
  cannot see each other. Roles owner/editor/viewer for team sandboxes.
- Legacy codes (sandbox_id null) are claimable once via `qr_claim_code` with a
  one-time token; only its SHA-256 hash is stored, 7-day expiry.
- Legacy single owner key remains as transition/admin path; retire it once every
  code has a sandbox and Brad confirms.
- Usage governance next: per-sandbox code/scan/file quotas checked in save/scan
  RPCs; audit log table for owner actions. Not in this slice.
