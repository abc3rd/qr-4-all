// MyQR forgot-password sender. Free route: existing IONOS mailbox SMTP.
// Env (Vercel, server-only, never in chat/repo):
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY,
//   SMTP_HOST (e.g. smtp.ionos.com), SMTP_PORT (465), SMTP_USER,
//   SMTP_PASS, SMTP_FROM (defaults to SMTP_USER)
// Until those are set this answers honestly that reset email is not
// connected — it never claims a link is on its way when nothing sent.
// Answer is generic either way: no account enumeration.
const tls = require('tls');

const NOT_CONNECTED = {
  ok: false,
  message:
    'Reset email is not connected yet — sign in on a device that remembers you, or contact Omega UI support.',
};
const SENT = {
  ok: true,
  message:
    'If that email has an account, a reset link is on its way. It works for 1 hour — check spam if you do not see it.',
};

function smtpSend({ host, port, user, pass, from, to, subject, text }) {
  return new Promise((resolve, reject) => {
    const sock = tls.connect({ host, port, servername: host }, () => {});
    sock.setTimeout(15000, () => sock.destroy(new Error('smtp timeout')));
    let buf = '';
    const steps = [
      null, // greeting
      `EHLO myqr.omegaui.com`,
      'AUTH LOGIN',
      Buffer.from(user).toString('base64'),
      Buffer.from(pass).toString('base64'),
      `MAIL FROM:<${from}>`,
      `RCPT TO:<${to}>`,
      'DATA',
      [
        `From: MyQR by Omega UI <${from}>`,
        `To: <${to}>`,
        `Subject: ${subject}`,
        'Content-Type: text/plain; charset=utf-8',
        '',
        text,
        '.',
      ].join('\r\n'),
      'QUIT',
    ];
    let i = 0;
    sock.on('data', (d) => {
      buf += d.toString();
      if (!/\r\n$/.test(buf) || /^\d{3}-/m.test(buf.split('\r\n').slice(-2)[0] || '')) return;
      const code = parseInt(buf.slice(0, 3), 10);
      buf = '';
      if (code >= 400) return sock.destroy(new Error('smtp ' + code));
      i += 1;
      if (i >= steps.length) { sock.end(); return resolve(true); }
      if (steps[i]) sock.write(steps[i] + '\r\n');
    });
    sock.on('error', reject);
  });
}

module.exports = async (req, res) => {
  res.setHeader('Content-Type', 'application/json');
  if (req.method !== 'POST') { res.statusCode = 405; return res.end(JSON.stringify(NOT_CONNECTED)); }
  let body = req.body;
  if (typeof body === 'string') { try { body = JSON.parse(body); } catch { body = {}; } }
  const email = String((body && body.email) || '').trim().toLowerCase();
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
    res.statusCode = 400;
    return res.end(JSON.stringify({ ok: false, message: 'Enter a valid email address' }));
  }
  const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, SMTP_HOST, SMTP_USER, SMTP_PASS } = process.env;
  if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !SMTP_HOST || !SMTP_USER || !SMTP_PASS) {
    return res.end(JSON.stringify(NOT_CONNECTED));
  }
  try {
    const r = await fetch(SUPABASE_URL + '/rest/v1/rpc/qr_password_reset_issue', {
      method: 'POST',
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        Authorization: 'Bearer ' + SUPABASE_SERVICE_ROLE_KEY,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_email: email }),
    });
    const j = await r.json().catch(() => null);
    if (j && j.sent && j.token) {
      await smtpSend({
        host: SMTP_HOST,
        port: parseInt(process.env.SMTP_PORT || '465', 10),
        user: SMTP_USER,
        pass: SMTP_PASS,
        from: process.env.SMTP_FROM || SMTP_USER,
        to: j.email,
        subject: 'Reset your MyQR password',
        text:
          'Somebody asked to reset the MyQR password for this email.\n\n' +
          'Reset it here (works for 1 hour):\n' +
          'https://myqr.omegaui.com/dashboard?reset=' + j.token + '\n\n' +
          'If this was not you, ignore this email — your password stays the same.\n\n' +
          'MyQR Dynamic QR · powered by the TyRQ tool by Omega UI',
      });
    }
    // Same answer whether the account exists or not.
    return res.end(JSON.stringify(SENT));
  } catch (e) {
    return res.end(JSON.stringify(NOT_CONNECTED));
  }
};
module.exports._smtpSend = smtpSend;
