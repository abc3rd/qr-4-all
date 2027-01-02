# MyQR guided Yes/No/Unsure paths + step forms

Brad, 2027-01-01 21:56 EST: on the initial thanks-for-scanning step and
other sequence steps, Yes/No workflow possibilities with radio select
circles (Yes / No / Unsure) so sequences can have driven/guided paths.
Plus: registration / personal / company info form access from the form
builder attached to a sequence step.

## Owner (dashboard → Sequence 1-10, every step card)
- **Guided question** (optional): plain question shown under the step.
  Use a Message step (Destination steps redirect before a question can
  show). Works on step 1 (thanks-for-scanning) and any other step.
- **Yes → / No → / Unsure →** route each: Next step (default), Go to
  step 1–10, End here, or Open a link.
- **Attach a form**: No form / Registration / Personal info / Company
  info (form-builder templates). Scanner fills it inline on that step.
- Save steps. Standard for all accounts and named sequences; duplicate
  keeps routes + form. Sequence One and frequency unchanged; brad1
  untouched until its owner sets a question/form.
- **Guided answers** card: counts per step/answer/route.
  **Form submissions** card: latest 100, newest first.

## Scanner (result-first)
Step content shows first, no setup. Below it: the question with big
Yes / No / Unsure radio circles (56px thumb rows) and Continue; and/or
the inline form with a plain consent checkbox ("owner may contact me;
info goes to that owner only; never enter passwords, payment details,
or ID numbers"). Answering routes immediately to the chosen step/end/
link and saves their place; the path is recorded for analytics
(`qr_guided_answers` + `qr_scans` kind `guided`/`form`).

## Data / safety
- Migration `20270101221000_qr_guided_paths_forms.sql` after named
  sequences `20270101213000`. Columns on `qr_sequence_slots`:
  `guided_question`, `guided_routes` jsonb, `form_template`.
- Tables `qr_guided_answers`, `qr_form_submissions` (RLS on; access
  only through security-definer RPCs). Form fields whitelisted per
  template server-side, length-capped, email validated, consent
  required and wording stored. No secrets collected.
- scan.js + dashboard tolerate the migration being absent (omega-qr
  service access still blocked): plain steps render exactly as before.

## Gate
PR only — merge/deploy + migration after Brad's exact approval.
Device proof owed after deploy: guided jump, end, link, form submit,
owner cards, 390px.
