import assert from 'node:assert';
import { readFileSync } from 'node:fs';
const dash = readFileSync(new URL('../public/dashboard.html', import.meta.url), 'utf8');
const mig = readFileSync(new URL('../supabase/migrations/20270101223000_qr_drafts_history.sql', import.meta.url), 'utf8');
// Local draft immediate + lifecycle (back out / app close / phone call)
for (const needle of ["myqr-draft-v1", "visibilitychange", "pagehide", "beforeunload",
  "Draft saved ", "safe to back out, close the app, or take a call",
  "Resume draft", "Discard draft", "Draft restored"])
  assert(dash.includes(needle), needle);
// Account draft + tolerant pre-migration
for (const needle of ["qr_dash_draft_save", "qr_dash_draft_get", "qr_dash_draft_delete", "qr_dash_history"])
  assert(dash.includes(needle) && mig.includes(needle), needle);
// History side menu: sequences + QRs used, reuse/edit/duplicate
for (const needle of ["histdrawer", "☰ History", "Sequences created", "Reuse on this code",
  "running this sequence", "data-hist=\"dup\"", "data-hist=\"edit\""])
  assert(dash.includes(needle), needle);
// Migration safety: sandbox/user scoped, no credentials stored
assert(mig.includes("unique (user_id, draft_key)"));
assert(mig.includes("p - 'password' - 'token' - 'qrtok'"));
assert(mig.includes("c.sandbox_id = u.sandbox_id"));
console.log('drafts-history asserts PASS');
