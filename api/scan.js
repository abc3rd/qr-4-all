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

function consentWording(code) {
  return `By pressing Open, I opt in to future messages from ${code} through this QR profile / Home Screen app. If I choose email, I also opt in to email at the address I enter. If I choose text message, I also opt in to text messages at the number I enter. Msg & data rates may apply for texts. Reply STOP to end texts. Only the contact method I choose is used for that channel.`;
}
function validContact(type, value) {
  const v = String(value || '').trim();
  if (type === 'email') return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v) ? v.toLowerCase() : null;
  if (type === 'phone') {
    const d = v.replace(/\D/g, '');
    return d.length >= 10 && d.length <= 15 ? (v.startsWith('+') ? '+' + d : d) : null;
  }
  return null;
}
function accountForm(slug, ob, error, mode) {
  const signin = mode === 'signin';
  return page('Your free code', `<p class="tag">Setup · step 5 of 5</p><h1>${signin ? 'Sign in to claim your code' : 'Set your password'}</h1>
<p>${signin ? 'That email already has an account. Sign in and this scan links to it — your code is already waiting.' : 'Your name and contact are filled in from joining. Set a password and claim founder access — free, all functions, 3 codes, first 100 seats only. No card.'}</p>
${error ? `<p><b>${esc(error)}</b></p>` : ''}
<form method="post" action="/s/${esc(slug)}">
<input type="hidden" name="onboarding_account" value="1">
<input type="hidden" name="account_mode" value="${signin ? 'signin' : 'signup'}">
<label for="an">Your name</label><input id="an" name="account_name" maxlength="40" autocomplete="name" value="${esc(ob.name || '')}">
<label for="ae">Email</label><input id="ae" name="account_email" type="email" maxlength="120" required autocomplete="email" placeholder="you@example.com" value="${esc(ob.contact_email || '')}">
${ob.contact_phone && !ob.contact_email ? '<p class="small">You joined by text. Your dashboard account signs in with email, so add one here.</p>' : ''}
<label for="ap">Password</label><input id="ap" name="account_password" type="password" required minlength="8" autocomplete="${signin ? 'current-password' : 'new-password'}" placeholder="At least 8 characters">
<button class="btn" type="submit">${signin ? 'Sign in — show my code' : 'Claim my founder seat'}</button></form>
<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="onboarding_key" value="account"><input type="hidden" name="onboarding_answer" value="no"><button class="btn" type="submit" style="background:var(--panel2);border-color:var(--line2);color:var(--ink)">Not now — take me to the destination</button></form>`);
}
function ownCodePage(slug, claim) {
  const url = claim.own_code_url;
  const pending = claim.assignment_status === 'pending';
  return page('Your code', `<p class="tag">Account setup complete</p><h1>This one is yours</h1>
<p id="assignmsg">${pending ? 'The owner was notified the moment you signed up and is setting your Purpose / Circle / Sequence. This page checks every few seconds — or continue now, nothing is blocked.' : 'Your Purpose / Sequence is set. Continue to the reason you scanned.'}</p>
<script>async function pollAssign(){try{var r=await fetch('/r/${esc(slug)}?assignment=1');var a=await r.json();if(a.status==='assigned'||a.status==='complete'){document.getElementById('assignmsg').innerHTML='<b>Account setup complete.</b> '+(a.purpose?('Purpose: '+a.purpose+'. '):'')+'Taking you to the reason you scanned…';setTimeout(function(){location.href=a.reason_url||'/r/${esc(slug)}'},1200);return}}catch(e){}setTimeout(pollAssign,4000)}pollAssign();</script>
<p>Print or save it once — it never changes. Change where it goes in your dashboard any time. Founder access: free, all functions, 3 codes.</p>
<div class="qrwrap"><canvas id="qr" width="220" height="220"></canvas></div>
<p style="text-align:center"><b>${esc(url)}</b></p>
<a class="btn" href="/dashboard">Open my dashboard</a>
<a class="btn" href="/r/${esc(slug)}" style="background:var(--panel2);border-color:var(--line2);color:var(--ink)">Continue to the code you scanned</a>
<script src="https://cdn.jsdelivr.net/npm/qrcode-generator@1.4.4/qrcode.js"></script>
<script>var q=qrcode(0,'M');q.addData(${JSON.stringify(url)});q.make();var n=q.getModuleCount(),cv=document.getElementById('qr'),sc=Math.floor(220/(n+8)),pad=4,x=cv.getContext('2d');cv.width=cv.height=(n+pad*2)*sc;x.fillStyle='#ffffff';x.fillRect(0,0,cv.width,cv.height);x.fillStyle='#000000';for(var r=0;r<n;r++)for(var c=0;c<n;c++)if(q.isDark(r,c))x.fillRect((c+pad)*sc,(r+pad)*sc,sc,sc);</script>`);
}

