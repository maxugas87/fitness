// Offline support: the app shell is cached; schedules and data try the network first, then fall back to the last copy.
const CACHE = 'strongby-20261228d';
const SHELL = ['./', 'index.html', 'vendor/supabase-js-2.121.0.js', 'manifest.webmanifest', 'icons/icon-192.png', 'icons/icon-512.png', 'icons/strongby.svg', 'help/', 'rules/', 'privacy/', 'data/gyms.json'];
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

// Booking reminders
self.addEventListener('push', e => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (x) { d = { body: e.data ? e.data.text() : '' }; }
  const url = typeof d.url === 'string' && /^https:\/\//.test(d.url) ? d.url : './';
  e.waitUntil(self.registration.showNotification(d.title || 'StrongBy', {
    body: d.body || '', tag: d.tag || undefined, icon: 'icons/icon-192.png', badge: 'icons/icon-192.png', data: { url },
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  e.waitUntil(clients.openWindow((e.notification.data && e.notification.data.url) || './'));
});
