# MyQR PWA

Installable on Android/Chrome (install prompt), iOS/iPadOS (Share → Add to Home Screen instructions), and desktop Chrome/Edge. Standalone display, shortcuts, maskable icon.

Offline: service worker caches shell/dashboard/assets; navigation falls back to cached dashboard, then offline page. Drafts/history already save on device (localStorage) and sync to account when online. API/Supabase/scan routes are network-only — account data is never cached, so fresh codes/scans/sequences need a connection.

Update: new service worker shows "Refresh to update" prompt.
Push: slot wired (permission + display handler); server push sender not connected yet — stated in code, no fake sends.
