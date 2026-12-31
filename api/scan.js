const crypto = require('crypto');
const { rpc, esc, page } = require('./_lib');

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const BOT = /bot|crawl|spider|preview|facebookexternalhit|whatsapp|slack|discord|telegram|embedly|quora|pinterest|headless|lighthouse|monitor|curl|wget/i;

function cookie(req, name) {
  const m = String(req.headers.cookie || '').match(new RegExp('(?:^|;\\s*)' + name + '=([^;]+)'));
  return m ? m[1] : null;
}

function head(req, name) {
  const v = req.headers[name];
  if (!v) return null;
  try { return decodeURIComponent(String(v)); } catch (e) { return String(v); }
}

function meta(req) {
  const ua = String(req.headers['user-agent'] || '');
  let device = 'Other';
  if (/iPhone/i.test(ua)) device = 'iPhone';
  else if (/iPad/i.test(ua)) device = 'iPad';
  else if (/Android/i.test(ua)) device = /Mobile/i.test(ua) ? 'Android phone' : 'Android tablet';
  else if (/Macintosh|Windows|Linux|CrOS/i.test(ua)) device = 'Computer';
  let browser = 'Other';
  if (/Edg\//.test(ua)) browser = 'Edge';
  else if (/CriOS|Chrome\//.test(ua)) browser = 'Chrome';
  else if (/FxiOS|Firefox\//.test(ua)) browser = 'Firefox';
  else if (/Safari\//.test(ua)) browser = 'Safari';
  return {
    device, browser,
    country: head(req, 'x-vercel-ip-country'),
    region: head(req, 'x-vercel-ip-country-region'),
    city: head(req, 'x-vercel-ip-city'),
  };
}

function send(res, status, html) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.end(html);
}

module.exports = async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  try {
    const slug = String(req.query.slug || '').toLowerCase().replace(/[^a-z0-9-]/g, '');
    const ua = String(req.headers['user-agent'] || '');
    if (req.method === 'HEAD' || !ua || BOT.test(ua)) {
      return send(res, 200, page('Omega QR', '<p class="tag">Omega QR</p><h1>Scan to continue</h1><p>Open this link on your phone.</p>'));
    }

    let device = cookie(req, 'qd');
    if (!device || !UUID.test(device)) device = crypto.randomUUID();
    res.setHeader('Set-Cookie', `qd=${device}; Path=/; Max-Age=63072000; HttpOnly; Secure; SameSite=Lax`);

    if (req.query.j) {
      try { await rpc('qr_use_jump', { p_token: String(req.query.j), p_device: device }); } catch (e) { console.error(e); }
    }

    const post = req.method === 'POST';
    const b = post && req.body && typeof req.body === 'object' ? req.body : {};
    const out = await rpc('qr_scan', {
      p_slug: slug, p_device: device,
      p_name: b.name ? String(b.name) : null,
      p_tag: b.tag ? String(b.tag) : null,
      p_meta: meta(req),
    });

    if (out.status === 'not_found') return send(res, 404, page('Not found', '<p class="tag">Omega QR</p><h1>This code isn\'t set up</h1><p>The link you scanned doesn\'t match an active code.</p>'));
    if (out.status === 'paused') return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>Paused for now</h1><p>This code is taking a break. Try again later.</p>`));
    if (out.status === 'empty') return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>Nothing here yet</h1><p>This code doesn't have any steps yet.</p>`));
    if (out.status === 'need_name') {
      return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>What should I call you?</h1>
<p>This keeps your place, so every scan picks up where you left off.</p>
<form method="post" action="/s/${esc(slug)}">
<label for="n">Your name</label><input id="n" name="name" maxlength="40" required autocomplete="given-name" autofocus>
<label for="t">Last 4 digits of your phone</label><input id="t" name="tag" inputmode="numeric" pattern="[0-9]{4}" maxlength="4" required>
<button class="btn" type="submit">Start</button></form>
<p class="small">The 4 digits only tell you apart from someone with the same name.</p>`));
    }

    const s = out.step || {};
    const go = (url) => { res.statusCode = post ? 303 : 302; res.setHeader('Location', url); res.end(); };
    const progress = out.total > 1 ? `Step ${out.position} of ${out.total}` : out.code;
    const hello = out.name ? `${esc(out.name)} · ` : '';
    const okUrl = (u) => /^https?:\/\//i.test(String(u || ''));

    if (s.kind === 'link' && okUrl(s.url)) return go(s.url);
    if (s.kind === 'file' && s.file_id) return go(`/f/${s.file_id}`);

    if (s.kind === 'email') {
      const addr = String(s.url || '').trim();
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(addr)) {
        return send(res, 200, page(out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>Email not set up</h1><p>This code's email step needs a valid address.</p>`));
      }
      const qs = [];
      if (s.title) qs.push('subject=' + encodeURIComponent(s.title));
      if (s.body) qs.push('body=' + encodeURIComponent(s.body));
      const uri = 'mailto:' + addr + (qs.length ? '?' + qs.join('&') : '');
      return send(res, 200, page(out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>${esc(s.title || 'Send an email')}</h1>
<p>Your email app should open with the message ready to send to ${esc(addr)}.</p>
<a class="btn" id="go" href="${esc(uri)}">Open my email app</a>
<script>setTimeout(function(){location.href=document.getElementById('go').href},400)</script>`));
    }

    if (s.kind === 'sms' || s.kind === 'call') {
      const phone = String(s.phone || '').replace(/[^+0-9]/g, '');
      const uri = s.kind === 'sms' ? `sms:${phone}?&body=${encodeURIComponent(s.body || '')}` : `tel:${phone}`;
      const label = s.kind === 'sms' ? 'Open my text app' : `Call ${esc(s.phone)}`;
      return send(res, 200, page(out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>${esc(s.title || (s.kind === 'sms' ? 'Send a text' : 'Make a call'))}</h1>
<p>${s.kind === 'sms' ? 'Your text app should open with the message ready to send.' : 'Tap the button to call.'}</p>
<a class="btn" id="go" href="${esc(uri)}">${label}</a>
<script>setTimeout(function(){location.href=document.getElementById('go').href},400)</script>`));
    }

    const button = okUrl(s.url) ? `<a class="btn" href="${esc(s.url)}">Continue</a>` : '';
    return send(res, 200, page(s.title || out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>${esc(s.title || out.code)}</h1>${s.body ? `<p>${esc(s.body)}</p>` : ''}${button}
<p class="small">Scan the code again for what's next.</p>`));
  } catch (e) {
    console.error(e);
    return send(res, 500, page('Try again', '<p class="tag">Omega QR</p><h1>That didn\'t load</h1><p>Please scan the code again in a moment.</p>'));
  }
};
