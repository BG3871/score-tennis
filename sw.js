// Suis mon match : reçoit les notifications envoyées aux proches d'un joueur
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("push", (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (x) { d = { title: "Suis mon match", body: e.data && e.data.text() }; }
  e.waitUntil(self.registration.showNotification(d.title || "Suis mon match", {
    body: d.body || "", tag: d.tag, renotify: true, icon: "icone-192.png", badge: "icone-192.png", data: { url: d.url || "./" },
  }));
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = e.notification.data && e.notification.data.url;
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((L) => {
    for (const c of L) if (c.url === url && "focus" in c) return c.focus();
    return self.clients.openWindow(url || "./");
  }));
});
