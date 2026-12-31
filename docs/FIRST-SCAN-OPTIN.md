# TyRQ first-scan opt-in / Send inbox

Already working, verified (after migration + deploy):
- First scan of an ask-name code: universal name screen, same exact name
  every time, contact choice email OR text message, opt-in wording shown
  before Open, pressing Open confirms/opt-in and continues to destination.
- Consent record per person: chosen contact, consent_channel
  (qr_profile_email or qr_profile_sms), consent_at, consent_source
  (qr_first_scan_open), exact consent_wording shown.
- SMS consent only when phone entered under text wording. Email consent
  only when email chosen. Channels are not bundled.
- Owner dashboard People: contact, opt-in record, Email them (mailto),
  Text them (sms link), Send to QR inbox, per-person destination.
- Scanner inbox: /r/<slug>?inbox=1 (recognized device), read + reply Send.
  Add to Home Screen to keep it like an app.

Currently in progress of completing or building:
- Push notifications / true installable PWA service worker. Not live;
  inbox must be opened from QR/Home Screen link to check messages.
- Confirmation message sending (email/SMS provider send) — contact and
  consent are recorded; no message is auto-sent by this slice.

Ideas for the future:
- Web Push subscription per person, owner alert on first scan/reply,
  STOP/HELP handling wired to the assigned-number A2P flow.
