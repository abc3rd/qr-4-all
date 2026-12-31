> Superseded 2026-12-31 by founder seats — see docs/FOUNDER-SEATS.md.

# TyRQ forever-free offer (Slice 1)

Brad grill decision 2026-12-30 night. Ad button says only "Need a QR?";
offer details live here, on the landing/dashboard, and in the app.

- **Forever free:** one code, assigned name (slug), live scan count only,
  each function one time, then paid to keep using it.
  Functions: each step kind (link/message/email/text/call/file),
  sequential steps, per-person destination, Send message.
  Pause, code name, ask-name, clearing a person destination: never gated.
- **Paid:** $9.99/mo, 10 codes, custom names, full analytics, all access.
  Extra codes $2.50/mo each. Billing checkout is NOT in this slice —
  `qr_sandboxes.plan/paid_until/extra_codes` are set by billing later;
  dashboard button says "Paid plans coming soon", nothing faked.
- Signup auto-creates template sandbox + first QR (assigned slug,
  thanks message). Existing empty account sandboxes backfilled.
  Existing >1-code free sandboxes grandfathered, cannot create more.
- Owner alert on first new person: in-app dashboard alert
  (`qr_owner_alerts`). Email/SMS/push alert delivery not yet.
- Enforcement is server-side in RPCs (`qr_dash_save`,
  `qr_dash_person_destination`, `qr_dash_send_message`, `qr_dash_get`),
  not UI only. Migration:
  `supabase/migrations/20261230233000_qr_forever_free_offer.sql`
  (apply after first-scan opt-in migration; not applied by this PR).
