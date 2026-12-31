> Superseded 2026-12-31 by founder seats — see docs/FOUNDER-SEATS.md.

# TyRQ default yes/no onboarding (2026-12-31)

Brad direction: each new person who scans has an account/sequence of their
own; a default sequence dictated by yes/no onboarding into how the whole
thing works; they set it up sequentially through itself, then use it and
make it their own with their own codes.

## Flow (every sandbox/code, owner can turn off per code)

1. First scan: name + email-or-text contact + opt-in wording, Open.
2. Yes/no setup, one question at a time, progress saved per person/code:
   - `tour_dynamic` — printed code never changes, destination can.
     No = skip setup, straight to owner destination/sequence.
   - `tour_sequence` — each scan moves to that person's next step.
     No = skip to destination.
   - `want_messages` — QR inbox (Send) preference. No is honored:
     owner Send to that person is blocked server-side. Either answer
     continues.
   - `want_own_code` — forever-free one code, assigned name, live scan
     count, each function one time; paid $9.99/mo 10 codes. No = done,
     destination next.
   - `want_account` — free dashboard account. No = done, destination.
   - `account` — real signup/sign-in, name/contact prefilled from join
     (phone joiners add an email; dashboard signs in with email).
     On success the template free code is created/shown with black-and-
     white QR + link, dashboard button, and Continue to scanned code.
     Existing email switches to sign-in. Nothing is faked.
3. Owner sequence then runs from that person's own `next_step`;
   onboarding never advances it. Answer taps don't count as scans;
   a fresh scan presenting onboarding counts once as kind `onboarding`.

## Order and exceptions

Person-specific destination > onboarding > owner sequence. An exception
destination (Angie → Ed Bassmaster) is never interrupted; onboarding
resumes only if that destination is cleared. People who existed before
the migration are grandfathered `skipped` (legacy), as are anonymous
scanners on ask-name-off / rotate codes. Returning mid-setup scanners
resume at their current question; finished questions never repeat.
Double-tapped/stale answers are ignored (server only accepts the
current key).

## Owner view

Dashboard People shows setup status, yes/no answers, and their own code
slug. Edit tab has the per-code yes/no setup toggle
(`qr_codes.onboarding_enabled`, default on).

## Release order (Brad exact approval required)

1. Apply `supabase/migrations/20261231080000_qr_yesno_onboarding.sql`
   in Supabase omega-qr (`vysxyywwucjexhlmxqfu`) SQL Editor.
   New `qr_scan_v2` keeps old callers working via defaulted params.
2. Merge PR, deploy Vercel production, verify qr.omegaui.com.
3. Fresh-person test on brad1: join → yes/no tour → own code →
   Continue lands Thanks; scan again Tools; Angie rescan still lands
   her destination.
