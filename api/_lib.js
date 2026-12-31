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
<title>${esc(title)}</title>
<style>
*{box-sizing:border-box}body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#0d0d10;color:#f2f2f2;font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;padding:24px}
.card{width:100%;max-width:440px;background:#18181d;border:1px solid #2c2c34;border-radius:18px;padding:28px}
.tag{color:#ea00ea;font-size:13px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;margin:0 0 10px}
h1{font-size:26px;line-height:1.2;margin:0 0 12px}p{margin:0 0 16px;color:#c3c3c3;white-space:pre-wrap;word-wrap:break-word}
label{display:block;font-size:14px;color:#c3c3c3;margin:14px 0 6px}
input{width:100%;padding:14px;border-radius:12px;border:1px solid #3a3a44;background:#0d0d10;color:#fff;font-size:17px}
.btn{display:block;width:100%;margin-top:20px;padding:15px;border:0;border-radius:12px;background:#ea00ea;color:#fff;font-size:17px;font-weight:700;text-align:center;text-decoration:none;cursor:pointer}
.small{font-size:13px;color:#8a8a94;margin:18px 0 0}
</style></head><body><main class="card">${inner}</main></body></html>`;
}

module.exports = { rpc, esc, page };
