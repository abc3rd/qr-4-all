// Env-driven so the database can switch without a code change.
// SUPABASE_URL / SUPABASE_PUBLISHABLE_KEY are set in Vercel; the
// publishable key is public by design (RPC-only access).
const SB = process.env.SUPABASE_URL || '';
const KEY = process.env.SUPABASE_PUBLISHABLE_KEY || '';

async function rpc(fn, args) {
  const r = await fetch(`${SB}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  });
  const t = await r.text();
  if (!r.ok) throw new Error(`${fn} ${r.status}: ${t}`);
  return t ? JSON.parse(t) : null;
}

function esc(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

function page(title, inner) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex">
<title>${esc(title)} · TyRQ by Omega UI</title>
<link rel="stylesheet" href="/tyrq.css">
</head><body class="scan">
<header class="topbar"><a class="brand" href="/dashboard"><i class="mark" aria-hidden="true"></i><span style="color:var(--ink)">TyRQ <span>Dynamic QR</span><small>by Omega UI</small></span></a>
<nav class="sysnav" aria-label="TyRQ"><a href="/dashboard">Dashboard</a><a href="/tools">Tools</a><a href="/help">Help</a><a href="/privacy">Privacy</a></nav></header>
<main><div class="card">${inner}</div></main>
<footer class="sysfoot"><div class="in"><div class="legal" style="margin-top:0"><span>TyRQ Dynamic QR by Omega UI</span><a href="/dashboard">Need a QR?</a><a href="/tools">Tools</a><a href="/help">Help</a><a href="/privacy">Privacy</a><a href="https://omegaui.com">omegaui.com</a></div></div></footer>
</body></html>`;
}

module.exports = { rpc, esc, page };
