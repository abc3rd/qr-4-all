# MyQR drafts + history (Brad, 2027-01-01 22:12 EST)

- **Autosave draft:** every keystroke/step change in Destination & steps
  or Sequence 1-10 saves locally on the device immediately, then to the
  account (debounced) when signed in. Backing out, closing the app, a
  phone call (`visibilitychange`/`pagehide`/`beforeunload`) all capture.
  Plain bar: "Draft saved 10:42 PM — safe to back out…".
- **Restore:** dashboard shows "Draft in progress" with Resume / Discard.
  Newest of device vs account draft wins. Successful Create/Save clears it.
- **History side menu (☰ History):** draft, sequences created (name,
  frequency, steps, updated), QR codes using each sequence (slug, QR ID,
  "running this sequence"), and your QR codes. Actions: **Reuse on this
  code** (no edit), **Edit**, **Duplicate**, Open.
- Standard for all accounts/sandboxes; drafts are user-scoped, credentials
  are stripped server-side, payload capped.
- Pre-migration tolerant: local draft + derived history work before
  `20270101223000_qr_drafts_history.sql` runs in omega-qr Supabase;
  account draft/history sync after it.
