> Superseded 2026-12-31 by founder seats — see docs/FOUNDER-SEATS.md.

# TyRQ circles (2026-12-31)

Stacked on yes/no onboarding PR #11. Apply migration
`20261231090000_qr_circles.sql` AFTER `20261231080000_qr_yesno_onboarding.sql`.

A circle is a named group of people who scanned one code, with its own
destination/sequence steps. Dashboard: code → **Circles** tab (create, rename,
steps, members, delete); **Scans & people** shows each person's circle and
lets the owner assign/move/remove. One circle per person per code — assigning
to another circle moves them and resets their place.

Resolution order on scan:
1. Paused code
2. Person-specific destination (e.g. Angie — never interrupted)
3. Yes/no onboarding (new scanners only; existing people grandfathered)
4. Circle sequence — each member keeps their own place, restart or stay
5. Everyone sequence (Destination & steps)

Free model: creating/editing a circle is the `circles` function — one time on
forever-free, all access paid ($9.99/mo, 10 codes). Assigning/removing
members and deleting a circle stay open so setup can finish. Billing checkout
is still coming soon; nothing faked.

Release: Brad exact approval → apply onboarding migration (PR #11) → apply
circles migration → merge → deploy → device proof: two circle members,
one outsider, Angie rescan.
