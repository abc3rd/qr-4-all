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
<meta name="robots" content="noindex,nofollow">
<title>${esc(title)} · MyQR by Omega UI</title>
<meta name="description" content="A MyQR dynamic QR code by Omega UI. Scan to continue — no app needed.">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="icon" href="/favicon.ico" sizes="16x16 32x32 48x48">
<link rel="apple-touch-icon" href="/apple-touch-icon.png" sizes="180x180">
<meta name="theme-color" content="#07080a">
<meta property="og:type" content="website">
<meta property="og:site_name" content="MyQR by Omega UI">
<meta property="og:title" content="MyQR Dynamic QR by Omega UI">
<meta property="og:description" content="Scan to continue — no app needed. Founder access free, 3 codes, first 100 seats at myqr.omegaui.com/dashboard.">
<meta property="og:image" content="https://myqr.omegaui.com/og-image.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="MyQR Dynamic QR by Omega UI">
<meta name="twitter:description" content="Scan to continue — no app needed.">
<meta name="twitter:image" content="https://myqr.omegaui.com/og-image.png">
<link rel="stylesheet" href="/tyrq.css">
</head><body class="scan">
<header class="topbar"><a class="brand" href="/dashboard"><i class="mark" aria-hidden="true"></i><span style="color:var(--ink)">MyQR <span>Dynamic QR</span><small>powered by TyRQ · Omega UI</small></span></a>
<nav class="sysnav" aria-label="MyQR"><a href="/dashboard">Dashboard</a><a href="/tools">Tools</a><a href="/help">Help</a><a href="/privacy">Privacy</a></nav></header>
<main><div class="card">${inner}</div></main>
<footer class="sysfoot"><div class="in"><div class="legal" style="margin-top:0"><span>MyQR Dynamic QR · powered by the TyRQ tool by Omega UI</span><a href="/dashboard">Need a QR?</a><a href="/tools">Tools</a><a href="/help">Help</a><a href="/privacy">Privacy</a><a href="https://omegaui.com">omegaui.com</a></div></div></footer>
</body></html>`;
}

module.exports = { rpc, esc, page };
