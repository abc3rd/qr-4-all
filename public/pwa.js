/* MyQR PWA: install prompt (Android/Chrome), iOS Add to Home Screen, update prompt, offline bar. */
(function(){
  var deferred=null;
  var standalone=window.matchMedia('(display-mode: standalone)').matches||window.navigator.standalone===true;
  var isIOS=/iphone|ipad|ipod/i.test(navigator.userAgent);
  function bar(id,html){
    if(document.getElementById(id))return document.getElementById(id);
    var d=document.createElement('div');d.id=id;d.setAttribute('role','status');
    d.style.cssText='position:fixed;left:12px;right:12px;bottom:calc(12px + env(safe-area-inset-bottom));z-index:9999;background:#14161c;color:#f4f4f6;border:1px solid #343845;border-radius:14px;padding:14px 16px;font:15px/1.45 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;box-shadow:0 12px 40px rgba(0,0,0,.5);max-width:520px;margin:0 auto';
    d.innerHTML=html;document.body.appendChild(d);return d;
  }
  function btn(label){return '<button type="button" style="min-height:48px;padding:10px 18px;border:0;border-radius:10px;background:#ff00ff;color:#000;font-weight:700;font-size:15px;cursor:pointer">'+label+'</button>'}
  function dismiss(id){var d=document.getElementById(id);if(d)d.remove()}
  window.addEventListener('beforeinstallprompt',function(e){
    e.preventDefault();deferred=e;
    if(standalone||localStorage.getItem('myqr-install-dismissed'))return;
    var d=bar('myqr-install','<b>Install MyQR</b><br>Full-screen app, offline drafts and history on this device.<div style="display:flex;gap:10px;margin-top:12px">'+btn('Install app')+'<button type="button" data-x style="min-height:48px;padding:10px 14px;border-radius:10px;background:transparent;color:#b9bec9;border:1px solid #343845;font-size:15px;cursor:pointer">Not now</button></div>');
    d.querySelector('button').onclick=function(){deferred.prompt();deferred.userChoice.then(function(){deferred=null;dismiss('myqr-install')})};
    d.querySelector('[data-x]').onclick=function(){localStorage.setItem('myqr-install-dismissed','1');dismiss('myqr-install')};
  });
  window.addEventListener('appinstalled',function(){dismiss('myqr-install')});
  if(isIOS&&!standalone&&!localStorage.getItem('myqr-ios-install-dismissed')){
    setTimeout(function(){
      var d=bar('myqr-install','<b>Install MyQR on iPhone/iPad</b><br>Tap <b>Share</b>, then <b>Add to Home Screen</b>. Offline drafts and history stay on this device.<div style="margin-top:12px">'+btn('Got it')+'</div>');
      d.querySelector('button').onclick=function(){localStorage.setItem('myqr-ios-install-dismissed','1');dismiss('myqr-install')};
    },2500);
  }
  function netBar(){
    if(navigator.onLine){dismiss('myqr-offline');return}
    bar('myqr-offline','<b>Offline.</b> Drafts save on this device; account data refreshes when you reconnect.');
  }
  window.addEventListener('online',netBar);window.addEventListener('offline',netBar);
  if('serviceWorker' in navigator){
    navigator.serviceWorker.register('/sw.js').then(function(reg){
      reg.addEventListener('updatefound',function(){
        var w=reg.installing;if(!w)return;
        w.addEventListener('statechange',function(){
          if(w.state==='installed'&&navigator.serviceWorker.controller){
            var d=bar('myqr-update','<b>MyQR update ready.</b><div style="margin-top:12px">'+btn('Refresh to update')+'</div>');
            d.querySelector('button').onclick=function(){w.postMessage({type:'SKIP_WAITING'});location.reload()};
          }
        });
      });
    }).catch(function(){});
  }
  /* Push slot, honest: permission can be granted, server sender not connected yet. */
  window.myqrEnableNotifications=function(){
    if(!('Notification' in window))return Promise.resolve('unsupported');
    return Notification.requestPermission().then(function(p){
      return p==='granted'?'granted-server-not-connected':p;
    });
  };
  netBar();
})();
