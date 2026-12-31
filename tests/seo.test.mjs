// MyQR SEO / favicon / share-card assertions. Run: node tests/seo.test.mjs
import { readFileSync, existsSync } from 'fs';
import { createRequire } from 'module';
const require = createRequire(import.meta.url);
let pass = 0, fail = 0;
const ok = (cond, msg) => { if (cond) pass++; else { fail++; console.error('FAIL', msg); } };
const read = p => readFileSync(new URL('../' + p, import.meta.url), 'utf8');

const PAGES = {
  'public/index.html': 'https://qr.omegaui.com/',
  'public/dashboard.html': 'https://qr.omegaui.com/dashboard',
  'public/tools.html': 'https://qr.omegaui.com/tools',
  'public/help.html': 'https://qr.omegaui.com/help',
  'public/privacy.html': 'https://qr.omegaui.com/privacy',
};
const canonicals = new Set();
for (const [file, url] of Object.entries(PAGES)) {
  const s = read(file);
  ok(/<title>MyQR[^<]*<\/title>/.test(s), file + ' title');
  ok(/<meta name="description" content="[^"]{50,}">/.test(s), file + ' meta description');
  ok(s.includes(`<link rel="canonical" href="${url}">`), file + ' canonical ' + url);
  canonicals.add(url);
  ok(s.includes('name="robots" content="index,follow'), file + ' robots index');
  ok(s.includes('name="theme-color" content="#07080a"'), file + ' theme-color');
  for (const icon of ['/favicon.svg', '/favicon.ico', '/favicon-32.png', '/apple-touch-icon.png', '/site.webmanifest'])
    ok(s.includes(icon), file + ' icon ' + icon);
  for (const tag of ['og:type', 'og:site_name', 'og:url', 'og:title', 'og:description',
                     'og:image" content="https://qr.omegaui.com/og-image.png',
                     'og:image:width" content="1200', 'og:image:height" content="630', 'og:image:alt'])
    ok(s.includes(tag), file + ' ' + tag);
  ok(s.includes(`property="og:url" content="${url}"`), file + ' og:url matches canonical');
  ok(s.includes('name="twitter:card" content="summary_large_image"'), file + ' twitter card');
  ok(s.includes('name="twitter:image" content="https://qr.omegaui.com/og-image.png"'), file + ' twitter image');
  const ld = s.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/);
  ok(!!ld, file + ' JSON-LD present');
  if (ld) { try { const j = JSON.parse(ld[1]);
    ok(j['@context'] === 'https://schema.org' && Array.isArray(j['@graph']), file + ' JSON-LD parses');
    ok(JSON.stringify(j).includes('Omega UI'), file + ' JSON-LD names Omega UI');
  } catch { ok(false, file + ' JSON-LD parses'); } }
  // GA: same Omega UI property, guarded to production host + internal opt-out
  ok(s.includes('G-17CN4FQZ9M'), file + ' GA id');
  ok(s.includes("location.hostname!=='qr.omegaui.com'"), file + ' GA host guard');
  ok(s.includes('tyrq-internal'), file + ' GA internal guard');
  ok(!s.includes('google-site-verification'), file + ' no invented Search Console verification');
}
ok(canonicals.size === 5, 'canonicals unique');

// Admin + scan pages: favicon + noindex, generic share tags, NO GA, no person data in OG
const admin = read('public/admin.html');
ok(admin.includes('noindex') && admin.includes('/favicon.svg') && !admin.includes('G-17CN4FQZ9M'), 'admin noindex+favicon, no GA');
const lib = read('api/_lib.js');
ok(lib.includes('noindex,nofollow') && lib.includes('/favicon.ico') && lib.includes('/apple-touch-icon.png'), 'scan favicon+noindex');
ok(lib.includes('og:image" content="https://qr.omegaui.com/og-image.png"'), 'scan generic og:image');
ok(lib.includes('og:title" content="MyQR Dynamic QR by Omega UI"'), 'scan generic og:title (no person data)');
ok(!lib.includes('G-17CN4FQZ9M'), 'scan page has no GA');