// Guided Yes/No/Unsure + attached form (Brad 2027-01-01 21:56 EST).
// Result-first: the step itself renders first; the question with radio
// circles and/or the inline form sit below it. Tolerant pre-migration.
async function guidedBlock(slug, position) {
  let g = null;
  try { g = await rpc('qr_guided_for_step', { p_slug: slug, p_position: position }); }
  catch (e) { if (!/qr_guided_for_step|PGRST202|Could not find the function/i.test(String(e && e.message || e))) console.error('guided lookup', e); return ''; }
  if (!g || (!g.question && !g.form_template)) return '';
  let h = '';
  if (g.question) {
    const radio = (v, label) => `<label style="display:flex;align-items:center;gap:12px;min-height:56px;padding:10px 14px;margin:8px 0;border:1px solid var(--line2,#444);border-radius:12px;cursor:pointer;font-size:17px"><input type="radio" name="guided_answer" value="${v}" required style="width:26px;height:26px;accent-color:#e600e6;flex:none"> ${label}</label>`;
    h += `<form method="post" action="/s/${esc(slug)}" style="margin-top:18px">
<input type="hidden" name="guided_position" value="${position}">
<p><b>${esc(g.question)}</b></p>
${radio('yes', 'Yes')}${radio('no', 'No')}${radio('unsure', 'Unsure')}
<button class="btn" type="submit" style="min-height:56px">Continue</button></form>`;
  }
  if (g.form_template && Array.isArray(g.fields)) {
    const fields = g.fields.map((f) => {
      const req = f.required ? ' required' : '';
      const style = 'min-height:48px;font-size:16px;width:100%';
      const input = f.type === 'textarea'
        ? `<textarea name="form_${esc(f.key)}" maxlength="1000" style="${style}"${req}></textarea>`
        : `<input name="form_${esc(f.key)}" type="${esc(f.type)}" maxlength="200" style="${style}"${req}>`;
      return `<label>${esc(f.label)}${f.required ? ' *' : ''}</label>${input}`;
    }).join('');
    h += `<form method="post" action="/s/${esc(slug)}" style="margin-top:18px">
<input type="hidden" name="form_position" value="${position}">
<p><b>${esc(g.form_template === 'company' ? 'Company info' : g.form_template === 'personal' ? 'Your info' : 'Registration')}</b></p>
${fields}
<label style="display:flex;gap:10px;align-items:flex-start;margin:12px 0;font-size:14px"><input type="checkbox" name="form_consent" value="1" required style="width:24px;height:24px;accent-color:#e600e6;flex:none"> I agree the owner of this code may contact me about this submission. My info goes to that owner only. Never enter passwords, payment details, or ID numbers here.</label>
<button class="btn" type="submit" style="min-height:56px">Send</button></form>`;
  }
  return h;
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
      return send(res, 200, page('MyQR', '<p class="tag">MyQR</p><h1>Scan to continue</h1><p>Open this link on your phone.</p>'));
    }

    let device = cookie(req, 'qd');
    if (!device || !UUID.test(device)) device = crypto.randomUUID();
    res.setHeader('Set-Cookie', `qd=${device}; Path=/; Max-Age=63072000; HttpOnly; Secure; SameSite=Lax`);

    if (req.query.assignment) {
      let a = { status: 'anonymous' };
      try { a = await rpc('qr_assignment_status', { p_slug: slug, p_device: device }); } catch (e) { console.error(e); }
      res.statusCode = 200; res.setHeader('Content-Type', 'application/json');
      return res.end(JSON.stringify(a));
    }
    if (req.query.step_event) {
      let a = { ok: false };
      try { a = await rpc('qr_step_event', { p_slug: slug, p_device: device,
        p_event: String(req.query.step_event), p_position: Number(req.query.position || 0),
        p_kind: String(req.query.kind || 'sequence'), p_title: String(req.query.title || '') }); } catch (e) { console.error(e); }
      res.statusCode = 200; res.setHeader('Content-Type', 'application/json');
      return res.end(JSON.stringify(a));
    }

    if (req.query.j) {
      try { await rpc('qr_use_jump', { p_token: String(req.query.j), p_device: device }); } catch (e) { console.error(e); }
    }

    const post = req.method === 'POST';
    const b = post && req.body && typeof req.body === 'object' ? req.body : {};

    if (post && b.onboarding_account) {
      const ob = { name: String(b.account_name || ''), contact_email: String(b.account_email || '') };
      try {
        const auth = await rpc('qr_auth', {
          p_email: ob.contact_email, p_password: String(b.account_password || ''),
          p_name: ob.name || null, p_signup: b.account_mode !== 'signin',
        });
        if (auth.waitlisted) return send(res, 200, page('Founder seats full', `<p class="tag">Waitlist</p><h1>All 100 founder seats are claimed</h1><p>${esc(auth.message)}</p><p><b>0/100 left</b></p><a class="btn" href="/r/${esc(slug)}">Continue to the code you scanned</a>`));
        const claim = await rpc('qr_onboarding_claim', { p_slug: slug, p_device: device, p_token: auth.token });
        return send(res, 200, ownCodePage(slug, claim));
      } catch (e) {
        const msg = String(e && e.message || e).replace(/^qr_auth \d+: /, '');
        let friendly = msg;
        try { friendly = JSON.parse(msg).message || msg; } catch (_) {}
        const mode = /already has an account/i.test(friendly) ? 'signin' : b.account_mode;
        return send(res, 200, accountForm(slug, ob, friendly, mode));
      }
    }

    if (req.query.inbox) {
      let box = null;
      try { box = await rpc('qr_person_inbox', { p_slug: slug, p_device: device, p_body: post && b.message ? String(b.message).slice(0, 1000) : null }); } catch (e) { console.error(e); }
      if (!box || box.status === 'need_name') {
        return send(res, 200, page('Messages', `<p class="tag">Omega QR</p><h1>Join first</h1><p>Send needs a name/contact so the owner knows who is writing. Using the code itself needs no setup — claim the bonus QR first, then your messages live here.</p><a class="btn" href="/r/${esc(slug)}">Open the code</a>`));
      }
      const msgs = (box.messages || []).map((m) => `<div class="msg${m.direction === 'owner_to_person' ? ' owner' : ''}"><b>${m.direction === 'owner_to_person' ? esc(box.code) : 'You'}:</b> ${esc(m.body)}<p class="small">${esc(String(m.at || '').slice(0, 16).replace('T', ' '))}</p></div>`).join('');
      return send(res, 200, page('Messages', `<p class="tag">${esc(box.code)} · Messages</p><h1>Send</h1>${msgs || '<p>No messages yet. Send one below.</p>'}
<form method="post" action="/r/${esc(slug)}?inbox=1"><label for="m">Message</label><input id="m" name="message" maxlength="1000" required><button class="btn" type="submit">Send</button></form>
<p class="small">Add this page to your Home Screen to keep it like an app. Push notifications are in progress — open here to check messages.</p>`));
    }

    if (post && b.form_position) {
      const data = {};
      for (const k of Object.keys(b)) if (k.startsWith('form_') && k !== 'form_position' && k !== 'form_consent') data[k.slice(5)] = String(b[k] || '');
      try {
        await rpc('qr_form_submit', { p_slug: slug, p_device: device,
          p_position: Number(b.form_position || 0), p_data: data,
          p_consent: b.form_consent === '1' });
        return send(res, 200, page('Sent', `<p class="tag">${esc(slug)}</p><h1>Thank you — sent</h1><p>The owner of this code received your info. Scan the code again for what's next.</p><a class="btn" href="/r/${esc(slug)}">Continue</a>`));
      } catch (e) {
        const msg = String(e && e.message || e).replace(/^qr_form_submit \d+: /, '');
        let friendly = msg; try { friendly = JSON.parse(msg).message || msg; } catch (_) {}
        return send(res, 200, page('Check the form', `<p class="tag">${esc(slug)}</p><h1>Not sent yet</h1><p><b>${esc(friendly)}</b></p><a class="btn" href="/r/${esc(slug)}">Back to the code</a>`));
      }
    }
    let guidedOut = null;
    if (post && b.guided_answer) {
      try {
        guidedOut = await rpc('qr_guided_answer', { p_slug: slug, p_device: device,
          p_position: Number(b.guided_position || 0), p_answer: String(b.guided_answer) });
      } catch (e) { console.error('guided answer', e); }
    }

    const contactType = b.contact_type === 'phone' ? 'phone' : 'email';
    const contact = validContact(contactType, b.contact);
    let out;
    // Named-sequence frequency gate (Brad 2027-01-01): daily/weekly hold
    // the current step, date_range rests outside its dates, rotate takes
    // the next step for everybody. Plain scans only — Purpose choice,
    // claim, and setup always go straight to qr_scan_v3 result-first.
    // Tolerant before the migration is applied.
    if (!post || (!b.scan_path && !b.claim && !b.setup && !b.name && !b.guided_answer && !b.form_position)) {
      try {
        const gate = await rpc('qr_sequence_frequency_gate', { p_slug: slug, p_device: device });
        if (gate && gate.hold) out = gate;
      } catch (e) {
        if (!/qr_sequence_frequency_gate|PGRST202|Could not find the function/i.test(String(e && e.message || e))) console.error('frequency gate', e);
      }
    }
    try {
      if (guidedOut) out = guidedOut;
      if (!out) out = await rpc('qr_scan_v3', {
        p_slug: slug, p_device: device,
        p_name: b.name ? String(b.name) : null,
        p_tag: b.tag ? String(b.tag) : null,
        p_meta: meta(req),
        p_contact_type: post && b.name ? contactType : null,
        p_contact: post && b.name ? contact : null,
        p_consent_wording: post && b.name ? consentWording(slug) : null,
        p_consent_source: post && b.name ? 'qr_first_scan_open' : null,
        p_onboarding_key: post && b.onboarding_key ? String(b.onboarding_key) : null,
        p_onboarding_answer: post && b.onboarding_key ? b.onboarding_answer === 'yes' : null,
        p_scan_path: post && b.scan_path ? String(b.scan_path) : null,
        p_setup: !!(post && b.setup),
        p_claim: !!(post && b.claim),
      });
    } catch (e) {
      // Migration not applied yet: preserve the existing destination flow.
      // Contact/consent recording starts when the opt-in migration is applied.
      if (!/qr_scan_v3|qr_scan_v2|PGRST202|Could not find the function/i.test(String(e && e.message || e))) throw e;
      console.error('qr_scan_v3 unavailable, falling back to qr_scan', e);
      if (post && b.name && !contact) out = { status: 'need_name', code: slug, error: contactType === 'email' ? 'Enter a valid email address.' : 'Enter a full mobile number.' };
      else out = await rpc('qr_scan', {
        p_slug: slug, p_device: device,
        p_name: b.name ? String(b.name) : null,
        p_tag: b.tag ? String(b.tag) : null,
        p_meta: meta(req),
      });
    }

    if (out.status === 'not_found') return send(res, 404, page('Not found', '<p class="tag">MyQR</p><h1>This code isn\'t set up</h1><p>The link you scanned doesn\'t match an active code.</p>'));
    if (out.status === 'paused') return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>Paused for now</h1><p>This code is taking a break. Try again later.</p>`));
    if (out.status === 'empty') return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>Nothing here yet</h1><p>This code doesn't have any steps yet.</p>`));
    if (out.status === 'need_name') {
      const wording = consentWording(out.code);
      return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>What should I call you?</h1>
<p>Bonus: claim your own QR. No setup was required to use the code you scanned — this is only if you want your own code and messages. Use the same exact name every time.</p>
${out.error ? `<p><b>${esc(out.error)}</b></p>` : ''}
<form method="post" action="/s/${esc(slug)}">
<label for="n">Your name</label><input id="n" name="name" maxlength="40" required autocomplete="given-name" autofocus>
<label>Contact me by</label>
<label class="radio"><input type="radio" name="contact_type" value="email" checked onchange="setContact()"> Email</label>
<label class="radio"><input type="radio" name="contact_type" value="phone" onchange="setContact()"> Text message</label>
<label for="c" id="cl">Email address</label><input id="c" name="contact" type="email" maxlength="120" required autocomplete="email" placeholder="you@example.com">
<p class="small" style="color:var(--mut);font-size:13.5px">${esc(wording)}</p>
<input type="hidden" name="claim" value="1"><button class="btn" type="submit">Claim my bonus QR — confirm &amp; opt in</button></form>
<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="scan_path" value="continue"><button class="btn no" type="submit">No thanks — just use this code</button></form>
<p class="small">Send messages need a name/contact so the owner knows who is writing. Everything else works without it.</p>
<script>function setContact(){var p=document.querySelector('input[name=contact_type]:checked').value==='phone';var c=document.getElementById('c');document.getElementById('cl').textContent=p?'Mobile number for texts':'Email address';c.type=p?'tel':'email';c.autocomplete=p?'tel':'email';c.placeholder=p?'+1 239 555 1234':'you@example.com'}</script>`));
    }

    if (out.status === 'choose_path') {
      const btn = (value, label, cls) => `<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="scan_path" value="${esc(value)}"><button class="btn ${cls || ''}" type="submit">${esc(label)}</button></form>`;
      const person = out.person_destination ? btn('person', (out.person_destination.title || 'For you')) : '';
      const paths = (out.paths || []).map((x) => btn(x.id, x.label)).join('');
      const setup = (out.bonus_pending || out.onboarding_pending)
        ? `<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="claim" value="1"><button class="btn no" type="submit">Bonus: claim your own QR</button></form>` : '';
      return send(res, 200, page(out.code, `<p class="tag">${esc(out.name || '')} · ${esc(out.code)}</p><h1>Purpose</h1>
${out.name ? `<p><b>Welcome back, ${esc(out.name)}.</b> Your place is saved. <a href="/dashboard">Open my dashboard</a> · <a href="/dashboard?signin=1">Sign in</a></p>` : ''}<p>Press a button and go straight to that result. No setup, name, or contact required.</p>
<div class="scanpaths">${person}${paths}${btn('continue', 'Continue as usual', 'no')}${setup}</div>
<p class="small">Your choice is saved anonymously to this phone's place on this code. The owner sees scan count + Purpose; your name only after you claim. <a href="/r/${esc(slug)}?inbox=1">Messages / Send</a></p>`));
    }

    if (out.status === 'onboarding') {
      const ob = out.onboarding || {};
      if (ob.key === 'account') {
        return send(res, 200, accountForm(slug, { name: out.name, contact_email: ob.contact_email, contact_phone: ob.contact_phone }, null, 'signup'));
      }
      const yn = (answer, label, cls) => `<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="onboarding_key" value="${esc(ob.key)}"><input type="hidden" name="onboarding_answer" value="${answer}"><button class="btn ${cls}" type="submit">${esc(label)}</button></form>`;
      return send(res, 200, page(ob.title || out.code, `<p class="tag">${esc(out.name || '')} · Setup step ${esc(ob.step)} of ${esc(ob.total)} · ${esc(out.code)}</p><h1>${esc(ob.title)}</h1>
<p>${esc(ob.body)}</p><p><b>${esc(ob.question)}</b></p>
<div class="yesno">${yn('yes', ob.yes_label || 'Yes', '')}${yn('no', ob.no_label || 'No', 'no')}</div>
<p class="small">Your answers are saved to your place on this code. Leave and scan again — you pick up right here, and the destination waits after setup.</p>`));
    }

    if (out.status === 'guided_link' && /^https?:\/\//i.test(String(out.url || ''))) {
      res.statusCode = 303; res.setHeader('Location', out.url); return res.end();
    }
    if (out.status === 'guided_end') {
      return send(res, 200, page(out.code, `<p class="tag">${esc(out.code)}</p><h1>Thank you</h1><p>That's the end of this path. Scan the code again any time — your place is saved.</p><a class="btn" href="/dashboard">Open my dashboard</a>`));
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
<p>Your email app should open with the message ready to send to ${esc(addr)}. Nothing is sent until you tap Send in your app.</p>
<a class="btn" id="go" href="${esc(uri)}">Open my email app</a>
<script>setTimeout(function(){location.href=document.getElementById('go').href},400)</script>`));
    }

    if (s.kind === 'sms' || s.kind === 'call') {
      const phone = String(s.phone || '').replace(/[^+0-9]/g, '');
      const uri = s.kind === 'sms' ? `sms:${phone}?&body=${encodeURIComponent(s.body || '')}` : `tel:${phone}`;
      const label = s.kind === 'sms' ? 'Open my text app' : `Call ${esc(s.phone)}`;
      return send(res, 200, page(out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>${esc(s.title || (s.kind === 'sms' ? 'Send a text' : 'Make a call'))}</h1>
<p>${s.kind === 'sms' ? 'Your text app should open with the message ready — nothing sends until you tap Send.' : 'Tap the button to call.'}</p>
<a class="btn" id="go" href="${esc(uri)}">${label}</a>
<script>setTimeout(function(){location.href=document.getElementById('go').href},400)</script>`));
    }

    const button = okUrl(s.url) ? `<a class="btn" href="${esc(s.url)}" onclick="fetch('/r/${esc(slug)}?step_event=confirmed&position=${out.position}&kind=${esc(s.kind || 'sequence')}')">Continue — I accessed it</a>` : '';
    const confirmBtn = `<button class="btn" onclick="fetch('/r/${esc(slug)}?step_event=confirmed&position=${out.position}&kind=${esc(s.kind || 'sequence')}').then(function(){this.textContent='Confirmed ✓ next step ready'}.bind(this))">Confirm — I accessed it</button>
<script>fetch('/r/${esc(slug)}?step_event=viewed&position=${out.position}&kind=${esc(s.kind || 'sequence')}')</script>`;
    const setupBtn = (out.bonus_pending || out.onboarding_pending) ? `<form method="post" action="/s/${esc(slug)}"><input type="hidden" name="claim" value="1"><button class="btn no" type="submit">Bonus: claim your own QR</button></form>` : '';
    return send(res, 200, page(s.title || out.code, `<p class="tag">${hello}${esc(progress)}</p><h1>${esc(s.title || out.code)}</h1>${s.body ? `<p>${esc(s.body)}</p>` : ''}${button}${confirmBtn}${await guidedBlock(slug, out.position)}${setupBtn}
<p class="small">${out.name ? `Welcome back, ${esc(out.name)} — step ${out.position} of ${out.total}, place preserved. <a href="/dashboard">My dashboard</a> · <a href="/dashboard?signin=1">Sign in</a><br>` : ''}Scan the code again for what's next — this phone keeps your place, no setup required. <a href="/r/${esc(slug)}?inbox=1">Messages / Send</a></p>`));
  } catch (e) {
    console.error(e);
    return send(res, 500, page('Try again', '<p class="tag">MyQR</p><h1>That didn\'t load</h1><p>Please scan the code again in a moment.</p>'));
  }
};
