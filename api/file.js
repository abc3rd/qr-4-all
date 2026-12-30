const { rpc } = require('./_lib');

module.exports = async (req, res) => {
  try {
    const id = String(req.query.id || '');
    if (!/^[0-9a-f-]{36}$/i.test(id)) { res.statusCode = 404; return res.end('Not found'); }
    const f = await rpc('qr_file', { p_id: id });
    if (!f) { res.statusCode = 404; return res.end('Not found'); }
    const buf = Buffer.from(f.b64, 'base64');
    const name = String(f.name || 'file').replace(/[^\w. -]/g, '_');
    const risky = /html|svg|xml|javascript/i.test(f.mime);
    res.statusCode = 200;
    res.setHeader('Content-Type', risky ? 'application/octet-stream' : f.mime);
    res.setHeader('Content-Disposition', `${risky ? 'attachment' : 'inline'}; filename="${name}"`);
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Cache-Control', 'public, max-age=300');
    res.end(buf);
  } catch (e) {
    console.error(e);
    res.statusCode = 500;
    res.end('Could not load the file');
  }
};
