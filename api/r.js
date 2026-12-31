// TyRQ /r/CODE resolver. Production delegates to the existing scan engine
// (api/scan.js -> Supabase qr_scan RPC): same codes, analytics log, pause
// kill switch, per-person steps. No secrets here.
const scan = require('./scan');

function createResolver(store) {
  return async function resolve(code, meta = {}) {
    if (!/^[A-Za-z0-9_-]{4,32}$/.test(code || '')) return { status: 404, body: 'Not found' };
    const row = await store.get(code);
    if (!row) return { status: 404, body: 'Not found' };
    await store.log({ code, owner_id: row.owner_id, at: new Date().toISOString(), ua: meta.ua || '', ip: meta.ip || '' });
    if (row.paused) return { status: 200, body: 'This code is paused by its owner.' };
    if (!/^https:\/\//.test(row.destination)) return { status: 200, body: 'Destination not set.' };
    return { status: 302, location: row.destination };
  };
}

async function handler(req, res) {
  req.query = Object.assign({}, req.query, { slug: (req.query && (req.query.code || req.query.slug)) || '' });
  return scan(req, res);
}

module.exports = handler;
module.exports.createResolver = createResolver;
