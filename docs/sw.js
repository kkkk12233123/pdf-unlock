// オフラインでも動くように、アプリのファイルを端末に保存しておく Service Worker。
// 保存済みのものをすぐ返しつつ、裏で最新版を取りに行く（次回起動時に更新される）。
"use strict";

const CACHE = "pdf-unlock-v1";
const ASSETS = [
  "./",
  "index.html",
  "app.js",
  "worker.js",
  "style.css",
  "manifest.webmanifest",
  "icons/icon-180.png",
  "icons/icon-192.png",
  "icons/icon-512.png",
  "vendor/qpdf.js",
  "vendor/qpdf.wasm",
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches
      .open(CACHE)
      .then((cache) => cache.addAll(ASSETS))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET" || new URL(request.url).origin !== self.location.origin) return;

  event.respondWith(
    (async () => {
      const cache = await caches.open(CACHE);
      const cached = await cache.match(request, { ignoreSearch: true });
      const fromNetwork = fetch(request)
        .then((response) => {
          if (response.ok) cache.put(request, response.clone());
          return response;
        })
        .catch(() => null);

      if (cached) {
        event.waitUntil(fromNetwork);
        return cached;
      }
      const response = await fromNetwork;
      if (response) return response;
      if (request.mode === "navigate") return (await cache.match("index.html")) || Response.error();
      return Response.error();
    })(),
  );
});
