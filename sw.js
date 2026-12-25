// Offline support: the app shell is cached; schedules and data try the network first, then fall back to the last copy.
const CACHE = 'strongby-2';
const SHELL = ['./', 'index.html', 'vendor/supabase-js-2.121.0.js', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png', 'icons/strongby.svg', 'data/gyms.json'];
self.addEventListener('install', e => e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  const r = e.request;
  if (r.method !== 'GET') return;
  const u = new URL(r.url);
  const fresh = fetch(r).then(res => { if (res.ok) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(r, copy)); } return res; });
  if (u.origin === location.origin) e.respondWith(fresh.catch(() => caches.match(r).then(m => m || caches.match('index.html'))));
  else if (u.hostname.endsWith('fonts.googleapis.com') || u.hostname.endsWith('fonts.gstatic.com')) e.respondWith(caches.match(r).then(m => m || fresh));
});
