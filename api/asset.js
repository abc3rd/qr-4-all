// Serves MyQR brand assets at clean URLs (see vercel.json rewrites).
const ASSETS = require('./assets');
module.exports = (req, res) => {
  const name = String((req.query && req.query.name) || '');
  const a = ASSETS[name];
  if (!a) { res.statusCode = 404; return res.end('Not found'); }
  const buf = Buffer.from(a.b64, 'base64');
  res.statusCode = 200;
  res.setHeader('Content-Type', a.type);
  res.setHeader('Content-Length', buf.length);
  res.setHeader('Cache-Control', 'public, max-age=86400, stale-while-revalidate=604800');
  if (req.method === 'HEAD') return res.end();
  return res.end(buf);
};
