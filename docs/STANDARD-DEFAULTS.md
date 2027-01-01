# MyQR standard defaults — every code, every sandbox

Brad, 2026-12-31. A fresh scanner on any code gets the standard flow:
Purpose buttons first, Sequence 1-10 onboarding, bonus own-QR claim
after the result. No code is special; no account is an example.

## How it works

- **Creation seeds.** Trigger `qr_codes_seed_defaults` fires on every
  `qr_codes` insert — template code at signup, dashboard-created codes,
  any future insert path. It seeds:
  - Purpose buttons: Tools, Dashboard, Offer, Help (editable/deletable
    in the dashboard Purpose tab; destinations are MyQR's own pages,
    nothing invented).
  - Sequence 1-10 slots from `qr_sequence10_defaults()` (Welcome …
    Dashboard), editable fill-in-the-blank in Sequence 1-10.
- **Old codes seed on first scan.** Codes created before this migration
  (0 Purpose / 0 slots — the legacy "Thanks for scanning" landing) are
  seeded once by `qr_ensure_code_defaults`, called from `api/scan.js`
  before `qr_scan_v3`, so the same scan already shows Purpose.
- **Once only.** `qr_codes.defaults_seeded_at` stamps the seed. If the
  owner deletes every Purpose button or turns steps off afterwards,
  they stay deleted/off — defaults never resurrect.
- **Never overwrites.** Existing Purpose buttons, saved slots, people,
  person destinations, circles and places are untouched; seeding only
  fills a completely empty Purpose list / slot list.
- **Concurrency.** The seed takes the code row lock, so simultaneous
  first scans seed exactly once.

Brad's brad1 demo seed (PR #20) is separate and idempotent with this:
whichever applies first fills brad1, the other finds buttons/slots
present and skips.

## Apply order

After `20261231130000_qr_owner_assignment.sql`:
`20261231140000_qr_standard_defaults.sql`, then merge/deploy.
`api/scan.js` tolerates the RPC being absent before the migration.

## Test

Fresh account → template code already has 4 Purpose buttons + 10 slots.
New dashboard code → same. Legacy code with 0/0 → first anonymous scan
shows Purpose, Continue shows slot 1 Welcome, bonus claim present.
Delete all Purpose buttons → rescan does not bring them back.
