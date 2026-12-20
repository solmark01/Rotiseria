// El Buen Gusto — Service Worker
const CACHE = "bgusto-v7";
const ASSETS = [
  "./index.html",
  "./pedir.html",
  "./nube.js",
  "./manifest.json",
  "./clave.js",
  "./icon-192.png",
  "./icon-512.png",
  "https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js"
];

self.addEventListener("install", e => {
  e.waitUntil(
    caches.open(CACHE).then(c => c.addAll(ASSETS.map(u => new Request(u, {cache: "reload"}))))
      .catch(() => caches.open(CACHE).then(c => c.addAll(["./index.html","./manifest.json","./clave.js"])))
  );
  self.skipWaiting();
});

self.addEventListener("activate", e => {
  e.waitUntil(caches.keys().then(keys =>
    Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))
  ));
  self.clients.claim();
});

self.addEventListener("fetch", e => {
  if (e.request.method !== "GET") return;
  // Las llamadas a la nube de pedidos van siempre a la red (menú fresco).
  const u = new URL(e.request.url);
  if (u.hostname.endsWith(".supabase.co")) return;
  // La app se busca primero en la red: si hay versión nueva, se usa al instante.
  if (u.pathname.endsWith("/") || u.pathname.endsWith("/index.html")) {
    e.respondWith(fetch(e.request).then(res => {
      const c = res.clone(); caches.open(CACHE).then(x => x.put(e.request, c));
      return res;
    }).catch(() => caches.match(e.request)));
    return;
  }
  // La configuración de la nube se busca primero en la red, para no quedar con una vieja.
  if (u.pathname.endsWith("/nube.js")) {
    e.respondWith(fetch(e.request).catch(() => caches.match(e.request)));
    return;
  }
  e.respondWith(
    caches.match(e.request).then(cached => {
      const net = fetch(e.request).then(res => {
        if (res.ok) caches.open(CACHE).then(c => c.put(e.request, res.clone()));
        return res;
      }).catch(() => cached);
      return cached || net;
    })
  );
});
