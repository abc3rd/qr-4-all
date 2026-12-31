# MyQR Purpose buttons

Brad, 2026-12-31: after the universal signup/start page, the scanner
presses a Purpose button for the reason they scanned and goes straight to that
scan result.

## How it works

1. Scan → universal start: name + email-or-text contact + opt-in wording,
   press **Open** (unchanged).
2. If the code has enabled purpose buttons, the scanner sees
   **Purpose** with owner-set buttons:
   *Menu · Directions · Offer · Help · Contact…* — any labels the owner writes.
3. Pressing a button delivers that path's result immediately.
4. Every choice is recorded per person and per scan; the owner's
   first-new-person alert includes the chosen path, the dashboard Purpose
   tab shows per-button choice counts and latest choices, and each
   person card shows their last chosen path.

## Path result types

- **Web link** — redirect to a destination.
- **Message page** — headline + message (+ optional button link).
- **Email / Text / Call** — opens the scanner's app ready to send/call.
- **Normal steps (sequence)** — the code's Destination & steps sequence,
  at that person's own place.
- **Circle sequence** — choosing it joins that circle and delivers the
  circle sequence at their own place.

## Resolution order (decided)

Paused > universal identity/opt-in > **scan-path choice** (a
person-specific destination appears as its own button —
it no longer silently overrides) > yes/no onboarding > circle >
everyone sequence.

- Onboarding never blocks the reason they scanned: it is a
  "Set up my own code" button on the choice screen and after message
  results, and resumes until finished.
- "Continue as usual" is always offered: onboarding (if pending), then
  circle/everyone steps.
- Codes with **no enabled paths behave exactly as before** — person
  destination first, onboarding, circle, everyone steps.
- Presenting the choice counts as the scan; pressing a button does not
  double-count. The scan row is stamped with the chosen path label.

## Owner dashboard

Per code, **Purpose** tab: create/edit/delete buttons — label, order,
enabled, result type and destination. Optional starter buttons
(Menu/Directions/Offer/Help) are added as editable message paths; the
owner fills in each result and saves. Nothing is pre-filled with
invented destinations. Same capability in every sandbox; founder/paid
all functions open.

## Go-live gate

Migration `20261231110000_qr_scan_paths.sql` must be applied (after
founder seats) and this PR merged/deployed, with Brad's exact approval.
Until then `/tools` labels Purpose **In progress**.