// Assets: real PNG/ICO bytes with expected dimensions
const ASSETS = require('../api/assets.js');
const pngDims = buf => [buf.readUInt32BE(16), buf.readUInt32BE(20)];
const expect = { 'favicon-16.png': [16,16], 'favicon-32.png': [32,32], 'apple-touch-icon.png': [180,180],
                 'icon-192.png': [192,192], 'icon-512.png': [512,512], 'og-image.png': [1200,630] };
for (const [name, dims] of Object.entries(expect)) {
  const buf = Buffer.from(ASSETS[name].b64, 'base64');
  ok(buf.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10])), name + ' PNG signature');
  ok(JSON.stringify(pngDims(buf)) === JSON.stringify(dims), name + ' dims ' + dims.join('x'));
}
const ico = Buffer.from(ASSETS['favicon.ico'].b64, 'base64');
ok(ico.readUInt16LE(0) === 0 && ico.readUInt16LE(2) === 1 && ico.readUInt16LE(4) === 3, 'favicon.ico header (3 sizes)');
// asset handler serves bytes + 404s unknown
const handler = require('../api/asset.js');
let out = { headers: {}, body: null };
handler({ query: { name: 'og-image.png' }, method: 'GET' },
  { setHeader: (k,v) => out.headers[k] = v, end: b => out.body = b });
ok(out.headers['Content-Type'] === 'image/png' && out.body.length > 10000, 'asset handler serves og-image.png');
out = { headers: {}, body: null };
const res404 = { setHeader: () => {}, end: b => out.body = b };
handler({ query: { name: 'nope.png' }, method: 'GET' }, res404);
ok(res404.statusCode === 404, 'asset handler 404 unknown');

// Static files: favicon.svg (B/W modules, magenta frame), robots, sitemap, manifest
const svg = read('public/favicon.svg');
ok(svg.includes('#ea00ea') && svg.includes('#ffffff') && svg.includes('#000000'), 'favicon.svg magenta frame + B/W QR');
const robots = read('public/robots.txt');
ok(robots.includes('Sitemap: https://qr.omegaui.com/sitemap.xml') && robots.includes('Disallow: /r/'), 'robots.txt sitemap + scan disallow');
const sitemap = read('public/sitemap.xml');
for (const u of Object.values(PAGES)) ok(sitemap.includes(`<loc>${u}</loc>`), 'sitemap ' + u);
const manifest = JSON.parse(read('public/site.webmanifest'));
ok(manifest.name.includes('MyQR') && manifest.icons.length === 2, 'webmanifest name+icons');

// Link check: every internal href/src in public pages resolves to a file or a rewrite
const vercel = JSON.parse(read('vercel.json'));
const rewriteSources = new Set(vercel.rewrites.map(r => r.source));
const assetPaths = new Set(Object.keys(ASSETS).map(n => '/' + n));
for (const file of [...Object.keys(PAGES), 'public/admin.html']) {
  const s = read(file);
  for (const m of s.matchAll(/(?:href|src)="(\/[^"#?]*)"/g)) {
    const p = m[1];
    if (p.startsWith('/api/') || p.startsWith('/r/')) continue;
    const asFile = 'public' + (p === '/' ? '/index.html' : p) ;
    const okLink = existsSync(new URL('../' + asFile, import.meta.url)) ||
      existsSync(new URL('../' + asFile + '.html', import.meta.url)) ||
      rewriteSources.has(p) || assetPaths.has(p);
    ok(okLink, `${file} internal link resolves: ${p}`);
  }
}
for (const n of Object.keys(ASSETS))
  ok(rewriteSources.has('/' + n), 'vercel rewrite serves /' + n);

console.log(`SEO tests: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
