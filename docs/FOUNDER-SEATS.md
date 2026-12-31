# MyQR founder seats (Brad, 2026-12-31)

- **Founder access: free, all functions/features, 3 QR codes.**
- **First 100 founder accounts/sandboxes only.** Counter everywhere shows
  real remaining seats as `remaining/100 left` from `qr_founder_status()`
  (e.g. 73 claimed = `27/100 left`). Never a fake number.
- Existing accounts grandfathered as founders, oldest first, counted in 100.
- Custom slugs, full analytics, circles, Send, person destinations,
  sequential steps: all open, no each-function-once gating for founders.
- After 100: signup joins `qr_waitlist`, no account/code created, no charge.
  Paid $9.99/mo for 10 codes, extra $2.50/mo each, remains coming soon;
  billing is not faked.
- Server enforcement: `supabase/migrations/20261231100000_qr_founder_seats.sql`
  (apply after onboarding + circles migrations). Seat claim is advisory-locked
  in `qr_auth` so concurrent signups cannot oversell seat 100.
