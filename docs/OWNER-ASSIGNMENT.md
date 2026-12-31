# MyQR owner assignment + step confirmation

Brad, 2026-12-31: when they scan and sign up, owner gets a notification
that moment, sees name and contact in the database, selects their
Purpose or Circle and Sequence, scanner gets "Account setup complete",
is taken to the reason they scanned, and owner analytics show progress /
sequence position. Plus: a step is confirmed when the instruction/data
was delivered, scanned, and the viewing entity accessed it (employee
process steps).

## Logic

1. Result-first unchanged: scan → Purpose → immediate result, no setup.
2. Identity claim (name/contact/opt-in, bonus QR) stamps the person
   `assignment_status = pending` and inserts an owner alert that moment.
3. Owner dashboard alert inbox (polls every 30s, toast on new pending):
   name, contact, code, Purpose chosen, step position. **Delivery is
   in-app only** — no email/text/push sender exists in this repo yet;
   owner tap-to-Email/Text links are on the alert and People card.
   Do not claim email/text notification until a sender is built.
4. People card (pending first): assign **Purpose**, **Circle**,
   **Sequence** (everyone / circle / purpose / person), start step →
   `qr_dash_assign` sets membership + place, status `assigned`,
   alert read.
5. Scanner claim page: "Account setup complete" + waiting message,
   polls `qr_assignment_status` every 4s; on assigned, shows Purpose
   and takes them to the reason they scanned (Purpose/person link, else
   back to the code). Continue-now always available — never blocked.
6. Analytics per person: assignment status, Purpose/Circle/Sequence,
   progress step X of Y + % bar, next step, scans, last seen.
7. Identified people before this migration (Angie/brad1) are
   grandfathered `complete` — never interrupted.

## Step confirmation (employee process)

Per person per step (`qr_step_events`): **delivered_at** and
**scanned_at** stamped server-side from the scan row; **viewed_at**
beacon when the step page renders; **confirmed_at** when the viewing
entity presses "Confirm — I accessed it" (or Continue on a link step).

- Dashboard Sequence 1-10 tab toggle: **require_step_confirm**.
  On: scanning delivers the step but position does not advance;
  confirmed access advances `next_step` (everyone + circle).
  Off (default): position advances on scan, confirmation still recorded.
- People analytics lists every step with all four timestamps.
- Honest limit: a destination link's own page cannot beacon back
  cross-origin; confirmation for link steps is the Continue press on
  our step page. Message/instruction steps confirm in place.

## Go-live gate

Stacked on PR #18 (result-first). Migration
`20261231130000_qr_owner_assignment.sql` applies after
`20261231120000`, then merge + deploy — Brad exact approval after
screenshots. Until live, /tools labels Owner assignment **In progress**.

## Test plan

1. Fresh phone scan brad1 → result, no ask. Claim bonus → owner
   dashboard alert appears with name/contact within 30s.
2. Owner assigns Purpose + Circle + circle sequence start 1 →
   scanner page flips to "Account setup complete" → reason delivered.
3. People card: progress/position correct; rescan advances.
4. Employee code: toggle step confirmation on, scan step 1, rescan
   (same step), press Confirm, rescan (step 2). Analytics shows
   delivered/scanned/viewed/confirmed timestamps for step 1.
5. Angie rescan → untouched, no pending assignment.

## Standard account persistence (all accounts)

- Claim links person ↔ account (`qr_people.account_user_id`), own QR +
  sandbox + position preserved across sign-out/sign-in.
- Return scan on a known device: "Welcome back, <name> — step X of Y,
  place preserved", dashboard + sign-in links. `qr_return_status`
  returns account/own-code/position, never contact values.
- Dashboard session token saved on device, 90-day sessions; sign-in
  path `/dashboard?signin=1` from every scan page.
- Password reset: request (generic answer, hashed 1-hour token) +
  `/dashboard?reset=<token>` form + signed-in change password.
  **Email delivery of the reset link is not connected yet** (no sender
  in repo) — labeled in UI, not claimed live.
- Test: fresh claim → own QR → sign out → return scan recognized,
  position kept → sign in → dashboard/own QR intact → reset token →
  new password signs in, old sessions revoked.
