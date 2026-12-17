/* Retires the web version of Mission Log.

   The web app cached itself on every iPad that opened it and was always served
   from that cache, so without this file those iPads would keep the old app and
   never see the site. An iPad with the old app fetches this worker as an
   update; it takes over, removes the cached app and unregisters itself. The old
   app answers the takeover by saving and reloading, which opens the new page.

   The logs are in IndexedDB and localStorage, not in these caches. They are
   left alone: index.html finds them and offers to export them.

   Keep this file for as long as an old copy may be out there. */
self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter(key => key.startsWith('observer-log-')).map(key => caches.delete(key)));
    await self.clients.claim();   // before unregistering: this is what the old app reacts to
    await self.registration.unregister();
  })());
});
