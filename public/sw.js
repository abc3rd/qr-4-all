/* MyQR service worker — offline shell, drafts stay on device (localStorage), API never cached. */
var VERSION='myqr-pwa-v1';
var SHELL=['/','/dashboard','/offline.html','/tyrq.css','/site.webmanifest','/pwa.js','/favicon.svg','/favicon-32.png','/apple-touch-icon.png','/icon-192.png','/icon-512.png'];
self.addEventListener('install',function(e){
  e.waitUntil(caches.open(VERSION).then(function(c){
    return Promise.all(SHELL.map(function(u){return c.add(u).catch(function(){})}));
  }));
});
self.addEventListener('activate',function(e){
  e.waitUntil(caches.keys().then(function(keys){
    return Promise.all(keys.filter(function(k){return k!==VERSION}).map(function(k){return caches.delete(k)}));
  }).then(function(){return self.clients.claim()}));
});
self.addEventListener('message',function(e){
  if(e.data&&e.data.type==='SKIP_WAITING')self.skipWaiting();
});
self.addEventListener('fetch',function(e){
  var req=e.request;
  if(req.method!=='GET')return;
  var url=new URL(req.url);
  /* API + Supabase + auth: network only, never cache account data. */
  if(url.origin!==self.location.origin||url.pathname.indexOf('/api/')===0||url.pathname.indexOf('/r/')===0)return;
  if(req.mode==='navigate'){
    e.respondWith(fetch(req).then(function(r){
      var copy=r.clone();
      caches.open(VERSION).then(function(c){c.put('/dashboard',copy)});
      return r;
    }).catch(function(){
      return caches.match('/dashboard').then(function(m){return m||caches.match('/offline.html')});
    }));
    return;
  }
  e.respondWith(caches.match(req).then(function(hit){
    var net=fetch(req).then(function(r){
      if(r&&r.ok){var copy=r.clone();caches.open(VERSION).then(function(c){c.put(req,copy)})}
      return r;
    }).catch(function(){return hit});
    return hit||net;
  }));
});
/* Push slot: ready to display, server push sender not connected yet. */
self.addEventListener('push',function(e){
  var d={title:'MyQR',body:'You have a MyQR update.'};
  try{if(e.data)d=Object.assign(d,e.data.json())}catch(_){}
  e.waitUntil(self.registration.showNotification(d.title,{body:d.body,icon:'/icon-192.png',badge:'/favicon-32.png',data:{url:d.url||'/dashboard'}}));
});
self.addEventListener('notificationclick',function(e){
  e.notification.close();
  e.waitUntil(clients.openWindow((e.notification.data&&e.notification.data.url)||'/dashboard'));
});
