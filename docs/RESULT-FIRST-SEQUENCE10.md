# MyQR result-first + Sequence 1-10

Brad, 2026-12-31: no setup required just to scan someone else's code and
see/use it. Their own QR is a bonus they learn about after using the
scanned code's sequence. Plus a 10-step default onboarding sequence with
simple fill-in-the-blank step assignment.

## Logic

1. Scan → **Purpose** buttons (if owner set them) → immediate result.
   No name, contact, account, or setup required to use the code.
2. No Purpose buttons → destination/sequence step immediately.
3. Anonymous device token (cookie) keeps sequence place on rescan.
   Owner sees scan count + Purpose chosen, anonymous.
4. After using the result/sequence: **Bonus: claim your own QR** button.
   Claim = name + email-or-text contact + opt-in → account/password →
   own code (founder seat rules unchanged). "No thanks — just use this
   code" always available.
5. Identity-only features never block the result:
   - Person destination: identified people only (Angie/brad1 preserved;
     appears as its own Purpose button, or direct when no buttons).
   - Send inbox: needs name/contact so owner knows who is writing.
   - Circles: anonymous device membership works; owner assignment and
     named membership after identify/claim.
   - Owner alert: on identify/claim (first named person), with Purpose.

## Sequence 1-10 fill-in-the-blank

Dashboard → **Sequence 1-10** tab per code. Default teaching sequence:
1 Welcome · 2 Your place is saved · 3 Purpose · 4 Bonus: your own QR ·
5 Change destination · 6 Sequence steps · 7 Circles · 8 Send messages ·
9 Pause/protect · 10 Dashboard.

Each step assignment: type (**destination / message / Purpose / circle /
off**), title, message/teaching text, destination/button-link blank,
circle pick when needed. Reorder ↑ ↓, save all 10. Saved slots replace
legacy everyone steps for that code; codes with no saved slots keep
legacy steps. Same in every sandbox; founder all functions.

## Go-live gate

Migration `20261231120000_qr_result_first_sequence10.sql` after scan
paths, PR merge + deploy — Brad exact approval after showing screenshots.
Until then `/tools` labels Sequence 1-10 **In progress**; result-first
copy goes live only with deploy.

## Test plan — Connie / new person

1. Fresh phone (never scanned brad1): scan → Purpose/result immediately,
   no name/contact asked. Record time-to-result.
2. Pick a Purpose → correct result. Owner dashboard: scan +1, Purpose
   counted, person shows anonymous/no name.
3. Rescan → next sequence step (place kept). Rescan again → bonus claim
   button appears.
4. Tap bonus → name/contact → account → own QR shown, founder seat
   counter moves by 1. Scan own QR → works.
5. Angie rescan brad1 → her destination still hers, not interrupted.
6. Brad dashboard: Sequence 1-10 defaults load, change step 1 to a
   destination, save, rescan on test phone → new step 1 delivered.
7. Send: anonymous inbox asks to claim first; after claim, message
   round-trip owner↔person.
8. Pause test on a throwaway code, then unpause.
