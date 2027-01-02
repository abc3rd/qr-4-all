import assert from 'node:assert';import fs from 'node:fs';
const sw=fs.readFileSync('public/sw.js','utf8'),pwa=fs.readFileSync('public/pwa.js','utf8'),dash=fs.readFileSync('public/dashboard.html','utf8'),man=JSON.parse(fs.readFileSync('public/site.webmanifest','utf8'));
assert(sw.includes("'/dashboard'")&&sw.includes("'/offline.html'"));assert(sw.includes("url.pathname.indexOf('/api/')"));assert(sw.includes('SKIP_WAITING'));assert(sw.includes("addEventListener('push'"));
assert(pwa.includes('beforeinstallprompt')&&pwa.includes('Add to Home Screen')&&pwa.includes('serviceWorker.register'));assert(pwa.includes('granted-server-not-connected'));
assert(dash.includes('/pwa.js')&&dash.includes('apple-mobile-web-app-capable'));
assert.equal(man.display,'standalone');assert(man.icons.some(i=>i.purpose==='maskable'));
console.log('PWA PASS');
